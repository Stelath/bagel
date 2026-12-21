//! A baked world at run time: its index, the ground height on the CPU, its stream lines, and its placement
//! regions loaded and released around the camera.
//!
//! Loaded instances live in stable slots of one flat array, sized when the world opens, so a GPU
//! instance buffer can mirror it: each `update` reports the slots that changed, and nothing else moves.
//! A slot holds one region's instances grouped by kind; a kind is an index into `index.kinds`.
//! On desktop, region files are read and checked on one worker thread and `update` never waits on the
//! disk; in the browser they are embedded, and `update` checks and copies them itself.

const std = @import("std");
const builtin = @import("builtin");
const format = @import("world_format");
const math = @import("../math/math.zig");
const shared = @import("../render/shared.zig");

/// Regions stay loaded until they lie this many metres beyond the radius, so a camera sitting on a
/// border neither loads nor releases every frame. Far more than a camera moves in one frame (fast
/// flight, 150 m/s, is 2.5 m a frame at 60 Hz).
pub const hysteresis: f32 = 32;

/// The upload budget: at most this many regions are being read or wait to be shown at once, so at most
/// this many become visible in one `update`, and the browser checks and copies at most this many in one.
/// Measured on the 8 km world (Apple M1 Pro, ReleaseFast): the worker reads, checks and copies a region
/// in 0.18 ms at the median from disk (worst 1.8 ms) and 0.02 ms from the OS cache; copying the densest
/// region (4,883 instances, 156 KB) takes 2.5 us; an `update` that shows regions costs the main thread
/// 0.9 us at the median (worst 12 us). So four regions, 625 KB, is a small slice of a frame to upload,
/// a fresh view's 20 to 40 regions are all shown within ten frames, and fast flight (150 m/s at
/// 512 m radius) brings in one new region about every 20 frames at 60 Hz.
pub const regions_per_update = 4;

/// Slots are a whole number of this many instances, so each starts on a 2 KB boundary, which meets
/// any GPU's alignment for storage buffer offsets.
const slot_granule = 64;

comptime {
    // The renderer uploads `instances` as they are, so the stored layout is the GPU's.
    std.debug.assert(@sizeOf(format.Instance) == @sizeOf(shared.Instance));
    for (.{ "position", "scale", "rotation" }) |f| std.debug.assert(@offsetOf(format.Instance, f) == @offsetOf(shared.Instance, f));
}

/// Where a world's files come from.
pub const Source = union(enum) {
    /// A world folder, which the World closes in `deinit`. Regions are read on a worker thread.
    folder: std.Io.Dir,
    /// The files already in memory, as the browser build embeds them; they must outlive the World.
    memory: Memory,
};

pub const Memory = struct {
    index: []const u8,
    height: []const u8,
    /// Region (x, z) is `regions[z * region_side + x]`.
    regions: []const []const u8,
    /// Map i of the index is `maps[i]`.
    maps: []const []const u8,
    stream: []const u8,
};

/// One slot whose contents changed in an `update`.
pub const Change = struct {
    slot: u32,
    /// The region now in the slot, z * region_side + x; null when the slot was released.
    region: ?u32,
    /// Kind k of the slot's instances is `instances[starts[k]..starts[k + 1]]`; there are kind count + 1
    /// entries, and every range is empty for a released slot.
    starts: []const u32,
};

