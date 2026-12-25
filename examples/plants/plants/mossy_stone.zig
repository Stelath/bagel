//! A stone in a wet wood. Its moss is the stone's own shape again, swollen where moss thrives and sunk into the stone
//! where it does not, with short shoots all over that.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const V = plant.V;

pub const materials = .{
    .rock = @import("lichen_rock.zig"),
    .cushion = Cushion,
    .shoot = plant.Leaf(.{ .long = 0.01, .texels = 256, .wide = 0.4, .widest = 0.55, .foot = 0.5, .tip = 0.45, .stalk = 0.02, .needles = 9, .needle = 0.07, .slant = 0.75, .curl = 0.3, .roll = 0, .fold = 0, .wave = 0, .rows = 2, .across = 1, .roughness = 0.8, .tones = &.{
        .{ .young = .{ 0.052, 0.078, 0.010 }, .old = .{ 0.078, 0.108, 0.014 }, .vein = .{ 0.08, 0.08, 0.018 } },
        .{ .young = .{ 0.034, 0.056, 0.008 }, .old = .{ 0.056, 0.082, 0.011 }, .vein = .{ 0.06, 0.06, 0.016 } },
        .{ .young = .{ 0.085, 0.092, 0.014 }, .old = .{ 0.13, 0.125, 0.022 }, .vein = .{ 0.13, 0.09, 0.03 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const stone: material.Boulder = .init(p.random, .{ p.between(0.35, 0.55), p.between(0.28, 0.4), p.between(0.35, 0.5) });
    try p.mesh.boulder("rock", stone, 48, @import("lichen_rock.zig").size);
    const moss: Moss = .{ .phase = p.stray(3) };
    const first = p.mesh.positions.items.len;
    try p.mesh.boulder("cushion", stone, 96, Cushion.size);
    for (p.mesh.positions.items[first..], p.mesh.normals.items[first..]) |*at, *n| {
        const q: V = at.*;
        const out: V = n.*;
        const thick = moss.thick(q, out);
        const h = 0.002;
        const slope = (V{ moss.thick(q + V{ h, 0, 0 }, out), moss.thick(q + V{ 0, h, 0 }, out), moss.thick(q + V{ 0, 0, h }, out) } - plant.splat(thick)) / plant.splat(h);
        at.* = q + out * plant.splat(thick);
        n.* = plant.unit(out - slope + out * plant.splat(plant.dot(slope, out)));
    }
    for (try p.over("cushion", .{ .apart = 0.0042, .up = -0.5 })) |s| {
        // On the cushion's side `way` leans off the stone's, but by little.
        if (moss.thick(s.at, s.way) < 0.001) continue;
        const long = p.between(0.006, 0.014);
        const way = s.way + p.stray(0.6) + V{ 0, 0.25, 0 };
        const foot = s.at - s.way * plant.splat(0.003);
        try p.leaf("shoot", foot, way, s.out, long);
        try p.leaf("shoot", foot, way, plant.cross(s.way, s.out), long);
    }
}

const Moss = struct {
    phase: V,

    /// Metres it stands above the stone at `q`, whose side there faces `out`: less than 0 where none grows.
    fn thick(m: Moss, q: V, out: V) f32 {
        const a = q * plant.splat(7) + m.phase;
        const b = q * plant.splat(31) + m.phase;
        const c = q * plant.splat(110) + m.phase;
        const patch = @sin(a[0] + 1.3 * @sin(a[2])) + @sin(1.2 * a[2] + @sin(a[1] + a[0]));
        const hump = @sin(b[0] + 1.1 * @sin(b[2])) * @sin(1.1 * b[2] + 0.9 * @sin(b[1] + 0.7 * b[0]));
        const fray = @sin(c[0] + 1.4 * @sin(c[1])) * @sin(1.1 * c[2] + 1.2 * @sin(0.8 * c[0]));
        const thrives = 0.8 * out[1] + 0.32 * patch + 0.2 * hump + 0.09 * fray;
        return 0.026 * material.smooth(0, 0.7, thrives) * (0.8 + 0.35 * hump + 0.08 * fray) - 0.004 * material.smooth(0.08, -0.05, thrives);
    }
};

/// Between the shoots and beyond where they can be told apart.
const Cushion = struct {
    pub const size = .{ 0.4, 0.4 };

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
