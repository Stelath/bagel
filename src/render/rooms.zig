//! Light indoors, part of the indirect light (gi.zig) and off unless a game asks: the clipmap's metre cells are wider
//! than a wall is thick, so rooms glow with the sky outside. Within some metres of the eye this keeps cells an eighth of
//! a metre a side instead, and wider ones round those out to 16 m, filled on the GPU from the triangles of
//! whatever is drawn (shaders/roombuild.slang), so a wall blocks whole. Each side of a cell that faces open air keeps the light arriving at it; rays from it read the
//! sides they meet, so bounces add up round by round, and go on through the clipmap to the sky
//! (shaders/roomlight.slang), and sides of one surface share what they found (shaders/roomsmooth.slang). The gather reads
//! the sides about a pixel (`roomLight` in shaders/rooms.slang) in place of its cones. It is a light map that makes
//! itself: once every side has its samples no ray is cast until something moves.
//!
//! Each box moves with the eye eight cells at a time and keeps the cells it still holds; when an instance moves only the
//! cells it left and those it reached are filled again. One box is filled a frame.
//!
//! shortcut: meshes given with `addMesh` and panes of glass block no light here, add them to the fill when a game builds
//! rooms of either.
//! shortcut: while anything moves, all light in its box is kept to `kept` samples; keep a change to the faces near it when
//! a game has something always on the move indoors and its walls still show it.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const sky = @import("sky.zig");
const panes = @import("panes.zig");

/// Mirrored by shaders/rooms.slang, as is the rest up to `Rooms`.
pub const dims = [3]i32{ 128, 64, 128 };
const cell_count = 128 * 64 * 128;
const sides = [2]f32{ 0.125, 0.25 };
const shift: math.Vec3 = .{ 0.047, 0.041, 0.053 };
const cell_words = sides.len * (3 * cell_count + cell_count / 32);
const face_capacity = 1 << 19;
const work_words = 2 + (1 << 16) + 2 * (1 << 18);
const threads = 65536;
const samples = 512;
/// Rays a face casts a turn, and in a hurry; `ray_count` of them to a sample.
const ray_count = 4;
const hurried = 16;
/// Frames in a hurry after which the light is settled.
pub const settled = samples / (hurried / ray_count);
pub const levels = sides.len;
/// Cells the eye strays from the box's middle before the box moves.
const slack = 8;
/// Of the turns of a face that is not new, the one it takes, so that the new ones come round sooner; mirrored by
/// `ROOM_TURNS` in shaders/rooms.slang.
const turns = 4;
/// Faces of each box whose turn it is each frame.
const lit = [2]u32{ 8192 * turns, 4096 * turns };
/// Samples a face's average keeps when something has moved or the light changed, so that it follows within a second or
/// two. A box that only moves with the eye keeps what its faces have.
const kept = 96;
/// Frames of each box between two fillings for things that move: someone walking about would have it filled every frame.
const between = [2]u32{ 8, 24 };
/// Frames without a change after which a quarter of those are: by then the light has all but settled.
const quiet = 300;
/// Frames after a cold start in which every face is lit every frame.
const start = 60;
/// World space, from its least corner to its greatest.
const Box = [2]math.Vec3;

