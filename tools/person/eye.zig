//! An eyeball and its iris. The cornea bends light so that the iris seems to lie flat at the cornea's foot, wherever one
//! looks from. So it lies there, and its normals are the cornea's: the clear coat over it shines where a wet eye does.
//! shortcut: from the side the cornea does not stand out, until it is a glass of its own.

const std = @import("std");
const vec = @import("material").space;
const model = @import("model.zig");
const surface = @import("surface.zig");
const Look = @import("person.zig").Look;
const V = vec.V;
const smooth = vec.smooth;
const splat = vec.splat;

const deg = std.math.rad_per_deg;

/// How far the outside is from the middle at `angle` from the way the eye looks, degrees.
fn reach(e: model.Eye, angle: f32) f32 {
    const a = std.math.clamp(angle, 0, 89.99);
    const i: usize = @intFromFloat(a);
    return std.math.lerp(e.outside[i], e.outside[i + 1], a - @floor(a));
}

/// The outside's normal there, as its share away from the axis and along it.
fn normal(e: model.Eye, angle: f32) [2]f32 {
    const h = 1.5;
    const lo = @max(angle - h, 0);
    const a = [2]f32{ @sin(lo * deg) * reach(e, lo), @cos(lo * deg) * reach(e, lo) };
    const b = [2]f32{ @sin((angle + h) * deg) * reach(e, angle + h), @cos((angle + h) * deg) * reach(e, angle + h) };
    const l = std.math.hypot(b[0] - a[0], b[1] - a[1]);
    return .{ if (angle < h) (a[1] - b[1]) / l * angle / h else (a[1] - b[1]) / l, (b[0] - a[0]) / l };
}

/// The angle at which the iris ends.
fn rim(e: model.Eye) f32 {
    return std.math.asin(@min(e.iris * 1.03 / e.outside[40], 1)) / deg;
}

/// Adds one to `m`, turned by `turn` radians to its left; `side` is 1 for the left eye, whose image it is, -1 for the other.
pub fn build(m: anytype, material: []const u8, e: model.Eye, turn: f32, side: f32) !void {
    const sides = 64;
    const rings = 48;
    const edge = rim(e);
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rings + 1) |r| {
        // Half the rings on the iris and its rim, the rest behind.
        const share = @as(f32, @floatFromInt(r)) / rings;
        const angle = if (r <= rings / 2) share * 2 * edge * 1.15 else std.math.lerp(edge * 1.15, 120, (share - 0.5) * 2);
        const n = normal(e, @min(angle, 88));
        const far = reach(e, angle);
        const out = far * @sin(angle * deg);
        // Slightly hollow, down to the pupil; it meets the white at the rim.
        const flat = far * @cos(edge * deg) * reach(e, edge) / far - 0.0004 * (1 - out / (reach(e, edge) * @sin(edge * deg)));
        const along = if (angle < edge) flat else far * @cos(angle * deg);
        for (0..sides + 1) |k| {
            const a = @as(f32, @floatFromInt(k % sides)) / sides * std.math.tau;
            const p = V{ out * @cos(a), out * @sin(a), along };
            const way = if (angle > 88) vec.unit(p) else V{ n[0] * @cos(a), n[0] * @sin(a), n[1] };
            const w = @min(angle, 90) * deg;
            _ = try m.vertex(e.middle + turned(p, turn), turned(way, turn), .{ 0.5 + side * 0.49 * @sin(w) * @cos(a), 0.5 - 0.49 * @sin(w) * @sin(a) });
        }
    }
    for (0..rings) |y| for (0..sides) |x| {
        const a = first + @as(u32, @intCast(y * (sides + 1) + x));
        try m.triangle(material, .{ a, a + sides + 1, a + sides + 2 });
        try m.triangle(material, .{ a, a + sides + 2, a + 1 });
    };
}

