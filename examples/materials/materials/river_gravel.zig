//! A river's gravel at low water: stones of many kinds and all sizes, the larger on the smaller, worn round but for where
//! they broke, with the last flood's silt in the hollows and thinly over all. Dry: the engine wets what is near water.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 1.2, .specular = 0.7 };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.7, 0.7 }, .seed = 1, .octaves = 3 });
    const across = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 2, .octaves = 4, .gain = 0.55 });
    const down = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 3, .octaves = 4, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 4, .octaves = 5, .gain = 0.8 });
    const grit = try m.cells(.{ .size = .{ 0.007, 0.007 }, .seed = 5, .bend = .{ .x = try m.scale(across, 0.0015), .y = try m.scale(down, 0.0015) } });

    // The bed: coarse sand and silt.
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, across, grain, grit.inside, grit.id) |*h, *c, *r, s, a, g, in, id| {
        h.* = 0.010 * s + 0.0022 * a + 0.0022 * id * smooth(0.05, 0.6, in) + 0.0003 * g;
        c.* = mix(.{ 0.085, 0.066, 0.044 }, .{ 0.190, 0.152, 0.106 }, 0.35 + 0.45 * id * smooth(0, 0.4, in) + 0.12 * a);
        r.* = 0.93;
    }
    try stones(m, out, &.{
        .{ .density = 15000, .size = .{ 0.026, 0.014 }, .smallest = 0.22, .fine = 1.5, .room = 0, .sunk = 0.10, .seed = 10 },
        .{ .density = 2300, .size = .{ 0.060, 0.036 }, .smallest = 0.34, .fine = 1.9, .room = 0.30, .sunk = 0.16, .seed = 20 },
        .{ .density = 150, .size = .{ 0.13, 0.080 }, .smallest = 0.42, .fine = 1.8, .room = 0.65, .sunk = 0.24, .seed = 30 },
        .{ .density = 5, .size = .{ 0.26, 0.17 }, .smallest = 0.5, .fine = 1.4, .room = 0.9, .sunk = 0.34, .seed = 40 },
    });

    const open = try m.openness(out.height, 0.03);
    const deep = try m.openness(out.height, 0.012);
    const level = try m.blur(out.height, 0.03);
    for (out.height, out.color, out.roughness, open, deep, level, swell, across, grain) |h, *c, *r, o, d, l, s, a, g| {
        const hollow = std.math.clamp(smooth(0.85, 0.35, o) + 0.32 + 0.16 * s + 0.14 * a, 0, 0.94) * smooth(0.016, -0.002, h - l - 0.003 * a);
        const lies = @max(hollow, 0.24 + 0.08 * a);
        const silt = shade(mix(.{ 0.112, 0.083, 0.052 }, .{ 0.235, 0.184, 0.122 }, 0.5 + 0.18 * s + 0.1 * a), 1 + 0.10 * g);
        c.* = shade(mix(c.*, silt, 0.80 * lies), 0.50 + 0.50 * smooth(0.30, 0.90, 0.5 * (d + o)));
        r.* = material.lerp(r.*, 0.95, std.math.clamp(lies, 0, 1));
    }
    return out;
}

/// Stones of one range of sizes.
pub const Stones = struct {
    /// On each square metre, and metres the largest is across and down.
    density: f32,
    size: [2]f32,
    /// As in `material.PatchShape`.
    smallest: f32,
    fine: f32,
    room: f32,
    /// How deep they lie in what is under them, as a share of their half.
    sunk: f32,
    seed: u32,
};

const kinds = [_]material.Stop{
    .{ 0, .{ 0.105, 0.108, 0.108 } }, // slate
    .{ 0.14, .{ 0.158, 0.146, 0.124 } },
    .{ 0.40, .{ 0.215, 0.180, 0.132 } }, // sandstone
    .{ 0.65, .{ 0.165, 0.142, 0.112 } },
    .{ 0.80, .{ 0.235, 0.172, 0.110 } },
    .{ 0.90, .{ 0.165, 0.112, 0.090 } }, // iron in it
    .{ 0.96, .{ 0.235, 0.215, 0.180 } },
    .{ 1, .{ 0.40, 0.38, 0.33 } }, // quartz
};

