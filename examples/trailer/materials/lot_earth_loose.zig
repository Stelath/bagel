//! The earth of `lot_earth.zig` dug up: clods and crumbs of all sizes on each other, fine earth between them.

const std = @import("std");
const material = @import("material");
const packed_earth = @import("lot_earth.zig");
const space = material.space;
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = packed_earth.size;
pub const finish = packed_earth.finish;

pub fn make(m: material.Maker) !material.Surface {
    const slow = try m.noise(.{ .size = .{ 0.5, 0.5 }, .seed = 1, .octaves = 4, .gain = 0.6 });
    const uneven = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    const grain = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 3, .octaves = 3, .gain = 0.8 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, slow, uneven, grain) |*h, *c, *r, s, u, g| {
        h.* = 0.004 * s + 0.0032 * u + 0.0007 * g;
        c.* = shade(mix(packed_earth.color, packed_earth.dust, smooth(-1.5, 2.5, s + 0.5 * u)), 0.78 + 0.09 * u + 0.09 * g);
        r.* = 0.93;
    }

    // Broken along planes and hardly worn; most are crumbs, and they lie thicker in some places than in others.
    var prng: std.Random.DefaultPrng = .init(1);
    const rand = prng.random();
    var pile: material.Pile = try .init(m, out.height);
    var tones: std.ArrayList([2]f32) = .empty;
    for ([_]struct { count: u32, long: [2]f32, sunk: f32 }{
        .{ .count = 130, .long = .{ 0.035, 0.075 }, .sunk = 0.9 },
        .{ .count = 1500, .long = .{ 0.016, 0.036 }, .sunk = 0.7 },
        .{ .count = 9000, .long = .{ 0.008, 0.018 }, .sunk = 0.5 },
        .{ .count = 42000, .long = .{ 0.0035, 0.009 }, .sunk = 0.35 },
    }, 0..) |of, k| for (0..of.count) |_| {
        const at = [2]f32{ rand.float(f32) * size[0], rand.float(f32) * size[1] };
        if (smooth(-1.6, 1.4, m.sample(slow, .{ at[0] / size[0], at[1] / size[1] })) < rand.float(f32)) continue;
        const long = std.math.lerp(of.long[0], of.long[1], std.math.pow(f32, rand.float(f32), 2));
        const seed = rand.int(u32);
        const body: material.Body = .{ .half = .{ 0.5 * long, 0.5 * long * (0.6 + 0.35 * rand.float(f32)), 0.5 * long * (0.4 + 0.4 * rand.float(f32)) }, .worn = 0.15 + 0.3 * rand.float(f32), .lumps = 0.16, .lump = 0.3 * long, .octaves = if (k < 2) 3 else 1, .lean = 0.5, .seed = seed };
        if (try pile.stone(body, .{ .at = at, .turn = std.math.tau * rand.float(f32), .roam = 0.6 * long, .tries = if (k < 3) 4 else 2, .sunk = of.sunk, .perch = 0.35 }) != null)
            try tones.append(m.gpa, .{ rand.float(f32), rand.float(f32) });
    };
    for (pile.piece, out.color, grain, uneven) |id, *c, g, u| if (id != material.Pile.none) {
        const tone = tones.items[id];
        c.* = shade(mix(packed_earth.color, packed_earth.dust, tone[0]), 0.66 + 0.30 * tone[1] + 0.09 * g + 0.04 * u);
    };
    const open = try m.openness(out.height, 0.022);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.42 + 0.58 * smooth(0.3, 0.95, o));
    return out;
}
