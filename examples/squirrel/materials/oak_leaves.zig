//! Four oak leaves side by side, from summer to the forest floor: green, yellowing, orange, brown; under each its paler
//! underside. Their meshes have a leaf's outline.

const material = @import("material");
const leaf = @import("leaf.zig");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.48, 0.24 };
/// Yellower than it bounces off them; dead ones let less than half as much.
pub const finish: material.Finish = .{ .through = .{ 1.55, 1.2, 0.45 } };

pub fn make(m: material.Maker) !material.Surface {
    const mottle = try m.noise(.{ .size = .{ 0.02, 0.02 }, .seed = 1, .octaves = 4 });
    const spots = try m.cells(.{ .size = .{ 0.009, 0.009 }, .seed = 3 });
    const net = try m.cells(.{ .size = .{ 0.0022, 0.0022 }, .seed = 2 });
    var out = try m.surface();
    out.finish = try m.field();
    for (out.height, out.color, out.roughness, out.finish.?, mottle, net.inside, spots.inside, spots.id, 0..) |*h, *c, *r, *live, k, fine, spot, id, i| {
        const right, const up = m.place(i);
        const x = 4 * right;
        const y = 2 * up;
        const kind: usize = @intFromFloat(x);
        const under = y < 1;
        const s = leaf.at(y - @floor(y), 2 * (x - @floor(x)) - 1);
        live.* = if (kind < 2) 1 else 0.45;
        const colours = [4][2]material.Color{
            .{ .{ 0.058, 0.095, 0.014 }, .{ 0.120, 0.142, 0.022 } },
            .{ .{ 0.190, 0.200, 0.026 }, .{ 0.330, 0.240, 0.035 } },
            .{ .{ 0.430, 0.155, 0.028 }, .{ 0.250, 0.085, 0.022 } },
            .{ .{ 0.180, 0.095, 0.042 }, .{ 0.105, 0.058, 0.030 } },
        };
        var tone = mix(colours[kind][0], colours[kind][1], smooth(-1, 1.5, k));
        // It dries from its edge inwards, and stays green longest along its veins.
        if (kind > 0) tone = mix(tone, .{ 0.13, 0.06, 0.025 }, smooth(0.10, 0, s.edge + 0.03 * k) * 0.8);
        tone = shade(tone, 0.88 + 0.12 * smooth(0, 0.25, fine));
        if (under) tone = mix(shade(tone, 1.15), @splat(0.9 * @reduce(.Add, tone) / 3 + 0.05), if (kind == 0) 0.35 else 0.6);
        if (kind > 0) tone = mix(tone, .{ 0.018, 0.012, 0.009 }, 0.85 * smooth(0.86, 0.90, id) * smooth(0.45, 0.65, spot + 0.05 * k));
        c.* = mix(tone, shade(tone, 1.45) + material.Color{ 0.02, 0.02, 0.004 }, 0.7 * s.rib + 0.4 * s.veins);
        // Sunk above, raised below.
        const raised: f32 = if (under) 1 else -0.6;
        h.* = raised * (0.0004 * s.rib + 0.00025 * s.veins) + 0.0002 * k - 0.00008 * smooth(0.25, 0, fine);
        r.* = if (under) 0.85 else if (kind == 0) 0.5 else 0.7;
    }
    return out;
}