/// Opened with `open`, told the camera with `update` every frame.
///
/// What the renderer does with each frame's changes, so a GPU buffer of `instances.len` instances and a
/// table of per-slot, per-kind ranges mirror the world:
///
/// ```zig
/// for (try world.update(app.camera.position)) |c| {
///     const first = c.starts[0];
///     const end = c.starts[c.starts.len - 1];
///     queue.writeBuffer(instance_buffer, first * @sizeOf(bagel.Instance), std.mem.sliceAsBytes(world.instances[first..end]));
///     for (0..c.starts.len - 1) |k| ranges[c.slot][k] = .{ c.starts[k], c.starts[k + 1] - c.starts[k] };
/// }
/// ```
pub const World = struct {
    index: format.Index,
    /// The ground height on the CPU, `ground.height(x, z)`.
    ground: format.Ground,
    /// The stream's lines with their water's level and reach, as `stream.bin` holds them (`format.Stream`),
    /// for a renderer to build the water from.
    stream: []const format.StreamLine,
    /// Regions nearer than this to the camera, in metres on the ground plane, are loaded.
    radius: f32,
    /// Slot ranges in the shared array. A few especially dense regions can have
    /// their own reserved slots after the general pool. No relocation during IO.
    offsets: []const u32,
    dedicated: []const u32,
    /// Maximum slot capacity, used to size upload scratch.
    instances: []shared.Instance,
    slot_capacity: u32,
    slot_count: u32,
    // The rest is the World's own.
    arena: std.heap.ArenaAllocator,
    io: std.Io,
    slots: Slots,
    state: []State,
    slot_region: []u32,
    region_slot: []u32,
    dirty: []bool,
    changes: []Change,
    candidates: []Candidate,
    /// A released slot's `Change.starts`.
    empty: []const u32,
    memory: ?Memory,
    worker: ?*Worker,

    const none = std.math.maxInt(u32);
    /// Loading: the worker owns the slot's memory. Ready: read, not yet reported. Shown: reported.
    const State = enum(u8) { free, loading, ready, shown };
    const Candidate = struct { region: u32, d2: f32 };

    /// Reads the index and the height map, then keeps the regions within `radius` metres of where
    /// `update` is told the camera is. A failure logs which file and why.
    pub fn open(gpa: std.mem.Allocator, io: std.Io, source: Source, radius: f32) !World {
        std.debug.assert(radius > 0);
        errdefer if (source == .folder) source.folder.close(io);
        var w: World = undefined;
        w.arena = .init(gpa);
        errdefer w.arena.deinit();
        const a = w.arena.allocator();
        w.io = io;
        w.radius = radius;
        w.memory = null;
        w.worker = null;
        switch (source) {
            .folder => |dir| {
                const index = dir.readFileAlloc(io, "index.bin", a, .unlimited) catch |err| return logged("index.bin", err);
                w.index = format.readIndex(index) catch |err| return logged("index.bin", err);
                const stream = dir.readFileAlloc(io, "stream.bin", a, .unlimited) catch |err| return logged("stream.bin", err);
                w.stream = try streamLines(a, stream);
                const height = dir.readFileAlloc(io, "height.r16", gpa, .unlimited) catch |err| return logged("height.r16", err);
                defer gpa.free(height);
                w.ground = format.Ground.read(gpa, w.index, height) catch |err| return logged("height.r16", err);
            },
            .memory => |m| {
                w.index = format.readIndex(m.index) catch |err| return logged("index.bin", err);
                if (m.regions.len != @as(usize, w.index.region_side) * w.index.region_side) return logged("regions", error.RegionDoesNotMatchIndex);
                if (m.maps.len != w.index.maps.count) return logged("maps", error.MapNotInIndex);
                w.stream = try streamLines(a, m.stream);
                w.ground = format.Ground.read(gpa, w.index, m.height) catch |err| return logged("height.r16", err);
                w.memory = m;
            },
        }
        errdefer w.ground.deinit(gpa);

        const side: usize = w.index.region_side;
        const kinds: usize = w.index.kinds.count;
        // Regions nearer than radius + hysteresis meet a disc that wide, so they lie in a square of
        // this many regions a side; up to `regions_per_update` more may still be in flight.
        const box: usize = @intFromFloat(@min(@as(f32, @floatFromInt(side)), @ceil(2 * (radius + hysteresis) / w.index.region_size) + 1));
        w.slot_count = @intCast(@min(side * side, box * box + regions_per_update));
        if (w.index.densest > std.math.maxInt(u32) - slot_granule) return error.WorldTooLarge;
        w.slot_capacity = std.mem.alignForward(u32, @max(w.index.densest, 1), slot_granule);
        // The two large arrays come from `gpa`, not the arena, which would round them up by half.
        const layout = try planSlots(a, w.index.region_counts, w.slot_count, w.slot_capacity);
        w.offsets = layout.offsets;
        w.dedicated = layout.dedicated;
        w.slot_count = @intCast(layout.offsets.len - 1);
        w.instances = try gpa.alloc(shared.Instance, layout.offsets[w.slot_count]);
        errdefer gpa.free(w.instances);
        w.slots = .{ .instances = w.instances, .starts_all = try a.alloc(u32, w.slot_count * (kinds + 1)), .offsets = w.offsets, .counts = w.index.region_counts, .kinds = @intCast(kinds), .side = @intCast(side) };
        w.state = try a.alloc(State, w.slot_count);
        @memset(w.state, .free);
        w.slot_region = try a.alloc(u32, w.slot_count);
        @memset(w.slot_region, none);
        w.region_slot = try a.alloc(u32, side * side);
        @memset(w.region_slot, none);
        w.dirty = try a.alloc(bool, w.slot_count);
        w.changes = try a.alloc(Change, w.slot_count);
        w.candidates = try a.alloc(Candidate, box * box);
        const empty = try a.alloc(u32, kinds + 1);
        @memset(empty, 0);
        w.empty = empty;
        if (source == .folder) {
            if (builtin.single_threaded) unreachable else {
                const wk = try a.create(Worker);
                wk.* = .{
                    .io = io,
                    .dir = source.folder,
                    .slots = w.slots,
                    // One byte more than the densest region's file, so a larger one shows.
                    .buffer = try a.alloc(u8, @intCast(format.regionFileSize(kinds, w.index.densest) + 1)),
                };
                wk.thread = try std.Thread.spawn(.{}, Worker.run, .{wk});
                w.worker = wk;
            }
        }
        return w;
    }

    /// Whether the bake placed any instances of this kind in the world.
    pub fn populated(w: *const World, name: []const u8) bool {
        for (0..w.index.kinds.count) |i| {
            if (std.mem.eql(u8, w.index.kinds.get(i), name)) return w.index.kind_totals[i] != 0;
        }
        return false;
    }

    pub fn deinit(w: *World) void {
        if (!builtin.single_threaded) if (w.worker) |wk| {
            wk.mutex.lockUncancelable(w.io);
            wk.quit = true;
            wk.cond.broadcast(w.io);
            wk.mutex.unlock(w.io);
            wk.thread.join();
            wk.dir.close(w.io);
        };
        const gpa = w.arena.child_allocator;
        gpa.free(w.instances);
        w.ground.deinit(gpa);
        w.arena.deinit();
    }

    /// Releases regions beyond the radius plus `hysteresis`, shows regions read since the last call,
    /// and asks for the nearest missing ones within the radius, at most `regions_per_update` at a time.
    /// Returns the slots that changed, each once, valid until the next call. Never allocates, and
    /// never waits for the disk.
    pub fn update(w: *World, camera: math.Vec3) ![]const Change {
        const px = camera[0];
        const pz = camera[2];
        @memset(w.dirty, false);
        if (w.worker) |wk| {
            var done: [regions_per_update]Done = undefined;
            wk.mutex.lockUncancelable(w.io);
            const n = wk.done_count;
            @memcpy(done[0..n], wk.done[0..n]);
            wk.done_count = 0;
            wk.mutex.unlock(w.io);
            for (done[0..n]) |d| {
                if (d.err) |err| {
                    const region = w.slot_region[d.slot];
                    w.free(d.slot);
                    return w.regionFailed(region, err);
                }
                w.state[d.slot] = .ready;
            }
        }
        const reach = w.radius + hysteresis;
        var pending: usize = 0;
        for (w.state, 0..) |*s, i| switch (s.*) {
            .free => {},
            .loading => pending += 1,
            .ready, .shown => if (w.distance2(w.slot_region[i], px, pz) >= reach * reach) {
                if (s.* == .shown) w.dirty[i] = true;
                w.free(i);
            } else if (s.* == .ready) {
                s.* = .shown;
                w.dirty[i] = true;
            },
        };

        const wanted = w.nearestMissing(px, pz, regions_per_update - pending);
        for (wanted) |c| {
            // There is one: shown regions lie within the reach and at most `regions_per_update` more are pending.
            const common = w.slot_count - w.dedicated.len;
            const slot = if (std.mem.indexOfScalar(u32, w.dedicated, c.region)) |idx| common + idx else std.mem.indexOfScalar(State, w.state[0..common], .free).?;
            std.debug.assert(w.state[slot] == .free);
            w.state[slot] = .loading;
            w.slot_region[slot] = c.region;
            w.region_slot[c.region] = @intCast(slot);
            if (w.memory) |m| {
                w.slots.fill(c.region, @intCast(slot), m.regions[c.region]) catch |err| {
                    w.free(slot);
                    return w.regionFailed(c.region, err);
                };
                w.state[slot] = .shown;
                w.dirty[slot] = true;
            }
        }
        if (w.worker) |wk| if (wanted.len > 0) {
            wk.mutex.lockUncancelable(w.io);
            for (wanted) |c| {
                wk.queue[wk.queued] = .{ .region = c.region, .slot = w.region_slot[c.region] };
                wk.queued += 1;
            }
            wk.outstanding += wanted.len;
            wk.cond.broadcast(w.io);
            wk.mutex.unlock(w.io);
        };

        var n: usize = 0;
        for (w.dirty, 0..) |d, i| if (d) {
            const shown = w.state[i] == .shown;
            w.changes[n] = .{ .slot = @intCast(i), .region = if (shown) w.slot_region[i] else null, .starts = if (shown) w.slots.starts(i) else w.empty };
            n += 1;
        };
        return w.changes[0..n];
    }

    /// Map `name` of the index (`<name>.r8`, see `format.readMap`), copied into memory the caller frees.
    /// Read from the disk on the calling thread, so meant for setting up. A failure logs which file and why.
    pub fn readMap(w: *World, gpa: std.mem.Allocator, name: []const u8) ![]u8 {
        var buffer: [256 + 3]u8 = undefined;
        const file = std.fmt.bufPrint(&buffer, "{s}.r8", .{name}) catch return logged(name, error.NameTooLong);
        const i = for (0..w.index.maps.count) |i| {
            if (std.mem.eql(u8, w.index.maps.get(i), name)) break i;
        } else return logged(file, error.MapNotInIndex);
        const bytes = if (w.memory) |m| try gpa.dupe(u8, m.maps[i]) else w.worker.?.dir.readFileAlloc(w.io, file, gpa, .unlimited) catch |err| return logged(file, err);
        errdefer gpa.free(bytes);
        _ = format.readMap(w.index, bytes) catch |err| return logged(file, err);
        return bytes;
    }

    /// Blocks until the worker has read every region asked for so far, so the next `update` shows them.
    /// For tests and loading screens.
    pub fn wait(w: *World) void {
        const wk = w.worker orelse return;
        wk.mutex.lockUncancelable(w.io);
        defer wk.mutex.unlock(w.io);
        while (wk.outstanding > 0) wk.cond.waitUncancelable(w.io, &wk.mutex);
    }

    fn free(w: *World, slot: usize) void {
        w.state[slot] = .free;
        w.region_slot[w.slot_region[slot]] = none;
        w.slot_region[slot] = none;
    }

    /// Squared distance on the ground plane from (px, pz) to the region's square.
    fn distance2(w: *const World, region: u32, px: f32, pz: f32) f32 {
        const size = w.index.region_size;
        const x0 = @as(f32, @floatFromInt(region % w.slots.side)) * size - w.index.size / 2;
        const z0 = @as(f32, @floatFromInt(region / w.slots.side)) * size - w.index.size / 2;
        const dx = @max(x0 - px, 0, px - (x0 + size));
        const dz = @max(z0 - pz, 0, pz - (z0 + size));
        return dx * dx + dz * dz;
    }

    /// Up to `most` regions within the radius and in no slot, nearest first.
    fn nearestMissing(w: *World, px: f32, pz: f32, most: usize) []const Candidate {
        if (most == 0) return &.{};
        const half = w.index.size / 2;
        const last: f32 = @floatFromInt(w.slots.side - 1);
        const size = w.index.region_size;
        // The regions under the square around the disc; clamped, so a camera beyond the world finds none.
        const x0: u32 = @intFromFloat(std.math.clamp(@floor((px - w.radius + half) / size), 0, last));
        const x1: u32 = @intFromFloat(std.math.clamp(@floor((px + w.radius + half) / size), 0, last));
        const z0: u32 = @intFromFloat(std.math.clamp(@floor((pz - w.radius + half) / size), 0, last));
        const z1: u32 = @intFromFloat(std.math.clamp(@floor((pz + w.radius + half) / size), 0, last));
        var n: usize = 0;
        for (z0..z1 + 1) |z| for (x0..x1 + 1) |x| {
            const region: u32 = @intCast(z * w.slots.side + x);
            const d2 = w.distance2(region, px, pz);
            if (w.region_slot[region] != none or d2 >= w.radius * w.radius) continue;
            w.candidates[n] = .{ .region = region, .d2 = d2 };
            n += 1;
        };
        // Stable, so equally near regions go in region order.
        std.sort.insertion(Candidate, w.candidates[0..n], {}, struct {
            fn less(_: void, a: Candidate, b: Candidate) bool {
                return a.d2 < b.d2;
            }
        }.less);
        return w.candidates[0..@min(n, most)];
    }

    fn regionFailed(w: *const World, region: u32, err: anyerror) anyerror {
        var buffer: [64]u8 = undefined;
        return logged(regionPath(&buffer, region, w.slots.side), err);
    }
};

