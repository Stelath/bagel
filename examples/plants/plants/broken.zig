//! Broken wood, for the ends of dead trunks and limbs: bundles of fibres, each torn off at its own length. No plant of its own.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const V = plant.V;
const splat = plant.splat;
const smooth = material.smooth;

/// Bare wood gone brown, split along its grain.
pub const Heart = plant.Bark(.{ .size = .{ 0.3, 0.6 }, .texels = 1024, .ridge = .{ 0.005, 0.12 }, .deep = 0.0016, .plate = .{ 0.006, 0.06 }, .lift = 0.0008, .furrow = .{ 0.055, 0.032, 0.017 }, .side = .{ 0.17, 0.105, 0.055 }, .crest = .{ 0.29, 0.20, 0.12 }, .algae = 0.2, .lichen = 0 });

/// The end of `a` at its foot, `t` 0, or its tip, 1, left `open` there: torn off up to `long` metres past its bark. In the
/// material `heart`.
pub fn end(p: *plant.Plant, a: plant.Axis, t: f32, long: f32) !void {
    const way = if (t < 0.5) -a.way(t) else a.way(t);
    const r = a.thick(t);
    const right = plant.unit(plant.cross(way, if (@abs(way[1]) > 0.9) V{ 1, 0, 0 } else plant.up));
    const torn: Torn = .{ .of = a, .t = t, .way = way, .right = right, .top = plant.cross(right, way), .long = long, .tall = p.between(0, std.math.tau), .phase = p.stray(20) };
    const sides: u32 = @intFromFloat(std.math.clamp(std.math.tau * r / 0.014, 12, 96));
    const rings: u32 = @intFromFloat(std.math.clamp(r / 0.012, 4, 18));
    const round = @max(1, @round(std.math.tau * r / Heart.size[0]));
    const m = &p.mesh;
    const middle = try m.vertex(torn.point(0, 0), way, .{ 0.5 * round, 0 });
    const first: u32 = @intCast(m.positions.items.len);
    for (1..rings + 1) |j| for (0..sides + 1) |k| {
        // The last one closes it to the bark.
        const share: f32 = if (j == rings) 1 else 0.95 * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(rings - 1));
        const angle = material.Mesh.around(k, sides);
        const q = torn.point(share, angle);
        const e = 0.02;
        const n = plant.cross(torn.point(share, angle + e) - torn.point(share, angle - e), torn.point(share + e, angle) - torn.point(share - e, angle));
        _ = try m.vertex(q, n, .{ round * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(sides)), -(plant.dot(q - a.at(t), way) + share * r) / Heart.size[1] });
    };
    for (0..sides) |k| try m.triangle("heart", .{ middle, first + @as(u32, @intCast(k)) + 1, first + @as(u32, @intCast(k)) });
    for (0..rings - 1) |j| for (0..sides) |k| try m.cell("heart", first, sides, @intCast(k), @intCast(j));
}

const Torn = struct {
    of: plant.Axis,
    t: f32,
    way: V,
    right: V,
    top: V,
    long: f32,
    /// Where round it the longest are.
    tall: f32,
    phase: V,

    /// `share` of the way from its middle to its bark, and a little over it at 1, for the bark is rough.
    fn point(s: Torn, share: f32, angle: f32) V {
        const out = s.right * splat(@cos(angle)) + s.top * splat(@sin(angle));
        const q = out * splat(share);
        const bundle = material.space.cells(q * splat(4) + s.phase, 1);
        const splinter = material.space.cells(q * splat(11) + s.phase, 2);
        // Most snap short, a few on one side late.
        const high = (0.1 + 0.9 * bundle.id * bundle.id) * (0.6 + 0.4 * splinter.id) * (0.55 + 0.45 * share * @cos(angle - s.tall));
        const split = smooth(0.14, 0, bundle.next - bundle.near);
        const edge = smooth(0.95, 1, share);
        const h = std.math.lerp(s.long * high * (1 - 0.5 * split), -0.02 * s.of.thick(s.t), edge);
        return s.of.at(s.t) + out * splat((share + 0.02 * edge) * s.of.reach(s.t, out)) + s.way * splat(h);
    }
};
