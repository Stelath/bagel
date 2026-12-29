//! Shredded bark on a flower bed, dark with wet: strips of every size over each other, frayed at their ends, with fines between.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.6, 0.6 };
pub const finish: material.Finish = .{ .vary = 1.2, .specular = 0.45 };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.10, 0.10 }, .seed = 1, .octaves = 3 });
    const lumps = try m.noise(.{ .size = .{ 0.009, 0.009 }, .seed = 2, .octaves = 4, .gain = 0.6 });
    const grain = try m.noise(.{ .size = .{ 0.0016, 0.0016 }, .seed = 3, .octaves = 3, .gain = 0.7 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, lumps, grain) |*h, *c, *r, s, l, g| {
        h.* = 0.003 * s + 0.0016 * l + 0.0003 * g;
        c.* = shade(mix(.{ 0.005, 0.004, 0.0035 }, .{ 0.015, 0.010, 0.007 }, 0.4 + 0.25 * l), 1 + 0.2 * g);
        r.* = 0.75;
    }
    // Fines first, the long strips last.
    for ([_]f32{ 26000, 5200, 1300, 420 }, [_][2]f32{ .{ 0.009, 0.004 }, .{ 0.022, 0.0075 }, .{ 0.045, 0.013 }, .{ 0.075, 0.017 } }, 0..) |many, large, i|
        m.scatter(.{ .density = many, .size = large, .smallest = 0.35, .fine = 1.5, .seed = 20 + @as(u32, @intCast(i)) }, Strip{ .s = out, .bed = try m.blur(out.height, 0.006), .grain = grain });

    const open = try m.openness(out.height, 0.010);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.30 + 0.70 * smooth(0.35, 0.92, o));
    return out;
}

/// A strip torn along its fibres.
const Strip = struct {
    s: material.Surface,
    bed: material.Field,
    grain: material.Field,

    pub fn draw(t: Strip, at: material.Spot) void {
        const q = at.random;
        const g = t.grain[at.texel];
        // Bowed, narrower towards one end, and frayed there fibre by fibre.
        const off = (at.y + 0.35 * (at.x * at.x - 0.4) * (2 * q[0] - 1) + 0.05 * g) / (0.72 * (1 - 0.35 * at.x * (q[1] - 0.5)));
        const fibre = @sin(9 * off + 40 * q[2]) + 0.6 * @sin(23 * off + 6 * q[3] + 2 * at.x) + 0.5 * g;
        if (@abs(off) >= 1 or @abs(at.x) > 0.93 + 0.05 * fibre) return;
        const thick = 0.22 * at.half[1];
        const h = t.bed[at.texel] + thick * (1.2 + 0.5 * (1 - off * off) + 0.13 * fibre) + at.half[1] * (0.35 * (q[1] - 0.4) * at.x + 0.30 * (q[2] - 0.5) * off);
        if (h <= t.s.height[at.texel]) return;
        t.s.height[at.texel] = h;
        const tone = material.ramp(q[3], &.{ .{ 0, .{ 0.007, 0.0055, 0.0045 } }, .{ 0.6, .{ 0.020, 0.013, 0.009 } }, .{ 0.92, .{ 0.050, 0.031, 0.020 } }, .{ 1, .{ 0.170, 0.110, 0.066 } } });
        t.s.color[at.texel] = shade(tone, 1 + 0.16 * fibre + 0.10 * g);
        t.s.roughness[at.texel] = 0.62 + 0.2 * q[0];
    }
};