fn logged(file: []const u8, err: anyerror) anyerror {
    if (err == error.UnsupportedWorldVersion) {
        std.log.err("world: {s}: {t}, from an older or newer world tool: bake the world again", .{ file, err });
    } else std.log.err("world: {s}: {t}", .{ file, err });
    return err;
}

fn streamLines(a: std.mem.Allocator, bytes: []const u8) ![]const format.StreamLine {
    const s = format.readStream(bytes) catch |err| return logged("stream.bin", err);
    const out = try a.alloc(format.StreamLine, s.count);
    var lines = s.lines();
    for (out) |*l| l.* = lines.next().?;
    return out;
}

fn regionPath(buffer: *[64]u8, region: u32, side: u32) []const u8 {
    return std.fmt.bufPrint(buffer, "regions/" ++ format.region_file, .{ region / side, region % side }) catch unreachable;
}

/// Where the slots are, shared by the main thread and the worker; each writes only slots it owns.
const Slots = struct {
    instances: []shared.Instance,
    /// Kind count + 1 entries per slot.
    starts_all: []u32,
    offsets: []const u32,
    counts: []align(1) const u32,
    kinds: u32,
    side: u32,

    fn starts(s: Slots, slot: usize) []u32 {
        return s.starts_all[slot * (s.kinds + 1) ..][0 .. s.kinds + 1];
    }

    /// Checks a region file against the index and copies its instances and kind ranges into `slot`.
    fn fill(s: Slots, region: u32, slot: u32, bytes: []const u8) !void {
        const r = try format.readRegion(bytes);
        if (r.x != region % s.side or r.z != region / s.side or r.counts.len != s.kinds or r.instances.len > s.offsets[slot + 1] - s.offsets[slot] or (s.counts.len != 0 and s.counts[region] != r.instances.len)) return error.RegionDoesNotMatchIndex;
        const first = s.offsets[slot];
        @memcpy(std.mem.sliceAsBytes(s.instances[first..][0..r.instances.len]), std.mem.sliceAsBytes(r.instances));
        const st = s.starts(slot);
        st[0] = first;
        for (r.counts, 1..) |c, k| st[k] = st[k - 1] + c;
    }
};

