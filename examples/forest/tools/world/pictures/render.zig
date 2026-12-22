//! A software view of the world for the trial: the height field ray marched per pixel, then every
//! instance splatted as a lit ellipsoid or cone against the depth of the terrain.

const std = @import("std");
const image = @import("image.zig");
const Image = image.Image;
const Ground = @import("../ground.zig").Ground;
const stream = @import("../stream.zig");
const placement = @import("../placement.zig");
const pool = @import("../pool.zig");
const noise = @import("../noise.zig");

pub const Input = struct {
    ground: Ground,
    density: placement.Maps,
    placed: placement.Placed,
    stream: stream.Stream,
    water: stream.Index,
};

const W: usize = 1600;
const H: usize = 900;
const tan_half: f32 = 0.42; // vertical, about 46 degrees
const aspect: f32 = @as(f32, W) / H;
const sun = norm(.{ -0.55, 0.6, -0.58 });
const haze = [3]f32{ 0.68, 0.76, 0.86 };

const V = [3]f32;
fn add(a: V, b: V) V {
    return .{ a[0] + b[0], a[1] + b[1], a[2] + b[2] };
}
fn sub(a: V, b: V) V {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}
fn mul(a: V, s: f32) V {
    return .{ a[0] * s, a[1] * s, a[2] * s };
}
fn dot(a: V, b: V) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}
fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
fn norm(a: V) V {
    return mul(a, 1 / @sqrt(dot(a, a)));
}

const Camera = struct {
    eye: V,
    fwd: V,
    right: V,
    up: V,

    fn look(eye: V, target: V) Camera {
        const f = norm(sub(target, eye));
        const r = norm(cross(f, .{ 0, 1, 0 }));
        return .{ .eye = eye, .fwd = f, .right = r, .up = cross(r, f) };
    }
};

const Frame = struct {
    img: Image,
    depth: []f32,
};

pub fn views(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, in: Input) !void {
    const g = in.ground;
    const half = -g.origin;
    const main = in.stream.lines[0];
    // Ground level: in the meadow beside the stream, looking across the valley.
    const p = main[main.len * 2 / 5];
    const q = main[main.len * 2 / 5 + 40];
    const along = norm(.{ q.x - p.x, 0, q.z - p.z });
    const side: V = .{ -along[2], 0, along[0] };
    var best_side: f32 = 1;
    if (in.density.at(.broadleaf, p.x - half + side[0] * 25, p.z - half + side[2] * 25) > in.density.at(.broadleaf, p.x - half - side[0] * 25, p.z - half - side[2] * 25)) best_side = -1;
    const ex = p.x - half + side[0] * 25 * best_side;
    const ez = p.z - half + side[2] * 25 * best_side;
    const eye: V = .{ ex, g.height(ex, ez) + 1.7, ez };
    const tx = ex - side[0] * 700 * best_side + along[0] * 300;
    const tz = ez - side[2] * 700 * best_side + along[2] * 300;
    try one(gpa, io, dir, in, Camera.look(eye, .{ tx, g.height(tx, tz) + 40, tz }), "view_ground.ppm");

    // Hilltop: the highest ground within 1.5 km of the stream's middle, from just above the canopy.
    const mid = main[main.len / 2];
    var top: V = .{ 0, -1, 0 };
    var z: f32 = mid.z - 1500;
    while (z < mid.z + 1500) : (z += 8) {
        var x: f32 = mid.x - 1500;
        while (x < mid.x + 1500) : (x += 8) {
            const hh = g.height(x - half, z - half);
            if (hh > top[1]) top = .{ x - half, hh, z - half };
        }
    }
    const look_at: V = .{ mid.x - half, g.height(mid.x - half, mid.z - half), mid.z - half };
    try one(gpa, io, dir, in, Camera.look(add(top, .{ 0, 28, 0 }), look_at), "view_hilltop.ppm");

    // From the air, high above the hilltop, kept inside the world.
    const edge = half - 10;
    const air: V = .{ std.math.clamp(top[0] - 400, -edge, edge), top[1] + 600, std.math.clamp(top[2] - 400, -edge, edge) };
    try one(gpa, io, dir, in, Camera.look(air, look_at), "view_air.ppm");
}

