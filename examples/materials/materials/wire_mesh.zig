//! Woven steel wire with holes between: bare metal, dull where dirt has gathered at the crossings.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.4, 0.4 };

/// Metres from wire to wire, and half a wire's thickness.
const pitch = 0.025;
const radius = 0.0028;

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 1, .octaves = 3 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field(), .metal = try m.field(), .opacity = try m.field() };
    const side = m.grid.side;
    for (0..side * side) |i| {
        const x = (@as(f32, @floatFromInt(i % side)) + 0.5) / @as(f32, @floatFromInt(side)) * size[0] / pitch;
        const y = (@as(f32, @floatFromInt(i / side)) + 0.5) / @as(f32, @floatFromInt(side)) * size[1] / pitch;
        // Each wire goes over one and under the next.
        const down = wire(x, y);
        const across = wire(y, x + 1);
        const h = @max(down, across);
        const dirt = smooth(0.35, 0.1, @max(@abs(x - @round(x - 0.5) - 0.5), @abs(y - @round(y - 0.5) - 0.5))) * smooth(-1, 1, grain[i]);
        out.opacity.?[i] = if (h > -1) 1 else 0;
        out.height[i] = @max(h, -radius);
        out.color[i] = material.mix(.{ 0.56, 0.55, 0.53 }, .{ 0.09, 0.06, 0.04 }, dirt);
        out.metal.?[i] = 1 - dirt;
        out.roughness[i] = material.lerp(0.32 + 0.04 * grain[i], 0.9, dirt);
    }
    return out;
}

/// The height of the wire that runs along `t`, both in wires from the corner; -1 where there is none.
fn wire(s: f32, t: f32) f32 {
    const n = @floor(s);
    const off = (s - n - 0.5) * pitch / radius;
    if (@abs(off) > 1) return -1;
    return radius * (@sqrt(1 - off * off) + 0.9 * @cos(std.math.pi * (t - 0.5 + n)));
}