/// The small lump of flesh in the pocket between an eye and the corner by the nose, about `at`, coloured as the image is at `uv`.
pub fn corner(m: anytype, material: []const u8, at: V, uv: [2]f32) !void {
    const sides = 16;
    const rings = 10;
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rings + 1) |r| for (0..sides + 1) |k| {
        const down = @as(f32, @floatFromInt(r)) / rings * std.math.pi;
        const a = @as(f32, @floatFromInt(k % sides)) / sides * std.math.tau;
        const way = V{ @sin(down) * @cos(a), @cos(down), @sin(down) * @sin(a) };
        const size = V{ 0.0010, 0.0008, 0.0007 };
        _ = try m.vertex(at + way * size, vec.unit(way / size), .{ uv[0] + 0.004 * way[0], uv[1] - 0.002 * way[1] });
    };
    for (0..rings) |y| for (0..sides) |x| {
        const a = first + @as(u32, @intCast(y * (sides + 1) + x));
        try m.triangle(material, .{ a, a + 1, a + sides + 2 });
        try m.triangle(material, .{ a, a + sides + 2, a + sides + 1 });
    };
}

/// The tears that stand along the lower lid, where it meets the eye: a wet thread, which mirrors the sky from wherever one looks.
/// `rim` is the lids' in order round the eye.
pub fn tears(gpa: std.mem.Allocator, m: anytype, material: []const u8, rim_of_lids: []const V, side: f32) !void {
    const sides = 8;
    const n = rim_of_lids.len;
    var left = rim_of_lids[0];
    var right = left;
    for (rim_of_lids) |p| {
        if (p[0] < left[0]) left = p;
        if (p[0] > right[0]) right = p;
    }
    const at = try gpa.alloc(V, n);
    for (at, 0..) |*p, i| {
        p.* = V{ 0, 0, 0.0002 };
        for (0..5) |k| p.* += rim_of_lids[(i + n + k - 2) % n] * splat(0.2);
    }
    var before: ?u32 = null;
    for (0..n + 1) |i| {
        const p = at[i % n];
        const along = (p[0] - left[0]) / (right[0] - left[0]);
        const below = std.math.lerp(left[1], right[1], along) - p[1];
        if (below < 0.0006) {
            before = null;
            continue;
        }
        const way = vec.unit(at[(i + 1) % n] - at[(i + n - 1) % n]);
        const out = vec.unit(vec.cross(way, V{ 0, 1, 0 }));
        const up = vec.cross(out, way);
        const thick = 0.00030 * smooth(0.0006, 0.0018, below);
        const first: u32 = @intCast(m.positions.items.len);
        for (0..sides + 1) |k| {
            const a = @as(f32, @floatFromInt(k % sides)) / sides * std.math.tau;
            const n_out = out * splat(@cos(a)) + up * splat(@sin(a));
            _ = try m.vertex(p + n_out * splat(thick), n_out, .{ 0.5 + side * 0.44, 0.5 });
        }
        if (before) |b| for (0..sides) |k| {
            const x = b + @as(u32, @intCast(k));
            const y = first + @as(u32, @intCast(k));
            // Whichever way round the rim goes, they face out.
            const q = [3]V{ m.positions.items[x], m.positions.items[y], m.positions.items[x + 1] };
            const faces = vec.dot(vec.cross(q[1] - q[0], q[2] - q[0]), q[0] - at[(i + n - 1) % n]) > 0;
            for ([_][3]u32{ .{ x, y, x + 1 }, .{ y, y + 1, x + 1 } }) |t| try m.triangle(material, if (faces) t else .{ t[0], t[2], t[1] });
        };
        before = first;
    }
}

fn turned(p: V, by: f32) V {
    return .{ p[0] * @cos(by) + p[2] * @sin(by), p[1], p[2] * @cos(by) - p[0] * @sin(by) };
}