fn one(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, in: Input, cam: Camera, name: []const u8) !void {
    const frame: Frame = .{ .img = try Image.init(gpa, W, H), .depth = try gpa.alloc(f32, W * H) };
    defer frame.img.deinit(gpa);
    defer gpa.free(frame.depth);
    const Ctx = struct { in: Input, cam: Camera, frame: Frame };
    pool.forRows(H, Ctx{ .in = in, .cam = cam, .frame = frame }, struct {
        fn row(c: Ctx, y: usize) void {
            for (0..W) |x| terrainPixel(c.in, c.cam, c.frame, x, y);
        }
    }.row);
    for (in.placed.instances, in.placed.kinds, 0..) |inst, k, i| splat(in, cam, frame, inst, k, i);
    try frame.img.write(io, dir, name);
}

fn hazed(c: V, depth: f32) V {
    const t = 1 - @exp(-depth / 2800);
    return image.mixColour(c, haze, t);
}

fn terrainPixel(in: Input, cam: Camera, f: Frame, x: usize, y: usize) void {
    const g = in.ground;
    const u = ((@as(f32, @floatFromInt(x)) + 0.5) / W * 2 - 1) * tan_half * aspect;
    const v = (1 - (@as(f32, @floatFromInt(y)) + 0.5) / H * 2) * tan_half;
    const dir = norm(add(cam.fwd, add(mul(cam.right, u), mul(cam.up, v))));
    const limit = -g.origin;
    var t: f32 = 0.3;
    var prev: f32 = 0;
    var hit = false;
    while (t < 14000) {
        const p = add(cam.eye, mul(dir, t));
        if (@abs(p[0]) > limit or @abs(p[2]) > limit or (dir[1] > 0 and p[1] > 700)) break;
        if (p[1] < g.height(p[0], p[2])) {
            hit = true;
            break;
        }
        prev = t;
        t += @max(0.2, t * 0.004);
    }
    const sky = image.mixColour(haze, .{ 0.35, 0.55, 0.85 }, std.math.clamp(dir[1] * 3, 0, 1));
    if (!hit) {
        f.img.set(x, y, sky);
        f.depth[y * W + x] = std.math.inf(f32);
        return;
    }
    var lo = prev;
    var hi = t;
    for (0..8) |_| {
        const mid = (lo + hi) / 2;
        const p = add(cam.eye, mul(dir, mid));
        if (p[1] < g.height(p[0], p[2])) hi = mid else lo = mid;
    }
    const p = add(cam.eye, mul(dir, hi));
    const e: f32 = @max(1, hi * 0.002);
    const nx = g.height(p[0] - e, p[2]) - g.height(p[0] + e, p[2]);
    const nz = g.height(p[0], p[2] - e) - g.height(p[0], p[2] + e);
    const n = norm(.{ nx, 2 * e, nz });
    const d = in.density;
    const grass = d.at(.grass, p[0], p[2]);
    const flowers = d.at(.flowers, p[0], p[2]);
    const forest = @min(1, d.at(.broadleaf, p[0], p[2]) + d.at(.conifer, p[0], p[2]));
    const speckle = noise.fbm(p[0] * 0.5, p[2] * 0.5, 9, 3, 0.5) * 0.08;
    var c: V = .{ 0.42, 0.36, 0.27 };
    c = image.mixColour(c, .{ 0.36 + speckle, 0.52 + speckle, 0.2 }, grass);
    c = image.mixColour(c, .{ 0.85, 0.75, 0.15 }, @min(1, flowers * 0.7));
    c = image.mixColour(c, .{ 0.2, 0.22, 0.13 }, forest);
    const steep = noise.smoothstep(0.75, 0.6, n[1]);
    c = image.mixColour(c, .{ 0.45, 0.44, 0.42 }, steep);
    if (in.water.edge(p[0], p[2]) < 0) c = .{ 0.25, 0.35, 0.42 };
    const lit = 0.3 + 0.8 * @max(0, dot(n, sun));
    const depth = hi * dot(dir, cam.fwd);
    f.img.set(x, y, hazed(image.scale(c, lit), depth));
    f.depth[y * W + x] = depth;
}

const Shape = struct { centre: f32, rx: f32, ry: f32, cone: bool, colour: V };

