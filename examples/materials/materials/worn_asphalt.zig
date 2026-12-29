//! Asphalt of a mountain road, years old: chips of many stones, worn flat, that stand up from what binds them.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 3, 3 };

pub fn make(m: material.Maker) !material.Surface {
    const push = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 1, .octaves = 3 });
    const pull = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 2, .octaves = 3 });
    const by: material.Bend = .{ .x = try m.scale(push, 0.0014), .y = try m.scale(pull, 0.0014) };
    const large = try m.cells(.{ .size = .{ 0.013, 0.013 }, .seed = 3, .bend = by });
    const small = try m.cells(.{ .size = .{ 0.0065, 0.0065 }, .seed = 4, .bend = by });
    const patchy = try m.noise(.{ .size = .{ 0.35, 0.35 }, .seed = 5, .octaves = 5, .gain = 0.6 });
    const grain = try m.noise(.{ .size = .{ 0.003, 0.003 }, .seed = 6, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, large.inside, large.id, small.inside, small.id, patchy, grain) |*h, *c, *r, li, lid, si, sid, p, g| {
        // Three chips in five are large; small ones and grit fill in between.
        const chip = if (lid < 0.6) smooth(0.06, 0.24, li) else 0;
        const grit = smooth(0.05, 0.35, si) * (1 - chip) * (0.4 + 0.6 * sid);
        const id = if (chip > 0.5) lid / 0.6 else sid;
        h.* = 0.0016 * chip * (0.75 + 0.25 * @mod(lid * 9, 1)) + 0.0009 * grit + 0.0002 * g;
        const stone = material.ramp(@mod(id * 5, 1), &.{ .{ 0, .{ 0.075, 0.075, 0.076 } }, .{ 0.35, .{ 0.135, 0.132, 0.128 } }, .{ 0.7, .{ 0.215, 0.208, 0.196 } }, .{ 0.9, .{ 0.225, 0.190, 0.165 } }, .{ 1, .{ 0.36, 0.35, 0.33 } } });
        c.* = shade(mix(.{ 0.062, 0.060, 0.057 }, stone, @max(chip, 0.8 * grit)), 1 + 0.05 * p + 0.08 * g);
        r.* = 0.88 - 0.12 * chip + 0.02 * p;
    }
    return out;
}