const Request = struct { region: u32, slot: u32 };
const Done = struct { slot: u32, err: ?anyerror };

const Worker = struct {
    io: std.Io,
    dir: std.Io.Dir,
    slots: Slots,
    buffer: []u8,
    thread: std.Thread = undefined,
    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,
    // Guarded by `mutex`.
    queue: [regions_per_update]Request = undefined,
    queued: usize = 0,
    done: [regions_per_update]Done = undefined,
    done_count: usize = 0,
    /// Requests not yet in `done`.
    outstanding: usize = 0,
    quit: bool = false,

    fn run(wk: *Worker) void {
        wk.mutex.lockUncancelable(wk.io);
        defer wk.mutex.unlock(wk.io);
        while (true) {
            while (wk.queued == 0 and !wk.quit) wk.cond.waitUncancelable(wk.io, &wk.mutex);
            if (wk.quit) return;
            const r = wk.queue[0];
            std.mem.copyForwards(Request, wk.queue[0 .. wk.queued - 1], wk.queue[1..wk.queued]);
            wk.queued -= 1;
            wk.mutex.unlock(wk.io);
            const result = wk.load(r);
            wk.mutex.lockUncancelable(wk.io);
            wk.done[wk.done_count] = .{ .slot = r.slot, .err = if (result) |_| null else |err| err };
            wk.done_count += 1;
            wk.outstanding -= 1;
            wk.cond.broadcast(wk.io);
        }
    }

    fn load(wk: *Worker, r: Request) !void {
        var buffer: [64]u8 = undefined;
        const bytes = try wk.dir.readFile(wk.io, regionPath(&buffer, r.region, wk.slots.side), wk.buffer);
        if (bytes.len == wk.buffer.len) return error.RegionDoesNotMatchIndex; // larger than the densest region
        try wk.slots.fill(r.region, r.slot, bytes);
    }
};