/// Drops stones on a surface, each of `ranges` on those before.
pub fn stones(m: material.Maker, out: material.Surface, ranges: []const Stones) !void {
    const grain = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 4, .octaves = 5, .gain = 0.8 });
    const flecks = try m.noise(.{ .size = .{ 0.0035, 0.0035 }, .seed = 6, .octaves = 2, .gain = 0.8 });
    for (ranges) |s| {
        const wide = 0.8 * s.size[1];
        const lump = try m.noise(.{ .size = .{ wide, wide }, .seed = s.seed + 1, .octaves = 3, .gain = 0.4 });
        const other = try m.noise(.{ .size = .{ wide, wide }, .seed = s.seed + 2, .octaves = 3, .gain = 0.4 });
        const rust = try m.noise(.{ .size = .{ 0.05, 0.04 }, .seed = s.seed + 6, .octaves = 5, .gain = 0.6 });
        const stone = try m.patches(.{
            .density = s.density,
            .size = s.size,
            .smallest = s.smallest,
            .fine = s.fine,
            .corners = 0.9,
            .over = 1,
            .room = s.room,
            .bend = .{ .x = try m.scale(lump, 0.03 * s.size[1]), .y = try m.scale(other, 0.03 * s.size[1]) },
            .seed = s.seed,
        });
        const bed = try m.blur(out.height, 0.9 * s.size[1]);
        for (stone.inside, stone.id, stone.x, stone.y, stone.half, bed, lump, other, rust, grain, flecks, 0..) |in, id, x, y, half, under, b, o, stain, g, f, i| {
            if (in <= 0) continue;
            // More random numbers of its own.
            const j = @mod(id * 61, 1);
            const p = @mod(id * 1511, 1);
            const q = @mod(id * 337, 1);
            const edge = std.math.clamp(in / (half * (0.12 + 0.7 * j * j)), 0, 1);
            const dome = @sqrt(1 - (1 - edge) * (1 - edge));
            // Broken, it has flat faces, and above it is the lowest of them; the river wears it round.
            var broken: f32 = in / (half * (0.10 + 0.25 * p));
            for (0..5) |k| {
                const way = std.math.tau * (0.2 * @as(f32, @floatFromInt(k)) + 0.16 * @mod(q * (3 + 5 * @as(f32, @floatFromInt(k))), 1));
                const steep = @mod(p * (7 + 11 * @as(f32, @floatFromInt(k))), 1);
                broken = @min(broken, 0.55 + 0.35 * steep - (0.10 + 0.85 * steep * steep) * (x * @cos(way) + y * @sin(way) + 0.03 * b));
            }
            const round = smooth(0.35, 0.95, j);
            const shape = material.lerp(@max(broken, 0), (0.50 + 0.45 * q) * dome, round);
            // A few show their layers.
            const bands = @sin((y + 0.12 * b + 0.5 * p * x) * (6 + 14 * j) + 0.8 * o) * smooth(0.86, 0.90, q);
            const top = under + half * (shape + 0.035 * b + 0.008 * bands - s.sunk * (0.6 + 0.9 * p)) + (0.00010 + 0.00025 * p) * g;
            const shows = smooth(0, 0.0015, top - out.height[i]);
            if (shows == 0) continue;

            const salt = (smooth(1.2, 2.2, f) - smooth(1.2, 2.2, -f)) * smooth(0.55, 0.95, p);
            var c = shade(material.ramp(id, &kinds), (0.92 + 0.46 * j) * (1 + 0.09 * g * (0.4 + p) + 0.45 * salt + 0.10 * bands + 0.09 * b));
            // A vein of quartz straight through one in fifteen.
            const vein = smooth(0.08, 0.03, @abs(x * @cos(std.math.tau * j) + y * @sin(std.math.tau * j) + 0.10 * b + 0.6 * (p - 0.5)));
            c = mix(c, .{ 0.42, 0.40, 0.36 }, 0.55 * vein * smooth(0.93, 0.94, @mod(q * 7, 1)) * smooth(-0.8, 0.6, o));
            c = mix(c, c * material.Color{ 1.15, 0.74, 0.44 }, 0.45 * smooth(0.6, 1.9, stain + 1.6 * (j - 0.7)));
            out.height[i] = top;
            out.color[i] = mix(out.color[i], c, shows);
            out.roughness[i] = material.lerp(out.roughness[i], 0.74 + 0.10 * p, shows);
        }
    }
}
