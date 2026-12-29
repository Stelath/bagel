//! The self-test's checks of light indoors (src/render/rooms.zig), after the indirect light's: rooms with walls 0.2 m thick,
//! under a uniform sky of radiance 1 with no sun, seen from inside once their light has settled.
//!
//! (r1) A closed room is black: the most irradiance at any gathered texel within `most_leak` of open ground's. (r2) A room
//! with one window: at texels of the wall across from it and what is about that, no nearer than `margin` to a corner, the
//! irradiance against a CPU path tracer's: the mean ratio within `mean_off` of 1, none off by more than `most_off`.
//! (r4) The same with two sheets of glass and an insect screen in the window. (r6) Where rays find the light, lit as the open
//! air is, whose cells are a metre wide: down a dark gap between two boxes, the mean ratio within `gap_off` of 1. (r3) A walk
//! through that with the pane, on which the cells move with the eye, leaves the light that has settled as it is. (r5) Where
//! rays find the light, a turn does not bring grain into view: at the picture's edge, in places that lay outside the last one,
//! it strays from its mean by `most_grain` at most.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const render = @import("renderer.zig");
const gi = @import("gi.zig");
const rooms = @import("rooms.zig");
const Environment = @import("environment.zig").Environment;

const most_leak = 0.0005;
const mean_off = 0.05;
const most_off = 0.2;
const gap_off = 0.15;
const margin = 0.3;
const albedo = 0.6;
const paths = 65536;
const bounces = 12;
const walk_far = 2.5;
const walk_frames = 30;
const most_grain = 0.1;
/// How far the eye turns to and fro, about in radians, and how often.
const turn = 0.06;
const turns = 32;
/// Of the inside, about the room's middle, and of the window in its wall towards -z.
const half: math.Vec3 = .{ 2.03, 1.31, 2.57 };
const window = [2]f32{ 0.6, 0.5 };
const thick = 0.2;
const eye: math.Vec3 = .{ 0.3, 0.2, -2.1 };
const ahead: math.Vec3 = .{ -0.1, -0.15, 1 };
const fov = std.math.pi / 3.0;
/// Where the rooms' middles stand: the closed one's, that with a window, that with boxes, and that with a pane in it.
const places = [4]math.Vec3{ .{ 0, 0, 0 }, .{ 40, 0, 0 }, .{ 120, 0, 0 }, .{ 80, 0, 0 } };
const boxed = 2;
const glazed = 3;
const pane: @import("panes.zig").Pane = .{
    .corner = places[glazed] + math.Vec3{ -window[0], -window[1], pane_z },
    .across = .{ 2 * window[0], 0, 0 },
    .up = .{ 0, 2 * window[1], 0 },
    .sheets = 2,
    .screen = 0.3,
};
const pane_z = -half[2] - thick / 2.0;

const Block = [2]math.Vec3;

/// The room's walls. The last four are about the window; a closed room has one in their place.
const walls = blk: {
    const o = half + @as(math.Vec3, @splat(thick));
    const z = [2]f32{ -o[2], -half[2] };
    const w = window;
    break :blk [_]Block{
        .{ .{ -o[0], -o[1], half[2] }, .{ o[0], o[1], o[2] } },
        .{ .{ -o[0], -o[1], -half[2] }, .{ -half[0], o[1], half[2] } },
        .{ .{ half[0], -o[1], -half[2] }, .{ o[0], o[1], half[2] } },
        .{ .{ -half[0], -o[1], -half[2] }, .{ half[0], -half[1], half[2] } },
        .{ .{ -half[0], half[1], -half[2] }, .{ half[0], o[1], half[2] } },
        .{ .{ -o[0], -o[1], z[0] }, .{ -w[0], o[1], z[1] } },
        .{ .{ w[0], -o[1], z[0] }, .{ o[0], o[1], z[1] } },
        .{ .{ -w[0], -o[1], z[0] }, .{ w[0], -w[1], z[1] } },
        .{ .{ -w[0], w[1], z[0] }, .{ w[0], o[1], z[1] } },
    };
};
/// Two boxes with a gap between them along the way the eye looks, and their tops below it.
const gap = [2]f32{ 0.19, 0.41 };
const box_top = -0.35;
const with_boxes = walls ++ [_]Block{
    .{ .{ -1.2, -half[1], -0.9 }, .{ gap[0], box_top, 1.6 } },
    .{ .{ gap[1], -half[1], -0.9 }, .{ 1.6, box_top, 1.6 } },
};
const shut = walls[0..5].* ++ [_]Block{.{ .{ walls[5][0][0], walls[5][0][1], walls[5][0][2] }, .{ walls[6][1][0], walls[6][1][1], walls[6][1][2] } }};