// Tests ------------------------------------------------------------------------------------------

const testing = std.testing;

/// A made-up world: 4 km a side in 16 by 16 regions of three kinds, some empty, one dense.
const TestWorld = struct {
    index: []u8,
    height: []u8,
    stream: []u8,
    regions: [][]u8,

    const side = 16;
    const size = 4096;
    const densest = 1000;

    fn write(a: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) !TestWorld {
        var prng: std.Random.DefaultPrng = .init(3);
        const random = prng.random();
        var out: TestWorld = undefined;
        const samples = try a.alloc(u16, 64 * 64);
        for (samples) |*s| s.* = random.int(u16);
        out.height = std.mem.sliceAsBytes(samples);
        out.regions = try a.alloc([]u8, side * side);
        var totals: [3]u32 = @splat(0);
        try dir.createDirPath(io, "regions");
        for (out.regions, 0..) |*bytes, i| {
            const n: usize = if (i == 37) densest else if (i % 7 == 0) 0 else random.uintLessThan(usize, 400);
            var counts: [3]u32 = @splat(0);
            const instances = try a.alloc(format.Instance, n);
            const x0 = @as(f32, @floatFromInt(i % side)) * 256 - size / 2;
            const z0 = @as(f32, @floatFromInt(i / side)) * 256 - size / 2;
            for (instances) |*inst| {
                inst.* = .{ .position = .{ x0 + random.float(f32) * 256, random.float(f32) * 100, z0 + random.float(f32) * 256 }, .scale = 1 + random.float(f32), .rotation = .{ 0, 0, 0, 1 } };
                counts[random.uintLessThan(usize, 3)] += 1;
            }
            for (&totals, counts) |*t, c| t.* += c;
            bytes.* = try format.writeRegion(a, .{ .x = @intCast(i % side), .z = @intCast(i / side), .min = .{ x0, 0, z0 }, .max = .{ x0 + 256, 100, z0 + 256 }, .counts = &counts, .instances = instances });
            var buffer: [64]u8 = undefined;
            try dir.writeFile(io, .{ .sub_path = regionPath(&buffer, @intCast(i), side), .data = bytes.* });
        }
        out.index = try format.writeIndex(a, .{
            .seed = 0,
            .size = size,
            .samples = 64,
            .spacing = 64,
            .scale = 0.01,
            .offset = 0,
            .low = 0,
            .high = 655.35,
            .texels = 2,
            .map_spacing = 2048,
            .maps = .of(&.{}),
            .region_side = side,
            .region_size = 256,
            .densest = densest,
            .kinds = .of(&.{ "tree", "rock", "bush" }),
            .kind_totals = &totals,
        });
        try dir.writeFile(io, .{ .sub_path = "index.bin", .data = out.index });
        try dir.writeFile(io, .{ .sub_path = "height.r16", .data = out.height });
        out.stream = try format.writeStream(a, &.{ &.{ .{ .x = 0, .z = 0, .bed = 1, .half_width = 1, .level = 1.3, .left = 2, .right = 3 }, .{ .x = 1, .z = 0, .bed = 0.9, .half_width = 1, .level = 1.2, .left = 2, .right = 3 } }, &.{} }, &.{ 4, 0 });
        try dir.writeFile(io, .{ .sub_path = "stream.bin", .data = out.stream });
        return out;
    }

    fn memory(t: TestWorld) Memory {
        return .{ .index = t.index, .height = t.height, .stream = t.stream, .regions = @ptrCast(t.regions), .maps = &.{} };
    }
};

