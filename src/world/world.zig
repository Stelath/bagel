const std = @import("std");
const builtin = @import("builtin");
const format = @import("world_format");
const math = @import("../math/math.zig");
const shared = @import("../render/shared.zig");

pub const hysteresis: f32 = 32;

pub const regions_per_update = 4;

/// A 2 KB boundary meets any GPU's alignment for storage buffer offsets.
const slot_granule = 64;

comptime {
    std.debug.assert(@sizeOf(format.Instance) == @sizeOf(shared.Instance));
    for (.{ "position", "scale", "rotation" }) |f| std.debug.assert(@offsetOf(format.Instance, f) == @offsetOf(shared.Instance, f));
}

pub const Source = union(enum) {
    folder: std.Io.Dir,
    memory: Memory,
};

pub const Memory = struct {
    index: []const u8,
    height: []const u8,
    regions: []const []const u8,
    maps: []const []const u8,
    stream: []const u8,
};

pub const Change = struct {
    slot: u32,
    region: ?u32,
    starts: []const u32,
};

pub const World = struct {
    index: format.Index,
    ground: format.Ground,
    stream: []const format.StreamLine,
    radius: f32,
    offsets: []const u32,
    dedicated: []const u32,
    instances: []shared.Instance,
    slot_capacity: u32,
    slot_count: u32,
    arena: std.heap.ArenaAllocator,
    io: std.Io,
    slots: Slots,
    state: []State,
    slot_region: []u32,
    region_slot: []u32,
    dirty: []bool,
    changes: []Change,
    candidates: []Candidate,
    empty: []const u32,
    memory: ?Memory,
    worker: ?*Worker,

    const none = std.math.maxInt(u32);
    const State = enum(u8) { free, loading, ready, shown };
    const Candidate = struct { region: u32, d2: f32 };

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
        const box: usize = @intFromFloat(@min(@as(f32, @floatFromInt(side)), @ceil(2 * (radius + hysteresis) / w.index.region_size) + 1));
        w.slot_count = @intCast(@min(side * side, box * box + regions_per_update));
        if (w.index.densest > std.math.maxInt(u32) - slot_granule) return error.WorldTooLarge;
        w.slot_capacity = std.mem.alignForward(u32, @max(w.index.densest, 1), slot_granule);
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
                    .buffer = try a.alloc(u8, @intCast(format.regionFileSize(kinds, w.index.densest) + 1)),
                };
                wk.thread = try std.Thread.spawn(.{}, Worker.run, .{wk});
                w.worker = wk;
            }
        }
        return w;
    }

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

    fn distance2(w: *const World, region: u32, px: f32, pz: f32) f32 {
        const size = w.index.region_size;
        const x0 = @as(f32, @floatFromInt(region % w.slots.side)) * size - w.index.size / 2;
        const z0 = @as(f32, @floatFromInt(region / w.slots.side)) * size - w.index.size / 2;
        const dx = @max(x0 - px, 0, px - (x0 + size));
        const dz = @max(z0 - pz, 0, pz - (z0 + size));
        return dx * dx + dz * dz;
    }

    fn nearestMissing(w: *World, px: f32, pz: f32, most: usize) []const Candidate {
        if (most == 0) return &.{};
        const half = w.index.size / 2;
        const last: f32 = @floatFromInt(w.slots.side - 1);
        const size = w.index.region_size;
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

const Slots = struct {
    instances: []shared.Instance,
    starts_all: []u32,
    offsets: []const u32,
    counts: []align(1) const u32,
    kinds: u32,
    side: u32,

    fn starts(s: Slots, slot: usize) []u32 {
        return s.starts_all[slot * (s.kinds + 1) ..][0 .. s.kinds + 1];
    }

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
    queue: [regions_per_update]Request = undefined,
    queued: usize = 0,
    done: [regions_per_update]Done = undefined,
    done_count: usize = 0,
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
        if (bytes.len == wk.buffer.len) return error.RegionDoesNotMatchIndex;
        try wk.slots.fill(r.region, r.slot, bytes);
    }
};

const testing = std.testing;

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
const test_box = (2 * test_radius + 255) / 256 + 1;
const max_wait = (test_box * test_box + regions_per_update - 1) / regions_per_update + 1;

const Mirror = struct {
    world: *World,
    files: TestWorld,
    slots: []?u32,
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
            try testing.expect(!seen[c.slot]);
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
            try testing.expectEqual(World.State.shown, m.world.state[slot]);
            try testing.expect(m.world.distance2(r, camera[0], camera[2]) < reach * reach);
            try testing.expectEqual(@as(u32, @intCast(slot)), m.world.region_slot[r]);
        } else try testing.expect(m.world.state[slot] != .shown);
        try testing.expect(loaded <= m.world.slot_count);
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
        try testing.expectEqual(m.held, m.counting.allocated_bytes);
        if (m.updates % 97 == 0) try m.contents();
        m.updates += 1;
        return changes.len;
    }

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
    const bound = @as(usize, w.slot_count) * w.slot_capacity * 32 + 64 * 64 * 4 + files.index.len + files.stream.len + format.regionFileSize(3, TestWorld.densest) + 65536;
    try testing.expect(counting.allocated_bytes <= bound);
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
        try m.fly(.{ -3000, 50, -3000 }, .{ 3000, 50, 3000 }, 5, true);
        try m.fly(.{ 0, 50, 2500 }, .{ 0, 50, -2500 }, 5, true);
        try m.fly(.{ 1500, 50, -1500 }, .{ -1500, 50, 1500 }, 20, true);
        try m.contents();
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
    @memset(m.since, null);
    for (0..max_wait + 1) |_| _ = try m.step(p, true);
    try m.contents();
    try m.leave();
}

const SlotPlan = struct { offsets: []u32, dedicated: []u32 };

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