pub const RoomTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    room: usize = 0,
    index: usize = 0,
    /// Of the small cells before the walk.
    origin: ?[3]i32 = null,
    pending: bool = false,
    /// Of the light at each place looked at, over the frames so far.
    sums: [grid[1]][grid[0]]f32 = @splat(@splat(0)),
    taken: u32 = 0,
    /// Of the light down the picture's edge while the eye turns: its sum and that of its squares.
    edge: [16][2]f32 = @splat(@splat(0)),
    failed: bool = false,

    /// Places looked at across and down, and frames whose mean is judged where light is by rays, which are right on average.
    const grid = [2]u32{ 12, 8 };
    const traced_frames = 48;
    /// Frames it takes, with some for the readbacks.
    pub const frame_allowance = places.len * (rooms.settled + 2 * rooms.levels + 4 * traced_frames + 8) + 2 * (turns + 1) + walk_frames + 8;

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !RoomTest {
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.taa.on = false;
        r.gi.rooms = true;
        r.gi.bounce_stride = 3;
        r.clipmap.furnace = .{ .radiance = @splat(1), .albedo = true };
        inline for (.{ &shut, &walls, &with_boxes, &walls }, places) |blocks, place| {
            const id = try addRoom(&r, allocator, blocks);
            try r.addInstances(allocator, id, &.{.{ .position = place, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }});
        }
        try r.drawPanes(allocator, &.{pane}, &.{ 255, 255, 255, 0 });
        return .{ .allocator = allocator, .device = device, .renderer = r };
    }

    pub fn deinit(self: *RoomTest) void {
        self.renderer.deinit(self.allocator);
    }

    /// One frame. Null while checks remain, then whether both passed.
    pub fn frame(self: *RoomTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) {
            const bytes = d.readback() orelse return null;
            self.pending = false;
            const texels = std.mem.bytesAsSlice([4]f16, bytes);
            const s = d.size();
            const factor = self.renderer.clipmap.laid(self.renderer.gi, s);
            if (self.room == places.len) {
                for (&self.edge, 0..) |*e, j| {
                    const light: f32 = texels[(2 * j + 1) * s[1] / (2 * self.edge.len * factor) * gi.light_size[0] + 16 / factor][1];
                    e.* = .{ e[0] + light, e[1] + light * light };
                }
            } else for (&self.sums, 0..) |*row, j| for (row, 0..) |*sum, i| {
                const at = self.texel(i, j);
                sum.* += texels[at[1] * gi.light_size[0] + at[0]][1];
            };
            self.taken += 1;
            if (self.room == places.len) {
                if (self.taken == turns) self.checkEdge();
            } else if (self.taken < @as(u32, if (d.supportsRays()) traced_frames else 1)) {
                self.index -= 1;
            } else {
                self.check();
                self.sums = @splat(@splat(0));
                self.taken = 0;
                self.room += 1;
                self.index = 0;
            }
        }
        const r = &self.renderer;
        if (self.room == places.len and !d.supportsRays()) self.room += 1;
        const turning = self.room == places.len;
        const walking = self.room > places.len;
        const near = if (r.clipmap.rooms) |*x| &x.near else null;
        if (walking and self.index == walk_frames) {
            const from = self.origin.?;
            const to = near.?.boxes[0].origin.?;
            self.report(!std.meta.eql(from, to) and near.?.boxes[0].since >= rooms.settled, "light indoors (r3): walking {d} m moved the cells from {any} to {any}, and their light has gone {d} frames without starting over ({d} wanted)", .{ walk_far, from, to, near.?.boxes[0].since, rooms.settled });
            return !self.failed;
        }
        if (walking and self.index == 0) self.origin = near.?.boxes[0].origin;
        const at = places[@min(self.room, places.len - 1)] + eye + @as(math.Vec3, .{ 0, 0, if (walking) walk_far * @as(f32, @floatFromInt(self.index)) / walk_frames else 0 });
        // Only with anti-aliasing is there a last picture, which no place in the first of the turn was in.
        r.taa.on = turning;
        const way = if (turning and self.index & 1 == 0) ahead + math.Vec3{ turn, 0, 0 } else ahead;
        r.gi.rooms = self.room != boxed;
        r.gi.rays = if (!walking and self.index == rooms.settled + 2 * rooms.levels - 1) 32 else 1;
        try r.render(self.allocator, &f, .init(d.size(), at, at + way, fov, 0.1), .{});
        if (self.index == 0 and !turning) if (r.clipmap.rooms) |*x| {
            x.near.hurry = true;
        };
        self.index += 1;
        if (turning) {
            if (self.index & 1 == 1 and self.index > 1) {
                f.readTexture(r.sky.gi.texture);
                self.pending = true;
            }
        } else if (!walking and self.index == rooms.settled + 2 * rooms.levels) {
            f.readTexture(r.sky.gi.texture);
            self.pending = true;
        }
        return null;
    }

    fn checkEdge(self: *RoomTest) void {
        var grain: f32 = 0;
        for (self.edge) |e| {
            const mean = e[0] / turns;
            grain += @sqrt(@max(e[1] / turns - mean * mean, 0)) / mean / self.edge.len;
        }
        self.report(grain <= most_grain, "light indoors (r5): as the eye turns, what comes into view strays by {d:.3} from its mean light ({d} allowed)", .{ grain, most_grain });
        self.room += 1;
        self.index = 0;
    }

    fn check(self: *RoomTest) void {
        if (self.room == boxed and !self.device.supportsRays()) return;
        const s = self.device.size();
        const factor = self.renderer.clipmap.laid(self.renderer.gi, s);
        const forward = math.normalize(ahead);
        const right = math.normalize(math.cross(forward, .{ 0, 1, 0 }));
        const up = math.cross(right, forward);
        const tall = @tan(fov / 2.0);
        var rng = std.Random.DefaultPrng.init(3);
        var most: f32 = 0;
        var off: f32 = 1;
        var logs: f32 = 0;
        var counted: f32 = 0;
        const blocks: []const Block = if (self.room == boxed) &with_boxes else &walls;
        for (0..grid[1]) |j| for (0..grid[0]) |i| {
            const x, const y = self.texel(i, j);
            const got = self.sums[j][i] / @as(f32, @floatFromInt(self.taken));
            most = @max(most, got);
            if (self.room == 0) continue;
            const px = (@as(f32, @floatFromInt(x * factor + factor / 2)) + 0.5) / @as(f32, @floatFromInt(s[0])) * 2 - 1;
            const py = 1 - (@as(f32, @floatFromInt(y * factor + factor / 2)) + 0.5) / @as(f32, @floatFromInt(s[1])) * 2;
            const aspect = @as(f32, @floatFromInt(s[0])) / @as(f32, @floatFromInt(s[1]));
            const h = hit(blocks, eye, math.normalize(forward + right * splat(px * tall * aspect) + up * splat(py * tall))) orelse continue;
            if (self.room == boxed) {
                if (h.at[0] < gap[0] - 0.01 or h.at[0] > gap[1] + 0.01 or h.at[1] > box_top - 0.1 or h.at[2] < -0.8) continue;
            } else {
                var near: u32 = 0;
                for (@as([3]f32, h.at), @as([3]f32, half)) |v, edge| near += @intFromBool(edge - @abs(v) < margin);
                if (near > 1) continue;
            }
            const want = irradiance(blocks, h.at, h.normal, self.room == glazed, rng.random());
            logs += @log(got / want);
            off = @max(off, got / want, want / got);
            counted += 1;
        };
        if (self.room == 0) {
            self.report(most <= most_leak * std.math.pi, "light indoors (r1): in a closed room the most irradiance is {d:.5} of open ground's ({d} allowed)", .{ most / std.math.pi, most_leak });
        } else if (self.room == boxed) {
            const mean = @exp(logs / @max(counted, 1));
            self.report(counted > 8 and @abs(mean - 1) <= gap_off, "light indoors (r6): between two boxes, lit as the open air is, at {d} places the irradiance {d:.3} times a path tracer's (mean; {d} off allowed), at most {d:.2} times off", .{ counted, mean, gap_off, off });
        } else {
            const mean = @exp(logs / @max(counted, 1));
            self.report(counted > 20 and @abs(mean - 1) <= mean_off and off <= 1 + most_off, "light indoors (r{d}): in a room with one window{s}, at {d} places the irradiance {d:.3} times a path tracer's (mean; {d} off allowed), at most {d:.2} times off ({d} allowed)", .{ @as(u32, if (self.room == 1) 2 else 4), if (self.room == 1) "" else " of glass behind a screen", counted, mean, mean_off, off, 1 + most_off });
        }
    }

    /// The texel of the light at place `i`, `j` of those looked at: all over the picture, or where the gap shows.
    fn texel(self: *RoomTest, i: usize, j: usize) [2]u32 {
        const s = self.device.size();
        const factor = self.renderer.clipmap.laid(self.renderer.gi, s);
        const from: [2]u32, const part: [2]u32 = if (self.room == boxed) .{ .{ 40, 50 }, .{ 8, 50 } } else .{ .{ 0, 0 }, .{ 100, 100 } };
        var at: [2]u32 = undefined;
        for (&at, [2]usize{ i, j }, grid, from, part, s) |*to, k, n, f, share, size| to.* = @intCast((f * 2 * n + (2 * k + 1) * share) * size / (200 * n * factor));
        return at;
    }

    fn report(self: *RoomTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// A mesh of one cluster.
fn addRoom(r: *render.Renderer, allocator: std.mem.Allocator, blocks: []const Block) !render.MeshId {
    var vertices: [with_boxes.len * 24]baked.Vertex = undefined;
    var indices: [with_boxes.len * 36]u32 = undefined;
    for (blocks, 0..) |block, i| for (0..6) |side| {
        const b: [2][3]f32 = .{ block[0], block[1] };
        const k = side / 2;
        const out: f32 = if (side % 2 == 0) 1 else -1;
        const first = (6 * i + side) * 4;
        for (vertices[first..][0..4], [4][2]u1{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |*v, c| {
            var p: [3]f32 = undefined;
            p[k] = b[1 - side % 2][k];
            p[(k + 1) % 3] = b[c[0]][(k + 1) % 3];
            p[(k + 2) % 3] = b[c[1]][(k + 2) % 3];
            var n: [3]f32 = @splat(0);
            n[k] = out;
            v.* = .{ .position = p, .normal = n };
        }
        const order: [6]u32 = if (out > 0) .{ 0, 1, 2, 0, 2, 3 } else .{ 0, 2, 1, 0, 3, 2 };
        for (indices[(6 * i + side) * 6 ..][0..6], order) |*to, o| to.* = @intCast(first + o);
    };
    const sphere: [4]f32 = .{ 0, 0, 0, math.length(half) + 2 * thick };
    return r.addBakedMesh(allocator, .{
        .bounds = sphere,
        .vertices = vertices[0 .. blocks.len * 24],
        .indices = indices[0 .. blocks.len * 36],
        .clusters = &.{.{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = std.math.floatMax(f32), .index_offset = 0, .triangle_count_material = baked.Cluster.pack(@intCast(blocks.len * 12), 0) }},
        .materials = &.{.{ .base_color_factor = .{ albedo, albedo, albedo, 1 }, .metallic_factor = 0 }},
        .textures = &.{},
        .texture_data = &.{},
    });
}

const Hit = struct { at: math.Vec3, normal: math.Vec3 };

/// The first of `blocks` from `o` along unit `d`.
fn hit(blocks: []const Block, o: math.Vec3, d: math.Vec3) ?Hit {
    var nearest = std.math.inf(f32);
    var normal: math.Vec3 = undefined;
    for (blocks) |b| {
        const a = (b[0] - o) / d;
        const c = (b[1] - o) / d;
        const enter: [3]f32 = @min(a, c);
        const t = @max(enter[0], enter[1], enter[2]);
        if (t <= 0 or t >= nearest or t > @reduce(.Min, @max(a, c))) continue;
        nearest = t;
        normal = @splat(0);
        for (0..3) |k| if (enter[k] == t) {
            var n: [3]f32 = @splat(0);
            n[k] = if (@as([3]f32, d)[k] > 0) -1 else 1;
            normal = n;
        };
    }
    return if (nearest == std.math.inf(f32)) null else .{ .at = o + d * splat(nearest), .normal = normal };
}

fn irradiance(blocks: []const Block, at: math.Vec3, normal: math.Vec3, glass: bool, random: std.Random) f32 {
    var sum: f32 = 0;
    for (0..paths) |_| {
        var h: Hit = .{ .at = at, .normal = normal };
        var share: f32 = 1;
        for (0..bounces) |_| {
            const d = @import("gitest.zig").cosine(h.normal, random);
            const next = hit(blocks, h.at + h.normal * splat(1e-4), d);
            const inside = h.at[2] > pane_z;
            if (glass and inside != if (next) |n| n.at[2] > pane_z else d[2] > 0) share *= passes(@abs(d[2]));
            h = next orelse {
                sum += share;
                break;
            };
            share *= albedo;
        }
    }
    return sum * std.math.pi / paths;
}

/// Of light at cosine `slant` to `pane`, what passes its four faces, each mirroring some back to the others, and its screen.
fn passes(slant: f32) f32 {
    const f = 0.042 + 0.958 * std.math.pow(f32, 1 - slant, 5);
    return (1 - f) / (1 + 3 * f) * std.math.pow(f32, 1 - pane.screen, 1 / @max(slant, 0.12));
}

fn splat(v: f32) math.Vec3 {
    return @splat(v);
}