const test_radius = 600;
/// Regions within the radius lie in a square this many a side.
const test_box = (2 * test_radius + 255) / 256 + 1;
/// Updates a region within the radius may wait to be shown: all of a fresh view, `regions_per_update`
/// at a time, plus one update for the worker's reads to come back.
const max_wait = (test_box * test_box + regions_per_update - 1) / regions_per_update + 1;

/// What a renderer would hold, built only from the reported changes, checked against the World and
/// the region files after every update.
const Mirror = struct {
    world: *World,
    files: TestWorld,
    slots: []?u32,
    /// The update in which each region came within the radius without being shown, or null.
    since: []?usize,
    updates: usize = 0,
    held: usize,
    counting: *testing.FailingAllocator,
    longest_wait: usize = 0,

    fn step(m: *Mirror, camera: math.Vec3, settle: bool) !usize {
        const changes = try m.world.update(camera);
        if (settle) m.world.wait();
        var seen: [64]bool = @splat(false);
        for (changes) |c| {
            try testing.expect(!seen[c.slot]); // no slot reported twice
            seen[c.slot] = true;
            m.slots[c.slot] = c.region;
            try testing.expectEqual(@as(usize, m.world.index.kinds.count + 1), c.starts.len);
            if (c.region != null) {
                try testing.expectEqual(c.slot * m.world.slot_capacity, c.starts[0]);
                try testing.expect(c.starts[c.starts.len - 1] <= (c.slot + 1) * m.world.slot_capacity);
            } else try testing.expectEqual(c.starts[0], c.starts[c.starts.len - 1]);
        }
        const reach = test_radius + hysteresis;
        var loaded: usize = 0;
        for (m.slots, 0..) |region, slot| if (region) |r| {
            loaded += 1;
            // Only what was reported is shown, nothing beyond the reach stays, and no region is in two slots.
            try testing.expectEqual(World.State.shown, m.world.state[slot]);
            try testing.expect(m.world.distance2(r, camera[0], camera[2]) < reach * reach);
            try testing.expectEqual(@as(u32, @intCast(slot)), m.world.region_slot[r]);
        } else try testing.expect(m.world.state[slot] != .shown);
        try testing.expect(loaded <= m.world.slot_count);
        // Every region within the radius is shown within `max_wait` updates.
        for (m.since, 0..) |*s, r| {
            const within = m.world.distance2(@intCast(r), camera[0], camera[2]) < test_radius * test_radius;
            const shown = m.world.region_slot[r] != World.none and m.world.state[m.world.region_slot[r]] == .shown;
            if (within and !shown) {
                const since = s.* orelse m.updates;
                s.* = since;
                m.longest_wait = @max(m.longest_wait, m.updates - since);
                if (settle) try testing.expect(m.updates - since < max_wait);
            } else s.* = null;
        }
        // `update` never allocates.
        try testing.expectEqual(m.held, m.counting.allocated_bytes);
        if (m.updates % 97 == 0) try m.contents();
        m.updates += 1;
        return changes.len;
    }

    /// The instances in the slots are what the region files hold.
    fn contents(m: *Mirror) !void {
        for (m.slots, 0..) |region, slot| if (region) |r| {
            const file = try format.readRegion(m.files.regions[r]);
            const starts = m.world.slots.starts(slot);
            for (file.counts, 0..) |c, k| try testing.expectEqual(c, starts[k + 1] - starts[k]);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(file.instances), std.mem.sliceAsBytes(m.world.instances[starts[0]..starts[starts.len - 1]]));
        };
    }

    fn fly(m: *Mirror, from: math.Vec3, to: math.Vec3, metres_per_update: f32, settle: bool) !void {
        const steps: usize = @intFromFloat(@ceil(math.length(to - from) / metres_per_update));
        for (0..steps + 1) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(@max(steps, 1)));
            _ = try m.step(from + (to - from) * @as(math.Vec3, @splat(t)), settle);
        }
    }

    /// Far outside the world everything is released, and every slot is free again.
    fn leave(m: *Mirror) !void {
        for (0..3) |_| _ = try m.step(.{ 1e5, 0, 1e5 }, true);
        for (m.slots) |s| try testing.expectEqual(null, s);
        for (m.world.state) |s| try testing.expectEqual(World.State.free, s);
    }
};