fn splat(in: Input, cam: Camera, f: Frame, inst: placement.Instance, kind: placement.Kind, index: usize) void {
    _ = in;
    const s = inst.scale;
    const shape: Shape = switch (kind) {
        .broadleaf => .{ .centre = 9 * s, .rx = 3.8 * s, .ry = 4.8 * s, .cone = false, .colour = .{ 0.2, 0.36, 0.1 } },
        .conifer => .{ .centre = 9.5 * s, .rx = 2.8 * s, .ry = 7.5 * s, .cone = true, .colour = .{ 0.09, 0.22, 0.12 } },
        .shrub => .{ .centre = 0.6 * s, .rx = 1.1 * s, .ry = 0.8 * s, .cone = false, .colour = .{ 0.3, 0.38, 0.14 } },
        .rock => .{ .centre = 0, .rx = 0.7 * s, .ry = 0.55 * s, .cone = false, .colour = .{ 0.5, 0.49, 0.46 } },
    };
    const centre = add(inst.position, .{ 0, shape.centre, 0 });
    const d = sub(centre, cam.eye);
    const zc = dot(d, cam.fwd);
    if (zc < 2 or zc > 9000) return;
    const sx = (dot(d, cam.right) / (zc * tan_half * aspect) * 0.5 + 0.5) * W;
    const sy = (0.5 - dot(d, cam.up) / (zc * tan_half) * 0.5) * H;
    const px_per_m = H / (2 * zc * tan_half);
    const rx = @max(0.5, shape.rx * px_per_m);
    const ry = @max(0.5, shape.ry * px_per_m);
    if (sx + rx < 0 or sx - rx >= W or sy + ry < 0 or sy - ry >= H) return;
    const vary = (noise.unit(noise.mix(@intCast(index))) - 0.5) * 0.12;
    const colour = add(shape.colour, .{ vary, vary * 1.3, vary * 0.4 });
    // The sun in view space, z towards the camera.
    const l: V = .{ dot(sun, cam.right), dot(sun, cam.up), -dot(sun, cam.fwd) };

    // Trunk below the crown.
    if (kind == .broadleaf or kind == .conifer) {
        const base_y = sy + shape.centre * px_per_m;
        const top_y = sy + (if (kind == .conifer) shape.ry * 0.85 else shape.ry * 0.5) * px_per_m;
        const tw = @max(0.5, 0.25 * s * px_per_m);
        var y = @max(0, @floor(top_y));
        while (y < @min(H, base_y)) : (y += 1) {
            var x = @max(0, @floor(sx - tw));
            while (x <= @min(W - 1, sx + tw)) : (x += 1) put(f, x, y, zc, hazed(.{ 0.25, 0.2, 0.15 }, zc));
        }
    }
    var y = @max(0, @floor(sy - ry));
    while (y <= @min(H - 1, sy + ry)) : (y += 1) {
        const ey = (y + 0.5 - sy) / ry;
        var x = @max(0, @floor(sx - rx));
        while (x <= @min(W - 1, sx + rx)) : (x += 1) {
            const ex = (x + 0.5 - sx) / rx;
            var n: V = undefined;
            if (shape.cone) {
                // Width grows linearly from the tip at ey = -1 to the base at ey = 1.
                const w = (ey + 1) / 2;
                if (@abs(ex) > w or ey > 1) continue;
                const a = ex / @max(w, 0.01);
                n = norm(.{ a, 0.45, @sqrt(@max(0, 1 - a * a)) });
            } else {
                const r2 = ex * ex + ey * ey;
                if (r2 > 1) continue;
                n = .{ ex, -ey, @sqrt(1 - r2) };
            }
            // Leaf clumps: a little noise on the normal's light.
            const clump = if (kind == .broadleaf or kind == .conifer) (noise.unit(noise.hash3(@intFromFloat(x), @intFromFloat(y), @intCast(index))) - 0.5) * 0.25 else 0;
            const lit = 0.35 + 0.75 * @max(0, dot(n, l)) + clump;
            put(f, x, y, zc - n[2] * shape.rx, hazed(image.scale(colour, lit), zc));
        }
    }
}

fn put(f: Frame, x: f32, y: f32, depth: f32, c: V) void {
    const i = @as(usize, @intFromFloat(y)) * W + @as(usize, @intFromFloat(x));
    if (depth >= f.depth[i]) return;
    f.depth[i] = depth;
    f.img.set(@intFromFloat(x), @intFromFloat(y), c);
}
