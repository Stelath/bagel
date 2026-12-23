//! What is built on the places or lies beyond their island, as plain meshes made at start-up: the beach's platform in the
//! sea, its tyre tracks, the town and the bridge across the water, and the ridge over the headland's bay. Points are given
//! as in a photo from the place's camera, from its left and top edges, 0 to 1, and stand where a ray through them ends.

const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;

/// A camera at `eye`, as game.zig's stops have it, level with the sea's far edge at `horizon`.
pub const Photo = struct {
    eye: math.Vec3,
    yaw: f32,
    pitch: f32,
    fov: f32,

    const aspect = 1.5;

    fn horizon(p: Photo) f32 {
        return 0.5 + @tan(p.pitch) / (2 * @tan(p.fov / 2));
    }

    /// Metres right of the camera and up from its eye at (x, y) in the photo, a metre ahead of it.
    fn ray(p: Photo, x: f32, y: f32) [2]f32 {
        const t = 2 * @tan(p.fov / 2);
        return .{ (x - 0.5) * t * aspect, (p.horizon() - y) * t };
    }

    fn world(p: Photo, right: f32, up: f32, ahead: f32) math.Vec3 {
        const c = @cos(p.yaw);
        const s = @sin(p.yaw);
        return .{ p.eye[0] + ahead * c - right * s, up, p.eye[2] + ahead * s + right * c };
    }

    /// On the plane `ahead` metres off, in the world.
    fn at(p: Photo, x: f32, y: f32, ahead: f32) math.Vec3 {
        const r = p.ray(x, y);
        return p.world(r[0] * ahead, p.eye[1] + r[1] * ahead, ahead);
    }
};