fn openMirror(a: std.mem.Allocator, counting: *testing.FailingAllocator, source: Source, files: TestWorld) !Mirror {
    const w = try a.create(World);
    w.* = try World.open(counting.allocator(), testing.io, source, test_radius);
    errdefer w.deinit();
    // The slots, the height map as floats, the index and stream files and a region file's buffer, plus 64 KB of
    // bookkeeping.
    const bound = @as(usize, w.slot_count) * w.slot_capacity * 32 + 64 * 64 * 4 + files.index.len + files.stream.len + format.regionFileSize(3, TestWorld.densest) + 65536;
    try testing.expect(counting.allocated_bytes <= bound);
    // The stream's lines as the file holds them.
    try testing.expectEqual(@as(usize, 2), w.stream.len);
    try testing.expectEqual(@as(f32, 4), w.stream[0].source_reach);
    try testing.expectEqual(@as(f32, 1.2), w.stream[0].points[1].level);
    try testing.expectEqual(@as(usize, 0), w.stream[1].points.len);
    try testing.expectEqual(@as(u32, 1024), w.slot_capacity);
    try testing.expectEqual(@as(u32, 6 * 6 + regions_per_update), w.slot_count);
    const m: Mirror = .{ .world = w, .files = files, .slots = try a.alloc(?u32, w.slot_count), .since = try a.alloc(?usize, TestWorld.side * TestWorld.side), .held = counting.allocated_bytes, .counting = counting };
    @memset(m.slots, null);
    @memset(m.since, null);
    return m;
}

