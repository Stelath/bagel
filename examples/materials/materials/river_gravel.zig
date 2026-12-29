//! A river's gravel at low water: stones of many rocks and all sizes, worn round but for a few that broke late, the small in
//! the gaps of the large, on coarse sand. Dry: the engine wets what is near water.

const std = @import("std");
const material = @import("material");
const space = material.space;
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const lerp = material.lerp;
const Color = material.Color;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 1.2, .specular = 0.7 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try bed(m);
    try stones(m, out, &.{
        .{ .count = 28, .long = .{ 0.13, 0.27 }, .sunk = 1.25, .worn = .{ 0.45, 0.95 } },
        .{ .count = 270, .long = .{ 0.070, 0.145 }, .sunk = 1.2, .worn = .{ 0.35, 0.95 }, .perch = 0.08 },
        .{ .count = 1000, .long = .{ 0.034, 0.075 }, .sunk = 1.05, .worn = .{ 0.25, 0.95 }, .perch = 0.05 },
        .{ .count = 6000, .long = .{ 0.016, 0.036 }, .sunk = 0.8, .worn = .{ 0.15, 0.9 }, .perch = 0.01 },
        .{ .count = 26000, .long = .{ 0.007, 0.017 }, .sunk = 0.45, .perch = 0.002 },
        .{ .count = 70000, .long = .{ 0.0028, 0.0070 }, .sunk = 0.3, .perch = 0.0005 },
        .{ .count = 150, .long = .{ 0.030, 0.085 }, .sunk = 0.5, .worn = .{ 0.2, 0.9 }, .perch = 0.4 },
    }, 1);
    // The flood left it level.
    const broad = try m.blur(out.height, 0.12);
    for (out.height, broad) |*h, b| h.* -= 0.7 * b;
    try silt(m, out, 0.3);
    return out;
}

/// Coarse sand, blown and washed into low swells.
pub fn bed(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.5, 0.5 }, .seed = 1, .octaves = 4 });
    const grit = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 2, .octaves = 3, .gain = 0.8 });
    const tone = try m.noise(.{ .size = .{ 0.08, 0.08 }, .seed = 3, .octaves = 6, .gain = 0.7 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, grit, tone) |*h, *c, *r, s, g, t| {
        h.* = 0.012 * s + 0.0006 * g;
        c.* = shade(mix(.{ 0.155, 0.128, 0.098 }, .{ 0.275, 0.232, 0.182 }, 0.5 + 0.2 * t), 1 + 0.2 * g);
        r.* = 0.92;
    }
    return out;
}

/// Stones of one range of sizes.
pub const Range = struct {
    /// On the tile, and metres the smallest and the largest are long.
    count: u32,
    long: [2]f32,
    sunk: f32 = 0.2,
    /// The chance that one stays on a larger one.
    perch: f32 = 0.5,
    /// How round they are, from and to.
    worn: [2]f32 = .{ 0.05, 0.7 },
    /// The chance, 0 to 1, that one falls where it would. Everywhere by default.
    where: ?material.Field = null,
    /// What they are of, each as likely. By default what a river brings.
    rocks: []const Rock = &.{},
};

pub const Rock = enum { granite, sandstone, limestone, slate, greenstone, quartzite, red };
/// What each has of its own: its rock, two colours and a tone, and a number to turn its grain by.
pub const Stone = struct { rock: Rock, light: Color, dark: Color, tone: f32, way: space.V, vein: f32, stain: f32, long: f32 };

