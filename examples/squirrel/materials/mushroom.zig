//! The flesh of the wood's mushrooms side by side, each from the middle of its cap at the bottom to its rim at the top:
//! `Flesh` says which is where.

const material = @import("material");
const mix = material.mix;
const smooth = material.smooth;

pub const size = .{ 0.07, 0.02 };
/// The light soaks into the thinnest the most; `lets` says how much of this each has.
pub const finish: material.Finish = .{ .skin = .{ 0.75, 0.66, 0.52 }, .skin_depth = 0.02, .coat_roughness = 0.4 };

pub const Flesh = enum {
    bonnet,
    bonnet_gill,
    bonnet_stem,
    bun,
    bun_stem,
    fly,
    pale,

    /// The middle of its column on the image.
    pub fn column(f: Flesh) f32 {
        return (@as(f32, @floatFromInt(@backingInt(f))) + 0.5) / 7;
    }
};
const Look = struct { middle: material.Color, rim: material.Color, lets: f32, rough: f32 };
const looks = [_]Look{
    .{ .middle = .{ 0.34, 0.235, 0.150 }, .rim = .{ 0.62, 0.54, 0.43 }, .lets = 1, .rough = 0.35 },
    .{ .middle = .{ 0.62, 0.55, 0.46 }, .rim = .{ 0.62, 0.55, 0.46 }, .lets = 0.95, .rough = 0.6 },
    .{ .middle = .{ 0.42, 0.33, 0.25 }, .rim = .{ 0.42, 0.33, 0.25 }, .lets = 0.5, .rough = 0.4 },
    .{ .middle = .{ 0.420, 0.285, 0.170 }, .rim = .{ 0.560, 0.450, 0.320 }, .lets = 0.25, .rough = 0.38 },
    .{ .middle = .{ 0.52, 0.42, 0.29 }, .rim = .{ 0.52, 0.42, 0.29 }, .lets = 0.12, .rough = 0.7 },
    .{ .middle = .{ 0.60, 0.030, 0.012 }, .rim = .{ 0.66, 0.085, 0.018 }, .lets = 0.17, .rough = 0.24 },
    .{ .middle = .{ 0.74, 0.69, 0.57 }, .rim = .{ 0.74, 0.69, 0.57 }, .lets = 0.3, .rough = 0.65 },
};

pub fn make(m: material.Maker) !material.Surface {
    const mottle = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 1, .octaves = 4, .gain = 0.6 });
    var out = try m.surface();
    out.finish = try m.field();
    for (out.height, out.color, out.roughness, out.finish.?, mottle, 0..) |*h, *c, *r, *lets, n, i| {
        const x, const up = m.place(i);
        const look = looks[@min(@as(usize, @intFromFloat(7 * x)), 6)];
        h.* = 0.00006 * n;
        c.* = material.shade(mix(look.middle, look.rim, smooth(0.1, 1, up)), 0.97 + 0.08 * n);
        r.* = look.rough;
        lets.* = look.lets;
    }
    return out;
}