test "streaming on a scripted flight, from a folder on a worker thread and from memory" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const files = try TestWorld.write(a, testing.io, tmp.dir);
    for ([_]bool{ true, false }) |from_folder| {
        var counting: testing.FailingAllocator = .init(testing.allocator, .{});
        const source: Source = if (from_folder) .{ .folder = try tmp.dir.openDir(testing.io, ".", .{}) } else .{ .memory = files.memory() };
        var m = try openMirror(a, &counting, source, files);
        defer m.world.deinit();
        // In from outside one corner, across the world, along the border at x = 0, a jump, and back.
        try m.fly(.{ -3000, 50, -3000 }, .{ 3000, 50, 3000 }, 5, true);
        try m.fly(.{ 0, 50, 2500 }, .{ 0, 50, -2500 }, 5, true);
        try m.fly(.{ 1500, 50, -1500 }, .{ -1500, 50, 1500 }, 20, true);
        try m.contents();
        // Sitting on a border and on a corner of four regions, wobbling a metre: once loaded, nothing changes.
        for ([_]math.Vec3{ .{ 0, 0, 100 }, .{ 256, 0, -512 } }) |p| {
            for (0..max_wait + 1) |_| _ = try m.step(p, true);
            var changes: usize = 0;
            for (0..200) |i| changes += try m.step(p + math.Vec3{ if (i % 2 == 0) 1 else -1, 0, if (i % 3 == 0) 1 else -1 }, true);
            try testing.expectEqual(@as(usize, 0), changes);
        }
        try m.leave();
    }
}

test "streaming while the worker races the camera" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const files = try TestWorld.write(a, testing.io, tmp.dir);
    var counting: testing.FailingAllocator = .init(testing.allocator, .{});
    var m = try openMirror(a, &counting, .{ .folder = try tmp.dir.openDir(testing.io, ".", .{}) }, files);
    defer m.world.deinit();
    // Never waiting for the worker: fast flight with a jump every 50 updates.
    var prng: std.Random.DefaultPrng = .init(5);
    const random = prng.random();
    var p: math.Vec3 = .{ 0, 0, 0 };
    var heading: math.Vec3 = .{ 20, 0, 0 };
    for (0..3000) |i| {
        if (i % 50 == 0) {
            p = .{ random.float(f32) * 5000 - 2500, 0, random.float(f32) * 5000 - 2500 };
            const angle = random.float(f32) * std.math.tau;
            heading = .{ @cos(angle) * 20, 0, @sin(angle) * 20 };
        }
        p += heading;
        _ = try m.step(p, false);
    }
    // Then, standing still and letting the reads finish, the view fills as in the scripted flight.
    @memset(m.since, null);
    for (0..max_wait + 1) |_| _ = try m.step(p, true);
    try m.contents();
    try m.leave();
}

const SlotPlan = struct { offsets: []u32, dedicated: []u32 };

/// Try reserving the k largest regions individually. The rest still have a full
/// pool for the camera footprint plus pending reads. Never exceed the old size.
fn planSlots(a: std.mem.Allocator, counts: []align(1) const u32, limit: u32, maximum: u32) !SlotPlan {
    const Ranking = struct {
        fn larger(c: []align(1) const u32, i: u32, j: u32) bool {
            return c[i] > c[j] or (c[i] == c[j] and i < j);
        }
        fn capacity(n: u32) u32 {
            return std.mem.alignForward(u32, @max(n, 1), slot_granule);
        }
    };
    const order = try a.alloc(u32, counts.len);
    defer a.free(order);
    for (order, 0..) |*idx, i| idx.* = @intCast(i);
    std.mem.sort(u32, order, counts, Ranking.larger);
    var best: u64 = @as(u64, limit) * maximum;
    var extra: u64 = 0;
    var take: usize = 0;
    var common = maximum;
    for (order, 0..) |idx, k| {
        const cap = Ranking.capacity(counts[idx]);
        const cost = extra + @as(u64, limit) * cap;
        if (cost < best) {
            best = cost;
            take = k;
            common = cap;
        }
        extra += cap;
        if (extra >= best) break;
    }
    if (best > std.math.maxInt(u32)) return error.WorldTooLarge;
    const offsets = try a.alloc(u32, limit + take + 1);
    errdefer a.free(offsets);
    offsets[0] = 0;
    for (0..limit) |i| offsets[i + 1] = offsets[i] + common;
    for (order[0..take], limit..) |idx, i| offsets[i + 1] = offsets[i] + Ranking.capacity(counts[idx]);
    return .{ .offsets = offsets, .dedicated = try a.dupe(u32, order[0..take]) };
}

test "one exceptionally dense region only grows one slot" {
    const a = std.testing.allocator;
    const plan = try planSlots(a, &.{ 100, 100, 45000, 100, 100, 100 }, 4, 45056);
    defer a.free(plan.offsets);
    defer a.free(plan.dedicated);
    try std.testing.expectEqualSlices(u32, &.{2}, plan.dedicated);
    try std.testing.expectEqualSlices(u32, &.{ 0, 128, 256, 384, 512, 45568 }, plan.offsets);
}
