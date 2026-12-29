//! Moss, for whatever it grows on: that thing's own shape drawn again in the material `cushion`, swollen where moss thrives
//! and sunk where it does not, with short shoots all over it. No plant of its own.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const V = plant.V;

pub const shoot: plant.Shape = .{ .long = 0.01, .texels = 256, .wide = 0.4, .widest = 0.55, .foot = 0.5, .tip = 0.45, .stalk = 0.02, .needles = 9, .needle = 0.07, .slant = 0.75, .curl = 0, .roll = 0, .fold = 0, .wave = 0, .rows = 1, .across = 1, .roughness = 0.8, .tones = &.{
    .{ .young = .{ 0.031, 0.047, 0.006 }, .old = .{ 0.047, 0.065, 0.008 }, .vein = .{ 0.048, 0.048, 0.011 } },
    .{ .young = .{ 0.020, 0.034, 0.005 }, .old = .{ 0.034, 0.049, 0.007 }, .vein = .{ 0.036, 0.036, 0.010 } },
    .{ .young = .{ 0.043, 0.046, 0.007 }, .old = .{ 0.065, 0.062, 0.011 }, .vein = .{ 0.065, 0.045, 0.015 } },
} };

pub const Where = struct {
    /// Metres from one shoot to the next. They are the longer, the further apart.
    apart: f32 = close,
    /// How well it does: at 0 on top and in patches down the sides, at 1 all round.
    wet: f32 = 0,
    /// Metres up to which it climbs.
    top: f32 = 1000,
    /// Metres it is sunk where none grows: more than the furrows of what bears it are deep.
    under: f32 = 0.004,
    /// Metres it stands off where it does best.
    thick: f32 = 0.026,

    const close = 0.0042;
};

/// Makes moss of all that is drawn in `cushion`, whose vertices start at `first`, with its shoots in the material `shoot`.
pub fn grow(p: *plant.Plant, first: usize, where: Where) !void {
    const moss = swell(p, first, where);
    for (try p.over("cushion", .{ .apart = where.apart, .up = -0.5 })) |s| {
        // On the cushion's side `way` leans off its bearer's, but by little.
        const thrives, _ = moss.thrives(s.at, s.way);
        // Round the cushion they stand ever further apart, straight out of what bears it.
        const ring = material.smooth(-0.6, 0.05, thrives);
        if (p.random.float(f32) > ring * ring) continue;
        const long = p.between(0.006, 0.014) * (where.apart / Where.close) * (0.5 + 0.5 * ring);
        const way = s.way + p.stray(0.6) + V{ 0, 0.25, 0 };
        const from = s.at + s.way * plant.splat(moss.sunk(thrives) - 0.003);
        try p.leaf("shoot", from, way, s.out, long);
        try p.leaf("shoot", from, way, plant.cross(s.way, s.out), long);
    }
}

/// Lifts what is drawn from the vertex `first` on where moss thrives, as snow lies too, and sinks the rest of it.
pub fn swell(p: *plant.Plant, first: usize, where: Where) Moss {
    const moss: Moss = .{ .phase = p.stray(3), .where = where };
    for (p.mesh.positions.items[first..], p.mesh.normals.items[first..]) |*at, *n| {
        const q: V = at.*;
        const out: V = n.*;
        const thick = moss.thick(q, out);
        const h = 0.002;
        const slope = (V{ moss.thick(q + V{ h, 0, 0 }, out), moss.thick(q + V{ 0, h, 0 }, out), moss.thick(q + V{ 0, 0, h }, out) } - plant.splat(thick)) / plant.splat(h);
        at.* = q + out * plant.splat(thick);
        n.* = plant.unit(out - slope + out * plant.splat(plant.dot(slope, out)));
    }
    return moss;
}

/// The lowest `long` metres or more of a trunk, to be drawn again in `cushion`.
pub fn foot(a: plant.Axis, long: f32) plant.Axis {
    var n: usize = 2;
    var sum = plant.length(a.points[1] - a.points[0]);
    while (n < a.points.len and sum < long) : (n += 1) sum += plant.length(a.points[n] - a.points[n - 1]);
    var out = a;
    out.points = a.points[0..n];
    out.radii = a.radii[0..n];
    out.open = true;
    return out;
}

const Moss = struct {
    phase: V,
    where: Where,

    /// Metres it stands above what bears it at `q`, whose side there faces `out`: less than 0 where none grows.
    fn thick(m: Moss, q: V, out: V) f32 {
        const well, const lumps = m.thrives(q, out);
        return m.where.thick * material.smooth(0, 0.7, well) * lumps - m.sunk(well);
    }

    fn sunk(m: Moss, well: f32) f32 {
        return m.where.under * material.smooth(0.08, -0.05, well);
    }

    /// How well it does there, from 0 on so well that it makes a cushion, and how lumpy that is, about 1.
    fn thrives(m: Moss, q: V, out: V) struct { f32, f32 } {
        const a = q * plant.splat(7) + m.phase;
        const b = q * plant.splat(31) + m.phase;
        const c = q * plant.splat(110) + m.phase;
        const patch = @sin(a[0] + 1.3 * @sin(a[2])) + @sin(1.2 * a[2] + @sin(a[1] + a[0]));
        const hump = @sin(b[0] + 1.1 * @sin(b[2])) * @sin(1.1 * b[2] + 0.9 * @sin(b[1] + 0.7 * b[0]));
        const fray = @sin(c[0] + 1.4 * @sin(c[1])) * @sin(1.1 * c[2] + 1.2 * @sin(0.8 * c[0]));
        return .{ 0.8 * out[1] + 0.32 * patch + 0.3 * hump + 0.2 * fray + m.where.wet - 2 * material.smooth(0.4 * m.where.top, m.where.top, q[1]), 0.8 + 0.35 * hump + 0.08 * fray };
    }
};

/// Between the shoots and beyond where they can be told apart.
pub const Cushion = struct {
    pub const size = .{ 0.4, 0.4 };
    pub const cell = 0.008;

    pub fn make(m: material.Maker) !material.Surface {
        const tufts = try m.cells(.{ .size = .{ 0.0045, 0.0045 }, .seed = 1 });
        const soft = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 2, .octaves = 4 });
        const out = try m.surface();
        for (out.height, out.color, out.roughness, tufts.inside, tufts.id, soft) |*h, *c, *r, in, id, l| {
            h.* = 0.0025 * in + 0.001 * id;
            c.* = material.shade(material.mix(.{ 0.036, 0.058, 0.008 }, .{ 0.078, 0.104, 0.013 }, std.math.clamp(0.5 * id + 0.5 + 0.4 * l, 0, 1)), 0.6 + 0.4 * in);
            r.* = 0.9;
        }
        return out;
    }
};