const Builder = struct {
    a: std.mem.Allocator,
    vertices: std.ArrayList(bagel.Vertex) = .empty,
    indices: std.ArrayList(u32) = .empty,

    fn deinit(b: *Builder) void {
        b.vertices.deinit(b.a);
        b.indices.deinit(b.a);
    }

    /// A flat face, its corners counter-clockwise from outside.
    fn quad(b: *Builder, p: [4]math.Vec3) !void {
        const n = math.normalize(math.cross(p[2] - p[0], p[3] - p[1]));
        const first: u32 = @intCast(b.vertices.items.len);
        for (p) |v| try b.vertices.append(b.a, .{ .position = v, .normal = n });
        for ([_]u32{ 0, 1, 2, 0, 2, 3 }) |i| try b.indices.append(b.a, first + i);
    }

    /// A box of half extents `x`, `y` and `z` about `c`.
    fn block(b: *Builder, c: math.Vec3, x: math.Vec3, y: math.Vec3, z: math.Vec3) !void {
        const axes = [_][3]math.Vec3{ .{ x, y, z }, .{ y, z, x }, .{ z, x, y } };
        for (axes) |f| for ([_]f32{ 1, -1 }) |side| {
            const n = f[0] * splat(side);
            const u = f[1] * splat(side);
            try b.quad(.{ c + n - u - f[2], c + n + u - f[2], c + n + u + f[2], c + n - u + f[2] });
        };
    }

    /// A beam from `from` to `to`, `width` across level with the ground and `depth` the other way.
    fn beam(b: *Builder, from: math.Vec3, to: math.Vec3, width: f32, depth: f32) !void {
        const half = (to - from) * splat(0.5);
        const d = math.normalize(half);
        const side = math.normalize(if (@abs(d[1]) > 0.99) math.Vec3{ 1, 0, 0 } else math.cross(d, .{ 0, 1, 0 }));
        try b.block((from + to) * splat(0.5), half, side * splat(width / 2), math.cross(d, side) * splat(depth / 2));
    }

    /// Adds it to the scene in one colour, linear.
    fn finish(b: *Builder, app: *bagel.App, colour: [3]f32) !void {
        const mesh = try app.addMesh(.{ .vertices = b.vertices.items, .indices = b.indices.items, .color = colour });
        _ = try app.addInstance(mesh, .{ .position = @splat(0), .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
        b.vertices.clearRetainingCapacity();
        b.indices.clearRetainingCapacity();
    }
};

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

/// Linear between the points of `line`, by their first number.
fn along(line: []const [2]f32, x: f32) f32 {
    for (line[0 .. line.len - 1], line[1..]) |a, b| if (x <= b[0]) return a[1] + (b[1] - a[1]) * std.math.clamp((x - a[0]) / (b[0] - a[0]), 0, 1);
    return line[line.len - 1][1];
}

/// Smooth noise of one coordinate, 0 to 1.
fn wobble(x: f32, seed: u32) f32 {
    const f = @floor(x);
    const t = x - f;
    var h: [2]f32 = undefined;
    for (&h, 0..) |*v, i| {
        var k: u32 = @as(u32, @bitCast(@as(i32, @intFromFloat(f)))) +% @as(u32, @intCast(i));
        k = (k ^ seed *% 0x9E3779B1) *% 0x85EBCA6B;
        k ^= k >> 13;
        k *%= 0xC2B2AE35;
        v.* = @as(f32, @floatFromInt((k ^ k >> 16) & 0xffff)) / 65535;
    }
    return h[0] + (h[1] - h[0]) * t * t * (3 - 2 * t);
}

fn rough(x: f32, seed: u32) f32 {
    return (wobble(x, seed) + 0.5 * wobble(x * 2.1, seed + 1) + 0.25 * wobble(x * 4.3, seed + 2)) / 1.75;
}

pub fn build(app: *bagel.App, world: *const bagel.World, beach: Photo, headland: Photo) !void {
    var b: Builder = .{ .a = app.allocator };
    defer b.deinit();
    try platform(app, &b, beach);
    try tracks(app, &b, world, beach);
    try town(app, &b, beach);
    try bridge(app, &b, beach);
    try ridge(app, &b, headland);
}

/// Four thick legs in two pairs, braced crosswise, under a cap of heavy beams that the posts' ends stand over.
fn platform(app: *bagel.App, b: *Builder, p: Photo) !void {
    const right = -43.5;
    const ahead = 180;
    const posts = [_]struct { x: f32, lean: f32, top: f32 }{ .{ .x = -2.0, .lean = 0.28, .top = 5.45 }, .{ .x = -0.42, .lean = 0.02, .top = 5.3 }, .{ .x = 0.38, .lean = 0.14, .top = 5.45 }, .{ .x = 1.92, .lean = -0.06, .top = 5.35 } };
    const at = struct {
        fn at(q: Photo, x: f32, y: f32, z: f32) math.Vec3 {
            // Square to the eye, but for a little that shows the far legs beside the near ones.
            return q.world(right + x - z * 0.17, y, ahead + z + x * 0.17);
        }
    }.at;
    var standing: [2 * posts.len + 1]bagel.Post = undefined;
    for ([_]f32{ -0.8, 0.8 }, 0..) |z, row| {
        for (posts, standing[row * posts.len ..][0..posts.len]) |post, *s| {
            const foot = at(p, post.x, -5, z);
            const top = at(p, post.x + post.lean, post.top - 0.12 * z, z);
            try b.beam(foot, top, 0.36, 0.36);
            // As it leans where the water is, half way up.
            s.* = .{ .at = .{ (foot[0] + top[0]) / 2, (foot[2] + top[2]) / 2 }, .radius = 0.2 };
        }
        const face = z * 1.32;
        for ([_][2]f32{ .{ 4.55, 0.3 }, .{ 4.1, 0.26 } }) |c| try b.beam(at(p, -2.35, c[0], face), at(p, 2.3, c[0] + 0.03, face), 0.12, c[1]);
        for ([_][4]f32{ .{ -1.85, 1.35, -0.1, 4.0 }, .{ -1.8, 3.7, -0.4, 1.2 }, .{ 0.4, 3.9, 1.9, 1.3 }, .{ 0.45, 1.6, 1.85, 4.0 } }) |c| try b.beam(at(p, c[0], c[1], face), at(p, c[2], c[3], face), 0.1, 0.28);
    }
    for (posts) |post| try b.beam(at(p, post.x + post.lean * 0.7, 4.35, -1.25), at(p, post.x + post.lean * 0.7, 4.35, 1.25), 0.3, 0.3);
    // A broken pile between them, and the ladder's rail.
    try b.beam(at(p, 0.05, -5, 0.2), at(p, 0.05, 2.25, 0.2), 0.42, 0.42);
    const pile = at(p, 0.05, 0, 0.2);
    standing[2 * posts.len] = .{ .at = .{ pile[0], pile[2] }, .radius = 0.23 };
    try app.setPosts(&standing);
    try b.beam(at(p, 2.35, 2.3, -0.6), at(p, 2.35, 5.1, -0.6), 0.05, 0.05);
    try b.finish(app, .{ 0.030, 0.022, 0.016 });
}

/// The ruts of two cars, each the two edges of a tyre, pale with the dry sand it turned over.
fn tracks(app: *bagel.App, b: *Builder, world: *const bagel.World, p: Photo) !void {
    const lines = [_][]const [2]f32{
        &.{ .{ 0.440, 0.900 }, .{ 0.477, 0.864 }, .{ 0.561, 0.809 }, .{ 0.627, 0.770 }, .{ 0.687, 0.735 }, .{ 0.748, 0.697 }, .{ 0.790, 0.668 }, .{ 0.802, 0.652 } },
        &.{ .{ 0.462, 0.910 }, .{ 0.512, 0.866 }, .{ 0.582, 0.819 }, .{ 0.650, 0.777 }, .{ 0.708, 0.741 }, .{ 0.768, 0.703 }, .{ 0.806, 0.674 }, .{ 0.814, 0.655 } },
        &.{ .{ 0.690, 0.606 }, .{ 0.734, 0.619 }, .{ 0.804, 0.641 }, .{ 0.883, 0.669 }, .{ 1.0, 0.704 }, .{ 1.12, 0.735 } },
        &.{ .{ 0.700, 0.605 }, .{ 0.767, 0.621 }, .{ 0.860, 0.651 }, .{ 1.0, 0.686 }, .{ 1.12, 0.712 } },
    };
    var random_: std.Random.DefaultPrng = .init(7);
    const random = random_.random();
    for (lines) |line| {
        var way: [8]math.Vec3 = undefined;
        for (way[0..line.len], line) |*w, q| w.* = onGround(world, p, q[0], q[1]) orelse return error.TrackOffTheGround;
        for (0..line.len - 1) |i| {
            const c = [4]math.Vec3{ way[i -| 1], way[i], way[i + 1], way[@min(i + 2, line.len - 1)] };
            const steps: usize = @intFromFloat(math.length(c[2] - c[1]) / 0.035);
            for (0..steps) |k| {
                const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
                const at = spline(c, t);
                const d = math.normalize((spline(c, t + 0.01) - at) * math.Vec3{ 1, 0, 1 });
                const side: math.Vec3 = .{ -d[2], 0, d[0] };
                // Wider far off, or it would be too thin to see.
                const size = std.math.clamp(math.length(at - p.eye) / 8, 1, 3);
                // Further off the ground is drawn from fewer of its heights, and would cover them.
                const lift = 0.002 + 0.0007 * math.length(at - p.eye);
                for ([_]f32{ -1, 1 }, 0..) |hand, edge| {
                    // Worn away here and there.
                    const kept = wobble(@as(f32, @floatFromInt(k)) * 0.09, @intCast(2 * i + edge + 40));
                    if (random.float(f32) > (0.5 + 1.6 * kept) * @min(1, 0.1 + 0.6 * (@as(f32, @floatFromInt(i)) + t))) continue;
                    const wide = side * splat(size * (0.002 + 0.008 * kept + 0.003 * random.float(f32)));
                    const half = d * splat(0.02);
                    const middle = at + side * splat(hand * 0.065 + 0.006 * random.float(f32));
                    var flat = [4]math.Vec3{ middle - wide - half, middle + wide - half, middle + wide + half, middle - wide + half };
                    for (&flat) |*q| q[1] = world.ground.triangleHeight(q[0], q[2]) + lift;
                    try b.quad(flat);
                }
            }
        }
    }
    try b.finish(app, .{ 0.285, 0.235, 0.174 });
}

fn spline(c: [4]math.Vec3, t: f32) math.Vec3 {
    const a = splat(2) * c[1];
    const v = c[2] - c[0];
    const e = splat(2) * c[0] - splat(5) * c[1] + splat(4) * c[2] - c[3];
    const f = splat(3) * (c[1] - c[2]) + c[3] - c[0];
    return splat(0.5) * (a + splat(t) * (v + splat(t) * (e + splat(t) * f)));
}

/// Where the ground is first met through (x, y) in the photo.
fn onGround(world: *const bagel.World, p: Photo, x: f32, y: f32) ?math.Vec3 {
    var ahead: f32 = 2;
    while (ahead < 400) : (ahead *= 1.004) {
        const q = p.at(x, y, ahead);
        if (world.ground.triangleHeight(q[0], q[2]) >= q[1]) return q;
    }
    return null;
}

/// A long low shore under trees, with a few blocks, spires and masts.
fn town(app: *bagel.App, b: *Builder, p: Photo) !void {
    const far = 5200;
    // The trees' tops along the photo; a hair of them every few pixels.
    const trees = [_][2]f32{ .{ -0.5, 0.5675 }, .{ 0.0, 0.5655 }, .{ 0.02, 0.5625 }, .{ 0.045, 0.5655 }, .{ 0.13, 0.5668 }, .{ 0.30, 0.5670 }, .{ 0.385, 0.5672 }, .{ 0.46, 0.5660 }, .{ 0.50, 0.5650 }, .{ 0.62, 0.5645 }, .{ 0.68, 0.5655 }, .{ 0.75, 0.5665 }, .{ 1.5, 0.5680 } };
    const step = 0.0011;
    var x: f32 = -0.5;
    while (x < 1.5) : (x += step) {
        const crowns = [2]f32{ 0.0030 * rough(x * 260, 3) + 0.0012 * rough(x * 60, 5), 0.0030 * rough((x + step) * 260, 3) + 0.0012 * rough((x + step) * 60, 5) };
        // Leaning back, for light from above.
        const top = [2]math.Vec3{ p.at(x, along(&trees, x) - crowns[0] + 0.002, far + 60), p.at(x + step, along(&trees, x + step) - crowns[1] + 0.002, far + 60) };
        var foot = [2]math.Vec3{ p.at(x, 0.58, far), p.at(x + step, 0.58, far) };
        for (&foot) |*f| f[1] = -1;
        try b.quad(.{ foot[0], foot[1], top[1], top[0] });
    }
    try b.finish(app, .{ 0.045, 0.050, 0.030 });
    // From and to, top; the spires and masts are the narrow ones.
    const blocks = [_][3]f32{
        .{ 0.0955, 0.1052, 0.5585 }, .{ 0.0975, 0.1010, 0.5572 }, .{ 0.1215, 0.1310, 0.5632 }, .{ 0.1470, 0.1555, 0.5632 }, .{ 0.1555, 0.1620, 0.5645 },
        .{ 0.2432, 0.2540, 0.5568 }, .{ 0.2445, 0.2470, 0.5560 }, .{ 0.2700, 0.2755, 0.5650 }, .{ 0.3515, 0.3650, 0.5630 }, .{ 0.3540, 0.3625, 0.5612 },
        .{ 0.3850, 0.4095, 0.5660 }, .{ 0.4505, 0.4570, 0.5640 }, .{ 0.4525, 0.4550, 0.5615 }, .{ 0.6320, 0.6480, 0.5630 }, .{ 0.6480, 0.6600, 0.5655 },
        .{ 0.1137, 0.1146, 0.5570 }, .{ 0.1139, 0.1144, 0.5530 }, .{ 0.1420, 0.1428, 0.5590 }, .{ 0.1422, 0.1426, 0.5565 }, .{ 0.2213, 0.2217, 0.5550 },
        .{ 0.2383, 0.2387, 0.5570 }, .{ 0.4536, 0.4540, 0.5575 }, .{ 0.3440, 0.3443, 0.5600 }, .{ 0.4850, 0.4853, 0.5570 }, .{ 0.4310, 0.4313, 0.5600 },
    };
    for (blocks) |k| {
        const a = p.at(k[0], k[2], far + 90);
        const c = p.at(k[1], k[2], far + 90);
        const middle = (a + c) * splat(0.5);
        const wide = (c - a) * splat(0.5);
        const deep = math.normalize(math.cross(wide, .{ 0, 1, 0 })) * splat(@min(20, math.length(wide)));
        try b.block(.{ middle[0], middle[1] / 2, middle[2] }, wide, .{ 0, middle[1] / 2, 0 }, deep);
    }
    try b.finish(app, .{ 0.24, 0.21, 0.18 });
}

/// Two diamond pylons with fans of cables over a long, gently arched deck on piers.
fn bridge(app: *bagel.App, b: *Builder, p: Photo) !void {
    const far = 5600;
    const pylons = [_]struct { x: f32, top: f32 }{ .{ .x = 0.5552, .top = 0.5302 }, .{ .x = 0.6032, .top = 0.5282 } };
    const deck = [_][2]f32{ .{ 0.470, 0.5676 }, .{ 0.500, 0.5650 }, .{ 0.530, 0.5622 }, .{ 0.555, 0.5602 }, .{ 0.579, 0.5592 }, .{ 0.603, 0.5600 }, .{ 0.630, 0.5620 }, .{ 0.660, 0.5650 }, .{ 0.700, 0.5676 } };
    const thick = 0.0011 * 2 * far * @tan(p.fov / 2);
    var x: f32 = deck[0][0];
    while (x < 0.699) : (x += 0.004) {
        const a = p.at(x, along(&deck, x), far);
        const c = p.at(x + 0.004, along(&deck, x + 0.004), far);
        try b.beam(a, c, 24, thick);
    }
    // Piers, but for the main span.
    x = 0.482;
    while (x < 0.695) : (x += 0.0085) if (x < 0.533 or x > 0.624) {
        const a = p.at(x, along(&deck, x), far);
        try b.beam(.{ a[0], -1, a[2] }, a, 5, 9);
    };
    const across = math.normalize(p.at(1, 0.5, far) - p.at(0, 0.5, far));
    for (pylons) |y| {
        const top = p.at(y.x, y.top, far);
        const road = p.at(y.x, along(&deck, y.x), far);
        for ([_]f32{ -1, 1 }) |side| {
            const waist = road + across * splat(side * 13.5);
            const foot: math.Vec3 = .{ road[0] + across[0] * side * 6.5, -1, road[2] + across[2] * side * 6.5 };
            try b.beam(waist, top + across * splat(side * 2.6), 5.0, 5.0);
            try b.beam(foot, waist, 5.6, 5.6);
        }
        try b.beam(road - across * splat(13), road + across * splat(13), 5, 4);
        try b.beam(top - across * splat(3), top + across * splat(3), 5, 7);
    }
    try b.finish(app, .{ 0.17, 0.16, 0.15 });
    // The cables, wider than they would be, as thinner ones flicker, and paler to make up for it.
    for (pylons) |y| for (1..9) |k| for ([_]f32{ -1, 1 }) |side| {
        const t = @as(f32, @floatFromInt(k)) / 8;
        const end = y.x + side * t * (if ((side > 0) == (y.x < 0.58)) @as(f32, 0.0235) else 0.0265);
        try b.beam(p.at(y.x, y.top + 0.001 + 0.007 * (1 - t), far), p.at(end, along(&deck, end), far), 2, 2);
    };
    try b.finish(app, .{ 0.85, 0.80, 0.72 });
}

/// The wooded ridge across the bay: a long shoulder, then a flat summit with a steep side, falling away to the right.
fn ridge(app: *bagel.App, b: *Builder, p: Photo) !void {
    const shore = 4000;
    const crest = [_][2]f32{
        .{ -0.80, 0.478 },  .{ -0.45, 0.440 },  .{ -0.20, 0.4150 }, .{ 0.000, 0.4096 }, .{ 0.042, 0.4137 }, .{ 0.061, 0.4108 }, .{ 0.080, 0.4129 }, .{ 0.111, 0.4083 }, .{ 0.144, 0.4096 },
        .{ 0.189, 0.4158 }, .{ 0.222, 0.4242 }, .{ 0.233, 0.4190 }, .{ 0.241, 0.4067 }, .{ 0.250, 0.3945 }, .{ 0.264, 0.3950 }, .{ 0.300, 0.4025 }, .{ 0.333, 0.4075 }, .{ 0.369, 0.4200 },
        .{ 0.416, 0.4325 }, .{ 0.446, 0.4430 }, .{ 0.449, 0.4480 }, .{ 0.466, 0.4550 }, .{ 0.520, 0.4720 }, .{ 0.600, 0.4870 }, .{ 0.700, 0.4890 },
    };
    const columns = 520;
    const rows = 30;
    const grid = try app.allocator.alloc([rows + 1]math.Vec3, columns + 1);
    defer app.allocator.free(grid);
    for (grid, 0..) |*column, i| {
        const x = -0.8 + 1.5 * @as(f32, @floatFromInt(i)) / columns;
        for (column, 0..) |*v, j| {
            const t = @as(f32, @floatFromInt(j)) / rows;
            const ahead = shore + 1500 * t + 220 * (rough(x * 14, 31) - 0.5);
            // Its height at the crest is the photo's; below it a slope that steepens, cut by gullies.
            const top = @max(p.at(x, along(&crest, x) - 0.0012 * rough(x * 420, 21), ahead)[1], 1);
            const gully = 0.16 * (rough(x * 30 + 2 * rough(t * 3, 24), 22) - 0.5) + 0.08 * (rough(x * 110 + 3 * t, 23) - 0.5);
            const rise = std.math.pow(f32, t, 1.25) * (1 - 0.35 * t * (1 - t)) + gully * 4 * t * (1 - t);
            v.* = p.at(x, 0.5, ahead);
            v[1] = if (j == 0) -2 else top * std.math.clamp(rise, 0, 1) + 7 * rough(x * 900 + 77 * t, 25) * (1 - t);
        }
    }
    // Woods in three greens, clearings near the shore, and bare rock under the summit.
    const colours = [_][3]f32{ .{ 0.058, 0.066, 0.018 }, .{ 0.070, 0.078, 0.021 }, .{ 0.086, 0.092, 0.026 }, .{ 0.115, 0.120, 0.040 }, .{ 0.100, 0.096, 0.040 } };
    for (colours, 0..) |colour, kind| {
        for (0..columns) |i| for (0..rows) |j| {
            const x = -0.8 + 1.5 * @as(f32, @floatFromInt(i)) / columns;
            const t = @as(f32, @floatFromInt(j)) / rows;
            const field = rough(x * 38, 41) + 0.35 * rough(x * 150 + 9 * t, 42) > 0.82 and t > 0.05 and t < 0.24 and x > -0.05;
            const bare = x > 0.236 and x < 0.33 and t > 0.80 and t < 0.94 and rough(x * 160 + 11 * t, 43) > 0.42;
            const wood: usize = @min(2, @as(usize, @intFromFloat(3 * rough(x * 210 + 31 * t, 44))));
            if ((if (field) 3 else if (bare) 4 else wood) != kind) continue;
            try b.quad(.{ grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1] });
        };
        try b.finish(app, colour);
    }
    // Houses along its foot, thickest below the summit's long slope.
    var random_: std.Random.DefaultPrng = .init(5);
    const random = random_.random();
    for (0..90) |_| {
        const spread = random.float(f32);
        const x = if (spread < 0.75) 0.27 + 0.16 * random.float(f32) else 0.03 + 0.24 * random.float(f32);
        const i: usize = @intFromFloat((x + 0.8) / 1.5 * columns);
        const up = random.float(f32);
        const j: usize = 1 + @as(usize, @intFromFloat(3 * up * up));
        const at = grid[i][j];
        const s = 3 + 4 * random.float(f32);
        const turn = math.normalize(math.Vec3{ random.float(f32) - 0.5, 0, 0.6 });
        try b.block(at + math.Vec3{ 0, 3, 0 }, turn * splat(s), .{ 0, 3, 0 }, math.cross(turn, .{ 0, 1, 0 }) * splat(s * 0.7));
    }
    try b.finish(app, .{ 0.32, 0.31, 0.28 });
}