pub const Rooms = struct {
    uniforms: [sides.len]gpu.Buffer,
    cells: gpu.Buffer,
    faces: gpu.Buffer,
    /// What each face's own rays found, in the same places.
    measured: gpu.Buffer,
    work: gpu.Buffer,
    /// Colours of the sides of the cells being filled.
    paint: gpu.Buffer,
    pipelines: struct { clear: gpu.ComputePipeline, list: gpu.ComputePipeline, walk: gpu.ComputePipeline, fill: gpu.ComputePipeline, bricks: gpu.ComputePipeline, faces: gpu.ComputePipeline, light: [2]gpu.ComputePipeline, smooth: [2]gpu.ComputePipeline },
    groups: ?Groups = null,
    boxes: [sides.len]Nest = .{ .{ .faces = 0 }, .{ .faces = 1 } },
    /// The lot of the face buffer no box uses.
    spare: u32 = sides.len,
    /// Lights every face every frame and by more rays, for stills: after `settled` frames the light is.
    hurry: bool = false,
    frame: u32 = 0,

    const Nest = struct {
        /// Its first cell; null before it is built.
        origin: ?[3]i32 = null,
        /// What to fill again: where something moved, or all of it.
        moved: ?Box = null,
        /// Its lot of the face buffer.
        faces: u32,
        /// Frames since something changed, and since all of it was built.
        since: u32 = 0,
        age: u32 = 0,
        /// Faces lit so far.
        spent: u32 = 0,
        /// Frames until it is filled again for what moves.
        rest: u32 = 0,

        /// Moves the box after the eye in cell `at`, and returns what has to be filled now; what moved, every `often` frames.
        fn next(b: *Nest, at: [3]f32, side: f32, often: u32) ?Build {
            if (b.origin) |*o| {
                for (o, 0..) |*from, k| {
                    const wanted = @as(i32, @intFromFloat(at[k])) - @divExact(dims[k], 2);
                    const by = wanted - from.*;
                    if (@abs(by) <= slack) continue;
                    from.* = wanted;
                    var lo = o.*;
                    var hi = o.*;
                    for (&hi, dims) |*h, n| h.* += n;
                    // Of the box's new place the cells it did not hold: one slab, as it moves along one axis a frame.
                    if (by > 0) lo[k] = @max(wanted, wanted - by + dims[k]) else hi[k] = @min(wanted + dims[k], wanted - by);
                    return .{ .lo = lo, .hi = hi, .fresh = true };
                }
                const m = b.moved orelse return null;
                if (b.rest > 0) return null;
                b.moved = null;
                const from_cell = inCells(m[0], side);
                const to_cell = inCells(m[1], side);
                var lo: [3]i32 = undefined;
                var hi: [3]i32 = undefined;
                for (&lo, &hi, o, dims, 0..) |*a, *c, from, n, k| {
                    a.* = @intFromFloat(std.math.clamp(from_cell[k], @as(f32, @floatFromInt(from)), @as(f32, @floatFromInt(from + n))));
                    c.* = @intFromFloat(std.math.clamp(to_cell[k] + 1, @as(f32, @floatFromInt(from)), @as(f32, @floatFromInt(from + n))));
                    if (a.* >= c.*) return null;
                }
                b.rest = often;
                return .{ .lo = lo, .hi = hi, .fresh = false };
            }
            var o: [3]i32 = undefined;
            for (&o, dims, 0..) |*from, n, k| from.* = @as(i32, @intFromFloat(at[k])) - @divExact(n, 2);
            b.* = .{ .origin = o, .faces = b.faces };
            return .{ .lo = o, .hi = .{ o[0] + dims[0], o[1] + dims[1], o[2] + dims[2] }, .fresh = true };
        }
    };
    const Build = struct { lo: [3]i32, hi: [3]i32, fresh: bool };

    const Groups = struct {
        instances: gpu.Buffer,
        terrain: gpu.Buffer,
        arrays: gpu.Texture,
        /// By box.
        of: [sides.len]struct { clear: gpu.BindGroup, list: gpu.BindGroup, walk: gpu.BindGroup, fill: gpu.BindGroup, bricks: gpu.BindGroup, faces: gpu.BindGroup, light: gpu.BindGroup, smooth: [2]gpu.BindGroup },
    };
    const clear_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .uniform, .texture, .uniform };
    const find_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .storage, .storage, .storage };
    const fill_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .texture, .sampler };
    const face_bindings = [_]gpu.Binding{ .storage, .uniform, .storage, .storage, .storage };
    const light_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage } ++ sky.own_bindings;
    const smooth_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .storage };
    /// What the gather takes, after its own.
    pub const bindings = [_]gpu.Binding{ .uniform, .storage, .storage };

    pub fn init(d: *gpu.Device) !Rooms {
        const storage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true };
        const pipeline = struct {
            fn pipeline(device: *gpu.Device, code: []const u8, entry: [:0]const u8, list: []const gpu.Binding) !gpu.ComputePipeline {
                return device.createComputePipeline(.{ .module = try device.createShaderModule(code), .entry = entry, .workgroup_size = 64, .bindings = list });
            }
        }.pipeline;
        var self: Rooms = .{
            .uniforms = undefined,
            .cells = try d.createBuffer(.{ .size = cell_words * 4 + @sizeOf(panes.LightWords), .usage = storage }),
            .faces = try d.createBuffer(.{ .size = (sides.len + 1) * face_capacity * 16, .usage = storage }),
            .measured = try d.createBuffer(.{ .size = (sides.len + 1) * face_capacity * 16, .usage = storage }),
            .work = try d.createBuffer(.{ .size = work_words * 4, .usage = storage }),
            .paint = try d.createBuffer(.{ .size = 6 * cell_count * 4, .usage = storage }),
            .pipelines = .{
                .clear = try pipeline(d, @embedFile("shaders/roombuild_clear"), "cs_clear", &clear_bindings),
                .list = try pipeline(d, @embedFile("shaders/roombuild_find"), "cs_list", find_bindings[0..5]),
                .walk = try pipeline(d, @embedFile("shaders/roombuild_find"), "cs_walk", &find_bindings),
                .fill = try pipeline(d, @embedFile("shaders/roombuild_fill"), "cs_fill", &fill_bindings),
                .bricks = try pipeline(d, @embedFile("shaders/roombuild"), "cs_bricks", face_bindings[0..2]),
                .faces = try pipeline(d, @embedFile("shaders/roombuild"), "cs_faces", &face_bindings),
                .light = .{ try pipeline(d, @embedFile("shaders/roomlight"), "cs_main", &light_bindings), try pipeline(d, @embedFile("shaders/roomlight_weather"), "cs_main", &light_bindings) },
                .smooth = .{ try pipeline(d, @embedFile("shaders/roomsmooth"), "cs_across", &smooth_bindings), try pipeline(d, @embedFile("shaders/roomsmooth"), "cs_along", &smooth_bindings) },
            },
        };
        d.writeBuffer(self.cells, cell_words * 4, &std.mem.zeroes([4]u8));
        for (&self.uniforms) |*u| u.* = try d.createBuffer(.{ .size = @sizeOf(shared.Rooms), .usage = .{ .uniform = true, .copy_dst = true } });
        return self;
    }

    /// Forgets all of it, as after a cut.
    pub fn reset(self: *Rooms) void {
        for (&self.boxes) |*b| b.origin = null;
    }

    /// Fills the cells within `radius` of `centre` again.
    pub fn touch(self: *Rooms, centre: math.Vec3, radius: f32) void {
        const r: math.Vec3 = @splat(radius);
        for (&self.boxes) |*b| b.moved = if (b.moved) |m| .{ @min(m[0], centre - r), @max(m[1], centre + r) } else .{ centre - r, centre + r };
    }

    /// For `bindings`.
    pub fn resources(self: *const Rooms) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = self.uniforms[0] }, .{ .buffer = self.cells }, .{ .buffer = self.faces } };
    }

    /// Fills what has to be of one box, then lights a round of each one's faces. `sun` is its illuminance, and
    /// `changed` when the light outside did, `traced` where rays read them.
    pub fn draw(self: *Rooms, r: *render.Renderer, frame: *gpu.Frame, eye: math.Vec3, grid: gpu.Buffer, sun: f32, changed: bool, traced: bool) !void {
        const d = r.device;
        try self.bind(r, grid);
        if (r.panes) |p| d.writeBuffer(self.cells, cell_words * 4, std.mem.sliceAsBytes(panes.lightWords(p.panes)[0 .. 1 + 14 * p.panes.len]));
        const groups = &self.groups.?;
        var build: ?Build = null;
        var built: usize = 0;
        // They take turns, so that a door on the move does not keep the wide one waiting.
        for (0..sides.len) |k| {
            built = (self.frame + k) % sides.len;
            build = self.boxes[built].next(inCells(eye, sides[built]), sides[built], between[built]);
            if (build != null) break;
        }
        if (build != null) std.mem.swap(u32, &self.spare, &self.boxes[built].faces);
        var origins: [sides.len][4]i32 = @splat(@splat(0));
        for (&origins, self.boxes) |*to, b| if (b.origin) |o| {
            to.* = .{ o[0], o[1], o[2], 1 };
        };
        var spent: [sides.len]u32 = undefined;
        for (&self.boxes, self.uniforms, &spent, lit, 0..) |*b, uniform, *threads_now, whole, k| {
            // What rays see for themselves the cells need tell only a bounce later.
            const budget = if (traced) whole / 2 else whole;
            const mine = build != null and built == k;
            b.age +|= 1;
            b.rest -|= 1;
            b.since = if (changed or (build != null and !build.?.fresh)) 0 else b.since +| 1;
            threads_now.* = if (b.age < start or self.hurry) face_capacity else if (b.since > quiet) budget / 4 else budget;
            var u: shared.Rooms = .{
                .origin = origins,
                .level = @intCast(k),
                .first = b.faces * face_capacity,
                .instances = r.activeCount(),
                .frame = self.frame,
                .threads = threads_now.*,
                .spent = b.spent,
                .shut = 1e-4 * sun,
                .rays = if (self.hurry) hurried else ray_count * r.gi.indoors.rays,
                // Until every face has had its turn.
                .most = if (b.since < turns * face_capacity / budget) kept else samples,
            };
            b.spent +%= threads_now.*;
            if (mine) {
                u.lo = .{ build.?.lo[0], build.?.lo[1], build.?.lo[2], @intFromBool(build.?.fresh) };
                u.hi = .{ build.?.hi[0], build.?.hi[1], build.?.hi[2], 0 };
            }
            d.writeBuffer(uniform, 0, std.mem.asBytes(&u));
        }
        if (build) |b| {
            const own = &groups.of[built];
            d.writeBuffer(self.work, 0, &std.mem.zeroes([8]u8));
            d.writeBuffer(self.faces, @as(u64, self.boxes[built].faces) * face_capacity * 16, &std.mem.zeroes([16]u8));
            const volume: u32 = @intCast((b.hi[0] - b.lo[0]) * (b.hi[1] - b.lo[1]) * (b.hi[2] - b.lo[2]));
            dispatch(r, frame, "rooms clear", self.pipelines.clear, own.clear, volume);
            if (r.activeCount() > 0) {
                dispatch(r, frame, "rooms list", self.pipelines.list, own.list, r.activeCount());
                dispatch(r, frame, "rooms walk", self.pipelines.walk, own.walk, threads);
                dispatch(r, frame, "rooms fill", self.pipelines.fill, own.fill, threads);
            }
            dispatch(r, frame, "rooms bricks", self.pipelines.bricks, own.bricks, cell_count / 64);
            dispatch(r, frame, "rooms faces", self.pipelines.faces, own.faces, cell_count);
        }
        // Both boxes at once: each waits for its slowest ray. What one reads of the other's faces is this frame's or the last's.
        var light = frame.beginComputePass();
        r.label("rooms light");
        light.setPipeline(self.pipelines.light[@intFromBool(r.sky.weather)]);
        for (groups.of, spent, self.boxes) |own, n, b| if (b.origin != null) {
            light.setBindGroup(own.light);
            light.dispatch(std.math.divCeil(u32, n, 64) catch unreachable);
        };
        light.end();
        for (groups.of, spent, self.boxes) |own, n, b| if (b.origin != null) {
            for (self.pipelines.smooth, own.smooth) |pipeline, group| dispatch(r, frame, "rooms smooth", pipeline, group, n);
        };
        self.frame +%= 1;
    }

    /// Tells what reads the cells that there are none, where rays find the light in the open.
    pub fn leaveOut(self: *Rooms, r: *render.Renderer, grid: gpu.Buffer, sun: f32) !void {
        try self.bind(r, grid);
        for (self.uniforms, 0..) |uniform, k| r.device.writeBuffer(uniform, 0, std.mem.asBytes(&shared.Rooms{ .level = @intCast(k), .first = 0, .instances = 0, .frame = self.frame, .threads = 0, .spent = 0, .shut = 1e-4 * sun, .rays = 0, .most = 0 }));
        self.frame +%= 1;
    }

    /// The cell that holds `p`, of cells `side` wide.
    fn inCells(p: math.Vec3, side: f32) [3]f32 {
        const at: math.Vec3 = @floor((p - shift) / @as(math.Vec3, @splat(side)));
        return at;
    }

    fn dispatch(r: *render.Renderer, frame: *gpu.Frame, name: []const u8, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, count: u32) void {
        var pass = frame.beginComputePass();
        r.label(name);
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(std.math.divCeil(u32, count, 64) catch unreachable);
        pass.end();
    }

    fn bind(self: *Rooms, r: *render.Renderer, grid: gpu.Buffer) !void {
        const d = r.device;
        const st = r.stream.?;
        const ground = if (r.terrain) |*x| .{ x.uniform_buffer, x.heights } else .{ r.clipmap.no_terrain.uniform, r.clipmap.no_terrain.heights };
        if (self.groups) |g| if (std.meta.eql(g.instances, st.instances) and std.meta.eql(g.terrain, ground[0]) and std.meta.eql(g.arrays, st.arrays[0][0])) return;
        self.reset();
        const p = &self.pipelines;
        const own = sky.own_bindings.len;
        const air = r.sky.resources()[0..own].*;
        var g: Groups = .{ .instances = st.instances, .terrain = ground[0], .arrays = st.arrays[0][0], .of = undefined };
        for (&g.of, self.uniforms) |*of, uniform| {
            const u: gpu.Resource = .{ .buffer = uniform };
            const find = [_]gpu.Resource{ u, .{ .buffer = st.instances }, .{ .buffer = st.instance_meshes }, .{ .buffer = st.meshes }, .{ .buffer = self.work }, .{ .buffer = st.selectables } };
            const build = [_]gpu.Resource{ .{ .buffer = self.cells }, u, .{ .buffer = self.faces }, .{ .buffer = self.paint }, .{ .buffer = self.measured } };
            const share = [_]gpu.Resource{ u, .{ .buffer = self.cells }, .{ .buffer = self.faces }, .{ .buffer = self.measured } };
            of.* = .{
                .clear = try d.createBindGroup(p.clear, &.{ u, .{ .buffer = self.cells }, .{ .buffer = self.paint }, .{ .buffer = ground[0] }, .{ .texture = ground[1] }, air[0] }),
                .list = try d.createBindGroup(p.list, find[0..5]),
                .walk = try d.createBindGroup(p.walk, &find),
                .fill = try d.createBindGroup(p.fill, &.{
                    u,                               .{ .buffer = self.cells },       .{ .buffer = self.paint },       .{ .buffer = self.work },        .{ .buffer = st.instances }, .{ .buffer = st.clusters }, .{ .buffer = st.indices }, .{ .buffer = st.vertices }, .{ .buffer = st.materials },
                    .{ .texture = st.arrays[0][0] }, .{ .texture = st.arrays[0][1] }, .{ .texture = st.arrays[0][2] }, .{ .texture = st.arrays[0][3] }, .{ .sampler = r.sampler },
                }),
                .bricks = try d.createBindGroup(p.bricks, build[0..2]),
                .faces = try d.createBindGroup(p.faces, &build),
                .light = try d.createBindGroup(p.light[0], &([_]gpu.Resource{ u, .{ .buffer = r.sky.gi.uniform }, .{ .buffer = self.cells }, .{ .buffer = self.faces }, .{ .buffer = grid }, .{ .buffer = self.measured } } ++ air)),
                .smooth = .{ try d.createBindGroup(p.smooth[0], &share), try d.createBindGroup(p.smooth[1], &share) },
            };
        }
        self.groups = g;
    }
};

