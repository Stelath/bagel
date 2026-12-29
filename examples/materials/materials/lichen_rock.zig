//! Dark schist, split along its layers and cracked across them, under seven kinds of lichen: old black crust, smooth
//! brown shields with pale rims, torn ash-grey, rough yellow-green, small pale rings, and specks of gold and rust.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1.5, 1.5 };
pub const finish: material.Finish = .{ .vary = 0.9, .specular = 0.15 };

pub fn make(m: material.Maker) !material.Surface {
    return grown(m, .{});
}

/// How much of each kind there is, 1 for what this rock has.
pub const Kinds = struct { black: f32 = 1, brown: f32 = 1, ash: f32 = 1, green: f32 = 1, rings: f32 = 1, gold: f32 = 1, rust: f32 = 1 };

pub fn grown(m: material.Maker, much: Kinds) !material.Surface {
    const out = try stone(m);
    const damp = try m.noise(.{ .size = .{ 0.6, 0.45 }, .seed = 20, .octaves = 4 });
    // The pale ones want light, and keep out of the cracks.
    const open = try m.openness(out.height, 0.02);
    for (open) |*o| o.* = smooth(0.55, 0.95, o.*);

    const wet = try m.field();
    const dry = try m.field();
    for (wet, dry, damp) |*w, *d, v| {
        w.* = smooth(-1.3, 0.3, v);
        d.* = smooth(-1, 1, -v);
    }
    try m.crust(out, .{ .density = 70 * much.black, .size = 0.18, .fine = 1.5, .where = wet, .colors = .{ .{ 0.014, 0.0125, 0.0095 }, .{ 0.030, 0.0265, 0.020 } }, .rim = .{ 0.040, 0.036, 0.027 }, .edge = 0.002, .rise = 0.0004, .grain = 0.0022, .split = 0.5, .wander = 1.6, .gone = 0.18, .seed = 100 });
    try m.crust(out, .{ .density = 170 * much.brown, .size = 0.16, .smallest = 0.12, .fine = 1.8, .where = dry, .colors = .{ .{ 0.050, 0.046, 0.032 }, .{ 0.118, 0.107, 0.075 } }, .rim = .{ 0.20, 0.195, 0.142 }, .edge = 0.0024, .rise = 0.0011, .grain = 0.0016, .split = 0.12, .wander = 0.7, .seed = 110 });
    try m.crust(out, .{ .density = 420 * much.ash, .size = 0.10, .smallest = 0.10, .fine = 2.4, .where = try some(m, .{ 0.30, 0.16 }, 21, 4, -0.2, 1.1, open), .colors = .{ .{ 0.105, 0.104, 0.075 }, .{ 0.215, 0.212, 0.158 } }, .rim = .{ 0.38, 0.38, 0.300 }, .edge = 0.0012, .rise = 0.0013, .grain = 0.0024, .split = 0.25, .wander = 1.4, .gone = 0.36, .seed = 120 });
    try m.crust(out, .{ .density = 45 * much.green, .size = 0.085, .smallest = 0.2, .fine = 1.6, .where = try some(m, .{ 0.4, 0.3 }, 22, 2, 0, 0.9, open), .colors = .{ .{ 0.10, 0.12, 0.066 }, .{ 0.25, 0.28, 0.165 } }, .rim = .{ 0.21, 0.23, 0.15 }, .edge = 0.004, .rise = 0.0032, .grain = 0.0030, .split = 0.6, .wander = 0.8, .gone = 0.05, .seed = 130 });
    try m.crust(out, .{ .density = 1900 * much.rings, .size = 0.040, .smallest = 0.12, .fine = 2.8, .where = try some(m, .{ 0.35, 0.3 }, 23, 3, -0.3, 0.9, null), .colors = .{ .{ 0.095, 0.092, 0.066 }, .{ 0.19, 0.184, 0.138 } }, .rim = .{ 0.28, 0.28, 0.215 }, .edge = 0.0013, .rise = 0.0009, .grain = 0.0012, .split = 0.1, .wander = 0.35, .seed = 140 });
    try m.crust(out, .{ .density = 30 * much.gold, .size = 0.035, .smallest = 0.2, .where = try some(m, .{ 0.5, 0.4 }, 24, 2, 0.9, 1.7, null), .colors = .{ .{ 0.20, 0.175, 0.035 }, .{ 0.33, 0.29, 0.065 } }, .rim = .{ 0.32, 0.28, 0.05 }, .edge = 0.001, .rise = 0.0016, .grain = 0.0022, .split = 0.4, .wander = 0.9, .gone = 0.18, .seed = 150 });
    try m.crust(out, .{ .density = 40 * much.rust, .size = 0.030, .smallest = 0.2, .where = try some(m, .{ 0.5, 0.4 }, 25, 2, 0.7, 1.6, null), .colors = .{ .{ 0.10, 0.030, 0.014 }, .{ 0.20, 0.066, 0.026 } }, .rim = .{ 0.15, 0.045, 0.016 }, .edge = 0.001, .rise = 0.0008, .grain = 0.0016, .split = 0.4, .wander = 0.9, .gone = 0.24, .seed = 160 });

    const deep = try m.openness(out.height, 0.012);
    for (out.color, deep) |*c, o| c.* = shade(c.*, 0.35 + 0.65 * smooth(0.35, 0.95, o));
    return out;
}

