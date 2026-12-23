//! Four oak leaves, two by two, from summer to the forest floor: green, yellowing, orange, brown.

const material = @import("material");
const leaf = @import("leaf.zig");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.24, 0.24 };

pub fn make(m: material.Maker) !material.Surface {
    const mottle = try m.noise(.{ .size = .{ 0.02, 0.02 }, .seed = 1, .octaves = 4 });
    const net = try m.cells(.{ .size = .{ 0.0022, 0.0022 }, .seed = 2 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field(), .opacity = try m.field() };
    const side = m.grid.side;
    for (out.height, out.color, out.roughness, out.opacity.?, mottle, net.edge, 0..) |*h, *c, *r, *there, k, fine, i| {
        const x = 2 * (@as(f32, @floatFromInt(i % side)) + 0.5) / @as(f32, @floatFromInt(side));
        const y = 2 * (@as(f32, @floatFromInt(i / side)) + 0.5) / @as(f32, @floatFromInt(side));
        const kind = @as(usize, @intFromFloat(x)) + 2 * @as(usize, @intFromFloat(y));
        const s = leaf.at(1 - (y - @floor(y)), 2 * (x - @floor(x)) - 1);
        there.* = smooth(-0.02, 0.02, s.edge);
        const colours = [4][2]material.Color{
            .{ .{ 0.060, 0.125, 0.018 }, .{ 0.110, 0.165, 0.028 } },
            .{ .{ 0.190, 0.200, 0.026 }, .{ 0.330, 0.240, 0.035 } },
            .{ .{ 0.360, 0.150, 0.030 }, .{ 0.250, 0.085, 0.022 } },
            .{ .{ 0.180, 0.095, 0.042 }, .{ 0.105, 0.058, 0.030 } },
        };
        var tone = mix(colours[kind][0], colours[kind][1], smooth(-1, 1.5, k));
        // It dries from its edge inwards, and stays green longest along its veins.
        if (kind > 0) tone = mix(tone, .{ 0.13, 0.06, 0.025 }, smooth(0.10, 0, s.edge + 0.03 * k) * 0.8);
        tone = shade(tone, 0.88 + 0.12 * smooth(0, 0.25, fine));
        c.* = mix(tone, shade(tone, 1.45) + material.Color{ 0.02, 0.02, 0.004 }, 0.7 * s.rib + 0.4 * s.veins);
        h.* = 0.0004 * s.rib + 0.00025 * s.veins + 0.0002 * k - 0.00008 * smooth(0.25, 0, fine);
        r.* = if (kind == 0) 0.42 else if (kind == 3) 0.75 else 0.55;
    }
    return out;
}
