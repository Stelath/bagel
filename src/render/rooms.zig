const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const Stage = @import("stage.zig").Stage;
const Solids = @import("solids.zig").Solids;
const Lighting = @import("lighting.zig").Lighting;
const sky = @import("sky.zig");
const glazing = @import("glazing.zig");

pub const dims = [3]i32{ 128, 64, 128 };
const cell_count = 128 * 64 * 128;
const sides = [2]f32{ 0.125, 0.25 };
const shift: math.Vec3 = .{ 0.047, 0.041, 0.053 };
const cell_words = sides.len * (3 * cell_count + cell_count / 32);
const face_capacity = 1 << 19;
const work_words = 2 + (1 << 16) + 2 * (1 << 18);
const threads = 65536;
const samples = 512;
const ray_count = 4;
const hurried = 16;
pub const settled = samples / (hurried / ray_count);
pub const levels = sides.len;
const slack = 8;
const turns = 4;
const lit = [2]u32{ 8192 * turns, 4096 * turns };
const kept = 96;
const between = [2]u32{ 8, 24 };
const quiet = 300;
const start = 60;
const Box = [2]math.Vec3;

pub const Rooms = struct {
    uniforms: [sides.len]gpu.Buffer,
    cells: gpu.Buffer,
    faces: gpu.Buffer,
    measured: gpu.Buffer,
    work: gpu.Buffer,
    paint: gpu.Buffer,
    pipelines: struct { clear: gpu.ComputePipeline, list: gpu.ComputePipeline, walk: gpu.ComputePipeline, fill: gpu.ComputePipeline, bricks: gpu.ComputePipeline, faces: gpu.ComputePipeline, light: [2]gpu.ComputePipeline, smooth: [2]gpu.ComputePipeline },
    groups: ?Groups = null,
    boxes: [sides.len]Nest = .{ .{ .faces = 0 }, .{ .faces = 1 } },
    spare: u32 = sides.len,
    hurry: bool = false,
    frame: u32 = 0,

    const Nest = struct {
        origin: ?[3]i32 = null,
        moved: ?Box = null,
        faces: u32,
        since: u32 = 0,
        age: u32 = 0,
        spent: u32 = 0,
        rest: u32 = 0,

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
        of: [sides.len]struct { clear: gpu.BindGroup, list: gpu.BindGroup, walk: gpu.BindGroup, fill: gpu.BindGroup, bricks: gpu.BindGroup, faces: gpu.BindGroup, light: gpu.BindGroup, smooth: [2]gpu.BindGroup },
    };
    const clear_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .uniform, .texture, .uniform };
    const find_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .storage, .storage, .storage };
    const fill_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .texture, .sampler };
    const face_bindings = [_]gpu.Binding{ .storage, .uniform, .storage, .storage, .storage };
    const light_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage } ++ sky.bindings;
    const smooth_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .storage };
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
            .cells = try d.createBuffer(.{ .size = cell_words * 4 + @sizeOf(glazing.LightWords), .usage = storage }),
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

    pub fn reset(self: *Rooms) void {
        for (&self.boxes) |*b| b.origin = null;
    }

    pub fn touch(self: *Rooms, centre: math.Vec3, radius: f32) void {
        const r: math.Vec3 = @splat(radius);
        for (&self.boxes) |*b| b.moved = if (b.moved) |m| .{ @min(m[0], centre - r), @max(m[1], centre + r) } else .{ centre - r, centre + r };
    }

    pub fn resources(self: *const Rooms) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = self.uniforms[0] }, .{ .buffer = self.cells }, .{ .buffer = self.faces } };
    }

    pub const Lit = struct { sun: f32, changed: bool, traced: bool, rays: u32 };

    pub fn draw(self: *Rooms, s: *const Stage, solids: *const Solids, light: Lighting, ground: [2]gpu.Resource, panes: *const glazing.Layer, grid: gpu.Buffer, by: Lit) !void {
        const d = s.device;
        const eye = s.unjittered.lod.eye;
        try self.bind(d, solids, light, ground, grid);
        panes.writeLight(d, self.cells, cell_words * 4);
        const groups = &self.groups.?;
        var build: ?Build = null;
        var built: usize = 0;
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
            const budget = if (by.traced) whole / 2 else whole;
            const mine = build != null and built == k;
            b.age +|= 1;
            b.rest -|= 1;
            b.since = if (by.changed or (build != null and !build.?.fresh)) 0 else b.since +| 1;
            threads_now.* = if (b.age < start or self.hurry) face_capacity else if (b.since > quiet) budget / 4 else budget;
            var u: shared.Rooms = .{
                .origin = origins,
                .level = @intCast(k),
                .first = b.faces * face_capacity,
                .instances = solids.activeCount(),
                .frame = self.frame,
                .threads = threads_now.*,
                .spent = b.spent,
                .shut = 1e-4 * by.sun,
                .rays = if (self.hurry) hurried else ray_count * by.rays,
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
            dispatch(s, "rooms clear", self.pipelines.clear, own.clear, volume);
            if (solids.activeCount() > 0) {
                dispatch(s, "rooms list", self.pipelines.list, own.list, solids.activeCount());
                dispatch(s, "rooms walk", self.pipelines.walk, own.walk, threads);
                dispatch(s, "rooms fill", self.pipelines.fill, own.fill, threads);
            }
            dispatch(s, "rooms bricks", self.pipelines.bricks, own.bricks, cell_count / 64);
            dispatch(s, "rooms faces", self.pipelines.faces, own.faces, cell_count);
        }
        var pass = s.frame.beginComputePass();
        s.passes.label("rooms light");
        pass.setPipeline(self.pipelines.light[@intFromBool(s.weather)]);
        for (groups.of, spent, self.boxes) |own, n, b| if (b.origin != null) {
            pass.setBindGroup(own.light);
            pass.dispatch(std.math.divCeil(u32, n, 64) catch unreachable);
        };
        pass.end();
        for (groups.of, spent, self.boxes) |own, n, b| if (b.origin != null) {
            for (self.pipelines.smooth, own.smooth) |pipeline, group| dispatch(s, "rooms smooth", pipeline, group, n);
        };
        self.frame +%= 1;
    }

    pub fn leaveOut(self: *Rooms, s: *const Stage, solids: *const Solids, light: Lighting, ground: [2]gpu.Resource, grid: gpu.Buffer, sun: f32) !void {
        try self.bind(s.device, solids, light, ground, grid);
        for (self.uniforms, 0..) |uniform, k| s.device.writeBuffer(uniform, 0, std.mem.asBytes(&shared.Rooms{ .level = @intCast(k), .first = 0, .instances = 0, .frame = self.frame, .threads = 0, .spent = 0, .shut = 1e-4 * sun, .rays = 0, .most = 0 }));
        self.frame +%= 1;
    }

    fn inCells(p: math.Vec3, side: f32) [3]f32 {
        const at: math.Vec3 = @floor((p - shift) / @as(math.Vec3, @splat(side)));
        return at;
    }

    fn dispatch(s: *const Stage, name: []const u8, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, count: u32) void {
        var pass = s.frame.beginComputePass();
        s.passes.label(name);
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(std.math.divCeil(u32, count, 64) catch unreachable);
        pass.end();
    }

    fn bind(self: *Rooms, d: *gpu.Device, solids: *const Solids, light: Lighting, ground: [2]gpu.Resource, grid: gpu.Buffer) !void {
        const st = solids.stream.?;
        if (self.groups) |g| if (std.meta.eql(g.instances, st.instances) and std.meta.eql(g.terrain, ground[0].buffer) and std.meta.eql(g.arrays, st.arrays[0][0])) return;
        self.reset();
        const p = &self.pipelines;
        const air = light.sky.resources();
        var g: Groups = .{ .instances = st.instances, .terrain = ground[0].buffer, .arrays = st.arrays[0][0], .of = undefined };
        for (&g.of, self.uniforms) |*of, uniform| {
            const u: gpu.Resource = .{ .buffer = uniform };
            const find = [_]gpu.Resource{ u, .{ .buffer = st.instances }, .{ .buffer = st.instance_meshes }, .{ .buffer = st.meshes }, .{ .buffer = self.work }, .{ .buffer = st.selectables } };
            const build = [_]gpu.Resource{ .{ .buffer = self.cells }, u, .{ .buffer = self.faces }, .{ .buffer = self.paint }, .{ .buffer = self.measured } };
            const share = [_]gpu.Resource{ u, .{ .buffer = self.cells }, .{ .buffer = self.faces }, .{ .buffer = self.measured } };
            of.* = .{
                .clear = try d.createBindGroup(p.clear, &.{ u, .{ .buffer = self.cells }, .{ .buffer = self.paint }, ground[0], ground[1], air[0] }),
                .list = try d.createBindGroup(p.list, find[0..5]),
                .walk = try d.createBindGroup(p.walk, &find),
                .fill = try d.createBindGroup(p.fill, &.{
                    u,                               .{ .buffer = self.cells },       .{ .buffer = self.paint },       .{ .buffer = self.work },        .{ .buffer = st.instances },    .{ .buffer = st.clusters }, .{ .buffer = st.indices }, .{ .buffer = st.vertices }, .{ .buffer = st.materials },
                    .{ .texture = st.arrays[0][0] }, .{ .texture = st.arrays[0][1] }, .{ .texture = st.arrays[0][2] }, .{ .texture = st.arrays[0][3] }, .{ .sampler = solids.sampler },
                }),
                .bricks = try d.createBindGroup(p.bricks, build[0..2]),
                .faces = try d.createBindGroup(p.faces, &build),
                .light = try d.createBindGroup(p.light[0], &([_]gpu.Resource{ u, .{ .buffer = light.bounced.uniform }, .{ .buffer = self.cells }, .{ .buffer = self.faces }, .{ .buffer = grid }, .{ .buffer = self.measured } } ++ air)),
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