/// Drops stones on a surface, one range after another.
pub fn stones(m: material.Maker, out: material.Surface, ranges: []const Range, seed: u32) !void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const r = prng.random();
    var pile: material.Pile = try .init(m, out.height);
    var all: std.ArrayList(Stone) = .empty;
    for (ranges) |s| for (0..s.count) |_| {
        const at = [2]f32{ r.float(f32) * m.size[0], r.float(f32) * m.size[1] };
        if (s.where) |w| if (m.sample(w, .{ at[0] / m.size[0], at[1] / m.size[1] }) < r.float(f32)) continue;
        const one = form(r, s);
        const long = one[1].long;
        if (try pile.stone(one[0], .{ .at = at, .turn = std.math.tau * r.float(f32), .roam = 0.8 * long, .tries = if (long > 0.006) 5 else 2, .sunk = s.sunk * (0.7 + 0.6 * r.float(f32)), .perch = s.perch }) == null) continue;
        try all.append(m.gpa, one[1]);
    };
    for (pile.piece, pile.on, out.height, out.color, out.roughness) |id, on, *h, *c, *rough| {
        if (id == material.Pile.none) continue;
        const look = paint(all.items[id], on, id);
        c.* = look.color;
        rough.* = look.roughness;
        h.* += look.height;
    }
}

/// One stone of a range: its shape and its rock.
pub fn form(r: std.Random, s: Range) struct { material.Body, Stone } {
    // Many small ones to a large one.
    const long = s.long[0] * std.math.pow(f32, s.long[1] / s.long[0], std.math.pow(f32, r.float(f32), 1.6));
    const wide = 0.48 + 0.46 * r.float(f32);
    const rock = if (s.rocks.len > 0) s.rocks[r.uintLessThan(usize, s.rocks.len)] else pick(r);
    const flat: f32 = if (rock == .slate) 0.28 else 0.42;
    const half = 0.5 * long;
    const round = r.float(f32);
    return .{ .{
        .half = .{ half, half * wide, half * wide * (flat + 0.35 * r.float(f32)) },
        .worn = s.worn[0] + (s.worn[1] - s.worn[0]) * round,
        .lumps = if (long > 0.008) 0.05 + 0.20 * r.float(f32) * (1.2 - round) else 0,
        .lump = @max(0.38 * long, 0.004),
        .octaves = if (long > 0.03) 5 else if (long > 0.012) 3 else 1,
        .seed = r.int(u32),
    }, describe(r, rock, long) };
}

fn pick(r: std.Random) Rock {
    const x = r.float(f32);
    for ([_]struct { f32, Rock }{ .{ 0.18, .granite }, .{ 0.42, .sandstone }, .{ 0.59, .limestone }, .{ 0.67, .slate }, .{ 0.75, .greenstone }, .{ 0.86, .quartzite } }) |k| if (x < k[0]) return k[1];
    return .red;
}

fn describe(r: std.Random, rock: Rock, long: f32) Stone {
    const pair: [2]Color = switch (rock) {
        .granite => .{ .{ 0.36, 0.31, 0.26 }, .{ 0.045, 0.042, 0.040 } },
        .sandstone => .{ .{ 0.31, 0.245, 0.170 }, .{ 0.195, 0.140, 0.090 } },
        .limestone => .{ .{ 0.30, 0.285, 0.255 }, .{ 0.165, 0.158, 0.145 } },
        .slate => .{ .{ 0.140, 0.136, 0.130 }, .{ 0.066, 0.064, 0.063 } },
        .greenstone => .{ .{ 0.185, 0.190, 0.160 }, .{ 0.085, 0.092, 0.078 } },
        .quartzite => .{ .{ 0.52, 0.475, 0.40 }, .{ 0.36, 0.295, 0.215 } },
        .red => .{ .{ 0.215, 0.158, 0.143 }, .{ 0.110, 0.074, 0.070 } },
    };
    // No two of a rock are quite of a colour.
    const warm = 0.06 * r.floatNorm(f32);
    const cast: Color = .{ 1 + warm + 0.02 * r.floatNorm(f32), 1, 1 - 1.3 * warm };
    return .{
        .rock = rock,
        .light = pair[0] * cast,
        .dark = pair[1] * cast,
        .tone = @exp(0.44 * r.floatNorm(f32) - 0.06),
        .way = space.unit(.{ r.floatNorm(f32), r.floatNorm(f32), 1.5 * r.floatNorm(f32) }),
        .vein = if (r.float(f32) < 0.16) (2 * r.float(f32) - 1) * 0.25 * long else 9,
        .stain = r.float(f32),
        .long = long,
    };
}

