//! One leaflet of a fern: a row of small round lobes down either side of its rib.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.02, 0.06 };

pub fn make(m: material.Maker) !material.Surface {
    const mottle = try m.noise(.{ .size = .{ 0.006, 0.01 }, .seed = 1, .octaves = 4 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field(), .opacity = try m.field() };
    const side: f32 = @floatFromInt(m.grid.side);
    for (out.height, out.color, out.roughness, out.opacity.?, mottle, 0..) |*h, *c, *r, *there, k, i| {
        const x = @abs(2 * (@as(f32, @floatFromInt(i % m.grid.side)) + 0.5) / side - 1);
        const up = 1 - (@as(f32, @floatFromInt(i / m.grid.side)) + 0.5) / side;
        const lobe = @sqrt(@abs(@sin(std.math.pi * (11 * up - 0.7 * x))));
        const width = 0.95 * std.math.pow(f32, @max(1 - up, 0), 0.6);
        const edge = @max(width * (0.35 + 0.65 * lobe) - x, 0.05 * (1 - up) - x);
        there.* = smooth(-0.03, 0.03, edge);
        const rib = smooth(0.08, 0.02, x);
        h.* = 0.0003 * lobe * width - 0.0002 * rib;
        c.* = material.shade(material.mix(.{ 0.055, 0.120, 0.016 }, .{ 0.100, 0.160, 0.026 }, rib + 0.2 * k), 1 + 0.08 * k);
        r.* = 0.55;
    }
    return out;
}
