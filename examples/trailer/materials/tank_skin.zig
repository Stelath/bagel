//! Painted sheets riveted in strips that run along the tank: rows of small rivets at uneven distances, hardly a seam between.

const std = @import("std");
const material = @import("material");
const white = @import("white_panel.zig");
const smooth = material.smooth;

/// Round the tank and along it: ten go round 2.048 m.
pub const size = .{ 1.2868, 1.2 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try white.painted(m, .{ 0.74, 0.67, 0.709 });
    for (out.height, out.color, out.roughness, 0..) |*h, *c, *r, i| {
        const at = m.place(i);
        const round = at[0] * size[0];
        const along = at[1] * size[1];
        for ([_]f32{ 0.302, 0.625, 0.95, 1.21 }) |seam| {
            const d = round - seam;
            const gap = smooth(0.0014, 0.0006, @abs(d));
            h.* += 0.0004 * smooth(-0.001, 0.001, d) * smooth(0.03, 0.005, d) - 0.0004 * gap;
            c.* = material.shade(c.*, 1 - 0.2 * gap);
        }
        for ([_]f32{ 0.612, 0.858, 0.939, 1.269 }) |row| rivet(h, c, r, round - row, along, 0.02, 0.7);
        for ([_]f32{ 1.104, 1.197 }) |row| rivet(h, c, r, round - row, along, 0.024, 1.3);
        // Two hoops across them.
        for ([_]f32{ 0.872, 0.467 }) |row| rivet(h, c, r, along - row, round, 0.0214467, 0.7);
    }
    return out;
}

fn rivet(h: *f32, c: *material.Color, r: *f32, off: f32, along: f32, apart: f32, large: f32) void {
    const d = std.math.hypot(off, @mod(along, apart) - 0.5 * apart) / large;
    const head = smooth(0.0048, 0.0016, d);
    h.* += 0.0017 * large * head;
    c.* = material.shade(c.*, 1 - 0.3 * smooth(0.0068, 0.005, d) * smooth(0.0036, 0.005, d));
    r.* -= 0.06 * head;
}