test "a box is filled at once where the eye goes, and in turns where things move" {
    var b: Rooms.Nest = .{ .faces = 0 };
    try std.testing.expect(b.next(.{ 0, 0, 0 }, 0.5, 8).?.fresh);
    const moved: Box = .{ .{ 1, 1, 1 }, .{ 2, 2, 2 } };
    b.moved = moved;
    try std.testing.expect(!b.next(.{ 0, 0, 0 }, 0.5, 8).?.fresh);
    b.moved = moved;
    for (0..8) |_| {
        try std.testing.expectEqual(null, b.next(.{ 0, 0, 0 }, 0.5, 8));
        b.rest -|= 1;
    }
    const again = b.next(.{ 0, 0, 0 }, 0.5, 8).?;
    try std.testing.expect(again.hi[0] - again.lo[0] == 3 and b.moved == null);
    b.moved = moved;
    try std.testing.expect(b.next(.{ 9, 0, 0 }, 0.5, 8).?.fresh);
}

test "shaders repeat these constants" {
    try shared.expectMirrored("rooms.slang", .{ .{ "ROOM_DIM", dims }, .{ "ROOM_CELLS", cell_count }, .{ "ROOM_LEVELS", sides.len }, .{ "ROOM_SHIFT", @as([3]f32, shift) }, .{ "ROOM_FACES", face_capacity }, .{ "ROOM_RAYS", ray_count }, .{ "ROOM_TURNS", turns }, .{ "ROOM_SAMPLES", samples }, .{ "ROOM_THREADS", threads } });
}
