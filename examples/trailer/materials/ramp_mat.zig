//! The skin of a motocross ramp, unrolled: black sheet slit and drawn out so that every strand leans, with earth ridden into
//! it, a white line down it, seams where the sheets end, runs from its lip and chips that lie about.

const material = @import("material");
const smooth = material.smooth;
const lerp = material.lerp;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 9, 17 };

/// Holes across and up the tile; `raised` in assets/lot.py draws the same.
const holes = [2]f32{ 108, 468 };
const deep = 0.008;
/// The line's edges from the left, and how far up the sheets end.
const line = [2]f32{ 3.075, 4.034 };
const seams = [_]f32{ 0.40, 5.34, 6.98, 11.97 };

pub fn make(m: material.Maker) !material.Surface {
    return lay(m, true);
}

/// `strands` for a flat mesh; one that has them in its shape needs only what lies on them.
pub fn lay(m: material.Maker, strands: bool) !material.Surface {
    const big = try m.noise(.{ .size = .{ 1.5, 2.6 }, .seed = 1, .octaves = 4, .gain = 0.6 });
    const ridden = try m.noise(.{ .size = .{ 0.16, 2.4 }, .seed = 2, .octaves = 3, .gain = 0.6 });
    const spots = try m.noise(.{ .size = .{ 0.09, 0.12 }, .seed = 3, .octaves = 4, .gain = 0.7 });
    const grain = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 4, .octaves = 2, .gain = 0.8 });
    const source = try m.noise(.{ .size = .{ 0.05, 0.10 }, .seed = 5, .octaves = 2 });
    for (source, 0..) |*s, i| {
        const up = m.place(i)[1] * size[1];
        s.* = if (up > size[1] - 0.9) smooth(1.2, 2.2, s.*) else 0;
    }
    const runs = try m.drip(source, 1.1);
    const out = try m.surface();
    for (out.height, out.color, out.roughness, 0..) |*h, *c, *r, i| {
        const right, const up = m.place(i);
        const x = right * size[0];
        const y = up * size[1];
        // Where in its hole a texel lies, 0 at the foot and 1 at the head along either way of the strands.
        const p = up * holes[1] + right * holes[0];
        const q = up * holes[1] - right * holes[0];
        const along = p - @floor(p);
        const across = q - @floor(q);
        // Widest where two strands meet and thin between, as sheet is when it is drawn out: rows of scales over black slits.
        const rise = @max(along, across) + 0.5 * (@min(along, across) - 0.5);
        const crest = smooth(0.60, 0.90, rise);
        const pit = smooth(0.62, 0.45, rise);
        var dust = 0.46 + 0.09 * big[i] + 0.05 * ridden[i] + 0.05 * spots[i] + 0.05 * grain[i] + 0.30 * crest + 0.5 * runs[i];
        var bare: material.Color = mix(.{ 0.022, 0.021, 0.021 }, .{ 0.052, 0.054, 0.060 }, crest * smooth(-0.6, 1.2, spots[i]));
        const painted = smooth(line[0] - 0.003, line[0] + 0.003, x) * smooth(line[1] + 0.003, line[1] - 0.003, x) * (1 - 0.35 * smooth(1.7, 2.6, spots[i] + 0.4 * grain[i]));
        // Boots and tyres go up the line's middle.
        const middle = smooth(0.34, 0.05, @abs(x - (line[0] + line[1]) / 2));
        const stain = smooth(0.4, 3.2, 0.5 * spots[i] + 0.9 * ridden[i] + 1.2 * middle);
        // Tyres carry dust onto the foot; up the ramp it thins out.
        const foot = smooth(5.2, 2.2, y);
        const ridden_in: material.Color = if (strands) .{ 1, 1, 1 } else mix(.{ 0.29, 0.57, 1.22 }, .{ 0.58, 0.94, 1.38 }, foot);
        bare = mix(bare, .{ 0.46, 0.456, 0.42 }, painted);
        dust = lerp(dust, 0.04 + 0.45 * stain + 0.02 * grain[i], painted);
        c.* = mix(bare, .{ 0.094, 0.076, 0.082 }, smooth(0, 1, dust) * 0.62);
        c.* *= mix(ridden_in, .{ 1, 1, 1 }, painted);
        // Nothing lights the bottom of a hole, which strands in the shape shade in part themselves; the paint has filled those of the line.
        c.* = shade(c.*, 1 - lerp(@as(f32, if (strands) 0.90 else 0.92) * pit, 0.5 * smooth(0.16, 0.06, rise), painted));
        h.* = if (strands) deep * lerp(smooth(0.30, 0.80, rise), 0.7 + 0.3 * crest, 0.8 * painted) else 0;
        h.* += 0.0002 * grain[i];
        r.* = lerp(0.62, 0.92, smooth(0.1, 0.8, dust));
        for (seams) |s| {
            const off = y - s;
            const gap = smooth(0.007, 0.004, @abs(off));
            // Earth lies along the upper sheet's edge, most at the foot.
            const wide: f32 = if (s < 1) 0.030 else 0.008;
            const lip = smooth(1.36 * wide, 0.82 * wide, @abs(off - wide) + 0.004 * grain[i]) * smooth(-2.2, -0.4, spots[i] + 0.7 * big[i]);
            c.* = shade(mix(c.*, if (s < 1) .{ 0.40, 0.21, 0.12 } else .{ 0.20, 0.125, 0.09 }, 0.88 * lip), 1 - 0.93 * gap);
            h.* += 0.004 * lip;
        }
        // The two sheets of the line meet in its middle.
        const joint = smooth(0.005, 0.002, @abs(x - (line[0] + line[1]) / 2 + 0.02));
        c.* = shade(c.*, 1 - 0.35 * joint);
    }
    m.scatter(.{ .density = 16, .size = .{ 0.018, 0.012 }, .smallest = 0.25, .fine = 2.5, .seed = 9 }, Chip{ .s = out });
    return out;
}

/// A flake of paint or a crumb of stone.
const Chip = struct {
    s: material.Surface,
    pub fn draw(c: Chip, spot: material.Spot) void {
        const edge = 1 - @sqrt(spot.x * spot.x + spot.y * spot.y) + 0.25 * (spot.random[1] - 0.5);
        if (edge < 0.1) return;
        c.s.color[spot.texel] = shade(mix(.{ 0.72, 0.70, 0.64 }, .{ 0.40, 0.27, 0.17 }, smooth(0.45, 0.7, spot.random[0])), 0.6 + 0.5 * spot.random[2]);
        c.s.height[spot.texel] += 0.003;
        c.s.roughness[spot.texel] = 0.7;
    }
};