/// The bare stone.
pub fn stone(m: material.Maker) !material.Surface {
    const folds = try m.noise(.{ .size = .{ 0.5, 0.35 }, .seed = 1, .octaves = 3 });
    const rough = try m.noise(.{ .size = .{ 0.03, 0.02 }, .seed = 2, .octaves = 4, .gain = 0.6 });
    const by: material.Bend = .{ .x = try m.scale(rough, 0.004), .y = try m.field() };
    const across: material.Bend = .{ .x = try m.field(), .y = try m.scale(rough, 0.0035) };
    for (across.x, folds, rough) |*x, f, r| x.* = 0.030 * f + 0.0035 * r;
    const joints = try m.cells(.{ .size = .{ 0.55, 0.38 }, .seed = 6, .bend = across });
    // Each block between its joints has slipped and lies at a slant of its own.
    for (by.y, folds, rough, joints.tilt, joints.id) |*y, f, r, tilt, id| y.* = 0.026 * f + 0.0016 * r + 0.045 * tilt + 0.05 * id;
    // It breaks into plates between its layers, and those into splinters.
    const layers = try m.bend(try m.noise(.{ .size = .{ 0.30, 0.011 }, .seed = 3, .octaves = 6, .gain = 0.62 }), by);
    const plates = try m.cells(.{ .size = .{ 0.26, 0.045 }, .seed = 4, .bend = by });
    const splinters = try m.cells(.{ .size = .{ 0.07, 0.016 }, .seed = 5, .bend = by });
    const grain = try m.noise(.{ .size = .{ 0.005, 0.0035 }, .seed = 8, .octaves = 5, .gain = 0.8 });
    const swell = try m.noise(.{ .size = .{ 0.6, 0.4 }, .seed = 9, .octaves = 3 });
    const veins = try m.bend(try m.noise(.{ .size = .{ 0.5, 0.07 }, .seed = 10, .octaves = 2 }), by);
    const rust = try m.noise(.{ .size = .{ 0.16, 0.05 }, .seed = 11, .octaves = 6, .gain = 0.7 });

    const out = try m.surface();
    const cracks = try m.field();
    for (cracks, out.height, joints.inside, joints.tilt, plates.inside, plates.id, swell) |*crack, *h, in, tilt, between, id, w| {
        crack.* = @max(1 - smooth(0.002, 0.012, in), (1 - smooth(0.006, 0.05, between)) * smooth(-0.6, 0.6, w + 2 * (id - 0.5)));
        h.* = 0.006 * w + 0.004 * tilt - 0.007 * crack.*;
    }
    for (out.height, plates.inside, plates.id, plates.tilt, splinters.id, splinters.tilt, layers, grain) |*h, in, id, tilt, sid, st, l, g|
        h.* += 0.0030 * id + 0.0030 * tilt * smooth(0, 0.3, in) + 0.0012 * sid + 0.0008 * st + 0.0009 * l + 0.00016 * g;
    for (out.color, out.roughness, layers, splinters.id, veins, folds, rust, cracks, grain) |*c, *r, l, sid, v, f, u, crack, g| {
        c.* = mix(.{ 0.030, 0.027, 0.020 }, .{ 0.088, 0.079, 0.057 }, 0.5 + 0.22 * l + 0.35 * (sid - 0.5));
        c.* = mix(c.*, .{ 0.26, 0.25, 0.22 }, 0.7 * smooth(0.10, 0.03, @abs(v - 0.9)) * smooth(0.3, 1.2, f));
        c.* = mix(c.*, .{ 0.085, 0.042, 0.018 }, 0.6 * smooth(0.9, 2, u + 0.9 * crack));
        c.* = shade(c.*, 1 + 0.16 * g);
        r.* = 0.86 - 0.12 * smooth(0, 2, l);
    }
    return out;
}

/// The chance of a lichen: patches of ground it likes, from none where the noise is `from` to all where it is `to`.
fn some(m: material.Maker, spread: [2]f32, seed: u32, octaves: u32, from: f32, to: f32, light: ?material.Field) !material.Field {
    const out = try m.noise(.{ .size = spread, .seed = seed, .octaves = octaves });
    for (out, 0..) |*v, i| v.* = smooth(from, to, v.*) * if (light) |l| l[i] else 1;
    return out;
}