/// Its images. `rim` is the lids' about it, in whose shade it lies.
/// shortcut: the shade stays where it is painted, so an eye that looks about needs it drawn from the lids instead.
pub fn paint(gpa: std.mem.Allocator, e: model.Eye, rim_of_lids: []const V, look: Look, side: u32) !surface.Images {
    const n = @as(usize, side) * side;
    const out = try surface.blank(gpa, side);
    const seed: u32 = @truncate(look.seed *% 104729 +% 5);
    const heights = try gpa.alloc(f32, n);
    const radius = e.outside[60];
    const edge = reach(e, rim(e)) * @sin(rim(e) * deg);
    const step = 1 / (0.49 * @as(f32, @floatFromInt(side))) * radius;
    for (0..n) |i| {
        const x = (@as(f32, @floatFromInt(i % side)) + 0.5) / @as(f32, @floatFromInt(side)) - 0.5;
        const y = 0.5 - (@as(f32, @floatFromInt(i / side)) + 0.5) / @as(f32, @floatFromInt(side));
        const s = @min(std.math.hypot(x, y) / 0.49, 1);
        const angle = std.math.asin(s) / deg;
        const r = reach(e, angle) * s;
        const a = std.math.atan2(y, x);
        const at = V{ x / 0.49 * radius, y / 0.49 * radius, 0 };
        const t = r / edge;
        const round = V{ @cos(a), @sin(a), 0 };
        // Threads from the pupil out, splitting and wandering, over a ground that shows between them.
        const wander = 0.10 * vec.noise(round * splat(5) + V{ 0, 0, t * 4 }, seed);
        const swirl = V{ @cos(a + wander), @sin(a + wander), 0 };
        const thick = vec.noise(swirl * splat(17) + V{ 0, 0, t * 1.6 }, seed + 1);
        const thin = vec.noise(swirl * splat(48) + V{ 0, 0, t * 3.0 }, seed + 2);
        const threads = 0.55 * thick + 0.55 * (1 - 2 * @abs(thin));
        const pits = smooth(0.35, 0.75, vec.noise(swirl * splat(8) + V{ 0, 0, t * 3.5 }, seed + 3)) * smooth(0.42, 0.55, t) * smooth(0.95, 0.75, t);
        const pupil = look.eyes.pupil / edge * (1 + 0.02 * vec.noise(round * splat(6), seed + 4));
        const collar = pupil + 0.17 + 0.035 * vec.noise(round * splat(7), seed + 5);
        const inner: V = look.eyes.inner;
        const outer: V = look.eyes.outer;
        var iris = vec.mix(inner, outer, smooth(collar - 0.05, collar + 0.13, t + 0.10 * threads));
        iris *= splat(@max(0.68 + 0.62 * threads, 0.12) * (1 - 0.55 * pits));
        // Light comes from above, and the cornea bends it to the iris's far side.
        iris *= splat(1.15 - 0.45 * at[1] / edge);
        // A dark border, out of focus as the clear tissue over it is.
        iris *= splat(1 - 0.72 * smooth(0.80, 0.99, t + 0.03 * thick));
        iris = vec.mix(splat(0.0015), iris, smooth(pupil * 0.96, pupil * 1.06, t));
        // The white is none: yellow, pink to the corners, its veins from there in.
        const away = smooth(1.0, 2.6, t);
        var white = vec.mix(.{ 0.40, 0.37, 0.345 }, .{ 0.34, 0.25, 0.215 }, smooth(0.55, 1.0, @abs(at[0]) / radius) * 0.75 + 0.12 * away);
        // What `corner` and `tears` take their colour from: flesh.
        white = vec.mix(white, .{ 0.42, 0.22, 0.18 }, smooth(0.80, 0.85, @abs(at[0]) / radius));
        white *= splat(1 + 0.05 * vec.layers(at * splat(500), seed + 6, 3));
        const line = V{ at[0] * 260, at[1] * 900, 1 } + splat(1.1) * V{ 0, vec.noise(at * splat(420), seed + 7), 0 };
        const vein = smooth(0.075, 0.0, @abs(vec.noise(line, seed + 8))) * smooth(-0.1, 0.5, vec.noise(at * splat(330), seed + 9));
        const fine = smooth(0.09, 0.0, @abs(vec.noise(line * splat(2.3), seed + 10))) * smooth(0.0, 0.5, vec.noise(at * splat(500), seed + 11));
        white = vec.mix(white, .{ 0.38, 0.09, 0.06 }, @min(1.0 * vein + 0.65 * fine, 1) * smooth(1.1, 1.8, t) * (0.40 + 0.60 * smooth(0.3, 0.8, @abs(at[0]) / radius)));
        var color = vec.mix(iris, white, smooth(0.955, 1.075, t));
        // The upper lid and its lashes shade the most: an eighth of the light is left at its edge, a quarter a millimetre and a half
        // down, all of it at four; what the brow takes the engine finds.
        var shade: f32 = 1;
        for (rim_of_lids) |p| {
            const from = p - e.middle;
            const far = vec.length(V{ at[0] - from[0], at[1] - from[1], 0 });
            shade = @min(shade, std.math.lerp(0.35 + 0.65 * smooth(0, 0.0018, far), 0.12 + 0.88 * smooth(0.0006, 0.0042, far), smooth(-0.003, 0.001, from[1])));
        }
        color *= splat(shade);
        // To its corners the ball turns away under the lids.
        color *= splat(1 - 0.5 * smooth(0.35, 0.85, @abs(at[0]) / radius));
        heights[i] = if (t < 1) 0.00007 * threads - 0.00016 * pits - 0.0003 * smooth(collar, collar + 0.4, t) - 0.0002 * smooth(pupil * 1.15, pupil, t) else 0;
        inline for (0..3) |c| out.color[i * 4 + c] = surface.byte(surface.srgb(color[c]));
        inline for (0..3) |c| out.roughness[i * 4 + c] = surface.byte(if (t < 1.03) 0.7 else 0.42);
    }
    for (0..side) |yi| for (0..side) |xi| {
        const i = yi * side + xi;
        const x = (@as(f32, @floatFromInt(xi)) + 0.5) / @as(f32, @floatFromInt(side)) - 0.5;
        const y = 0.5 - (@as(f32, @floatFromInt(yi)) + 0.5) / @as(f32, @floatFromInt(side));
        const s = std.math.hypot(x, y) / 0.49;
        var n_out: V = .{ 0, 0, 1 };
        const angle = std.math.asin(@min(s, 1)) / deg;
        if (angle < rim(e) and xi > 0 and yi > 0 and xi + 1 < side and yi + 1 < side) {
            // The iris's own normal, seen from the cornea's the mesh has.
            const lies = vec.unit(.{ (heights[i - 1] - heights[i + 1]) / (2 * step), (heights[i + side] - heights[i - side]) / (2 * step), 1 });
            const c = normal(e, angle);
            const over: V = if (s < 1e-5) .{ 0, 0, 1 } else .{ c[0] * x / 0.49 / s, c[0] * y / 0.49 / s, c[1] };
            const right = vec.unit(V{ 1, 0, 0 } - over * splat(over[0]));
            const up = vec.cross(over, right);
            const own = V{ vec.dot(lies, right), vec.dot(lies, up), vec.dot(lies, over) };
            const fade = smooth(rim(e), rim(e) * 0.85, angle);
            n_out = vec.unit(vec.mix(.{ 0, 0, 1 }, own, fade));
        }
        inline for (0..3) |c| out.normal[i * 4 + c] = surface.byte(n_out[c] * 0.5 + 0.5);
    };
    return out;
}

test "a round eye's normals point from its middle, and the iris ends where it does" {
    const e: model.Eye = .{ .middle = @splat(0), .outside = @splat(0.012), .iris = 0.0053 };
    for ([_]f32{ 0, 1, 20, 60, 85 }) |angle| {
        const n = normal(e, angle);
        try std.testing.expectApproxEqAbs(@sin(angle * deg), n[0], 0.03);
        try std.testing.expectApproxEqAbs(@cos(angle * deg), n[1], 0.03);
    }
    try std.testing.expectApproxEqAbs(0.0053 * 1.03, reach(e, rim(e)) * @sin(rim(e) * deg), 1e-6);
}