const Look = struct { color: Color, roughness: f32, height: f32 };

/// What a stone looks like `on` metres from its middle.
pub fn paint(s: Stone, on: space.V, id: u32) Look {
    const q = on + space.splat(@as(f32, @floatFromInt(id % 4096)) * 0.173);
    // Its grains, half a millimetre and one across, what they bunch into, and its larger parts.
    const speck = 0.6 * space.noise(q * space.splat(2300), 20) + 0.6 * space.noise(q * space.splat(1100), 21);
    const fine = space.layers(q * space.splat(420), 21, 2);
    const mid = space.layers(q * space.splat(120), 22, 3);
    const slow = space.layers(q * space.splat(1.7 / s.long), 23, 4);
    const blot = space.layers(q * space.splat(6 / s.long), 35, 4);
    var c: Color = undefined;
    var rough: f32 = 0.80;
    // It is worn as a field of small pits, deeper on a coarse stone.
    const dense: f32 = switch (s.rock) {
        .slate, .greenstone => 0.35,
        .limestone, .quartzite => 0.6,
        else => 1,
    };
    const coarse = dense * (0.5 + 1.1 * @mod(s.stain * 13, 1));
    var high: f32 = coarse * (0.00006 * speck + 0.00020 * fine + 0.00022 * mid) - 0.0004 * coarse * smooth(0.55, 1.0, space.noise(q * space.splat(210), 32)) * smooth(-0.1, 0.6, slow);
    switch (s.rock) {
        .granite => {
            // Crystals two or three millimetres across: feldspar, grey quartz and black mica.
            const k = space.cells(q * space.splat(420), 24);
            c = if (k.id < 0.52) mix(s.light, s.light * Color{ 1.12, 0.92, 0.80 }, 5 * (k.id - 0.3)) else if (k.id < 0.80) mix(s.light, s.dark, 0.45 + 0.2 * k.id) else s.dark;
            c = shade(mix(c, mix(s.light, s.dark, 0.35), 0.45), 1 + 0.18 * speck + 0.10 * mid);
            high -= 0.00005 * smooth(0.7, 0.9, k.id);
        },
        .sandstone, .red => {
            // Laid down in beds, some of them darker.
            const beds = space.dot(q, s.way) + 0.004 * slow;
            const bed_tone = space.layers(.{ beds * 60, slow * 0.4, 0.5 }, 25, 4) * (0.10 + 0.9 * smooth(0.75, 0.95, @mod(s.stain * 7, 1)));
            c = shade(mix(s.dark, s.light, std.math.clamp(0.66 + 0.45 * bed_tone + 0.10 * slow, 0, 1.2)), 1 + 0.30 * speck + 0.12 * fine + 0.10 * mid);
            high += 0.00010 * bed_tone;
            rough = 0.88;
        },
        .limestone, .greenstone => {
            c = shade(mix(s.dark, s.light, std.math.clamp(0.66 + 0.40 * slow + 0.25 * mid + 0.1 * fine, 0, 1.2)), 1 + 0.12 * speck);
            // Hairs of calcite.
            const hair = @abs(space.layers(q * space.splat(38), 26, 2));
            c = mix(c, shade(s.light, 1.5), 0.5 * smooth(0.035, 0.005, hair) * smooth(0.1, 0.7, space.noise(q * space.splat(22), 27)));
            rough = 0.74;
        },
        .slate => {
            const leafs = space.dot(q, .{ 0, 0.1, 1 });
            c = shade(mix(s.dark, s.light, std.math.clamp(0.55 + 0.35 * space.layers(.{ q[0] * 30, q[1] * 30, leafs * 500 }, 28, 3) + 0.25 * slow, 0, 1.2)), 1 + 0.13 * speck + 0.08 * fine);
            high += 0.00010 * space.noise(.{ q[0] * 40, q[1] * 40, leafs * 700 }, 29);
            rough = 0.68;
        },
        .quartzite => {
            c = shade(mix(s.dark, s.light, std.math.clamp(0.75 + 0.45 * slow + 0.15 * mid, 0, 1.1)), 1 + 0.08 * speck + 0.05 * fine);
            rough = 0.66;
        },
    }
    // One vein of quartz straight through some, standing out a little.
    const off = @abs(space.dot(on, s.way) - s.vein + 0.0015 * mid) - 0.012 * s.long * (1 + 0.6 * slow);
    const vein = smooth(0.0004, -0.0002, off);
    c = mix(c, .{ 0.50, 0.47, 0.41 }, 0.85 * vein);
    high += 0.0002 * vein;
    // A crack or two in one of three, dark with dirt.
    if (@mod(s.stain * 31, 1) < 0.30) {
        const across = space.unit(space.cross(s.way, .{ 0.31, 0.83, 0.47 }));
        const along = space.dot(on, across) / s.long + 0.10 * (s.stain - 0.5) + 0.05 * slow + 0.006 * mid;
        const crack = smooth(0.012, 0.0, @abs(along)) * smooth(-0.1, 0.35, space.noise(q * space.splat(1.6 / s.long), 34));
        c = shade(c, 1 - 0.6 * crack);
        high -= 0.005 * s.long * crack;
    }
    // Dirt stays in the pits, and what stands out is rubbed pale.
    c = shade(c, 1 + (0.35 + 0.65 * dense) * std.math.clamp(0.13 * speck + 0.13 * fine + 0.11 * mid, -0.45, 0.4));
    // Iron that seeped in, a darker skin where it lay under water, and knocks that show the fresh stone.
    c = mix(c, c * Color{ 1.10, 0.68, 0.36 }, 0.8 * smooth(0.35, 1.2, slow + 0.25 * fine + 1.6 * (s.stain - 0.62)));
    c = shade(c, s.tone * (1 - 0.30 * smooth(0.1, 1.1, space.layers(q * space.splat(2.6 / s.long), 30, 4) + 0.5 * (s.stain - 0.5))));
    const knock = smooth(0.62, 0.95, space.noise(q * space.splat(85), 31)) * smooth(0.0, 0.6, mid);
    c = mix(c, shade(c, 1.45), 0.6 * knock);
    high -= 0.00012 * knock;
    // Dry, it wears the dust of the last water, some hardly any, blotched where it dried last.
    c = mix(shade(c, 1 + 0.17 * blot), .{ 0.315, 0.268, 0.215 }, (0.25 + 1.3 * @mod(s.stain * 53, 1)) * (0.07 + 0.15 * smooth(-0.4, 1.0, blot + 0.4 * fine)));
    return .{ .color = @max(c, @as(Color, @splat(0.004))), .roughness = rough + 0.05 * mid, .height = high };
}

/// What the last flood left: a film of silt on all of it, thicker where it is low and shut in.
pub fn silt(m: material.Maker, out: material.Surface, much: f32) !void {
    const lies = try m.noise(.{ .size = .{ 0.25, 0.25 }, .seed = 7, .octaves = 6, .gain = 0.65 });
    const speck = try m.noise(.{ .size = .{ 0.005, 0.005 }, .seed = 8, .octaves = 3, .gain = 0.8 });
    const open = try m.openness(out.height, 0.02);
    const level = try m.blur(out.height, 0.02);
    for (out.height, out.color, out.roughness, lies, speck, open, level) |h, *c, *r, l, s, o, v| {
        const low = smooth(0.004, -0.006, h - v) * smooth(0.95, 0.55, o);
        const t = std.math.clamp(much * (0.10 + 0.09 * l + 0.05 * s + 0.9 * low), 0, 0.9);
        c.* = shade(mix(c.*, shade(.{ 0.225, 0.186, 0.140 }, 1 + 0.12 * s), t), 0.45 + 0.55 * smooth(0.15, 0.75, o));
        r.* = lerp(r.*, 0.93, t);
    }
}
