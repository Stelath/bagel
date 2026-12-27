//! Painted sheets riveted in strips that run along the tank: a seam with a row of small rivets beside it, plain sheet, and again.

const std = @import("std");
const material = @import("material");
const white = @import("white_panel.zig");
const smooth = material.smooth;

/// Round the tank and along it: twenty go round 2.048 m.
pub const size = .{ 0.6434, 1.2 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try white.painted(m, .{ 0.74, 0.745, 0.735 });
    const tone = try m.noise(.{ .size = .{ 0.11, 1.2 }, .seed = 7 });
    for (out.height, out.color, out.roughness, tone, 0..) |*h, *c, *r, t, i| {
        const at = m.place(i);
        const round = at[0] * size[0];
        const along = at[1] * size[1];
        c.* = material.shade(c.*, 1 + 0.015 * t);
        // Seams as steps between two sheets, the wider ones with rivets.
        for ([_]f32{ 0.04, 0.2, 0.36, 0.5 }) |seam| {
            const d = round - seam;
            const gap = smooth(0.0016, 0.0007, @abs(d));
            h.* += 0.0012 * smooth(-0.001, 0.001, d) * smooth(0.09, 0.03, d) - 0.0008 * gap;
            c.* = material.shade(c.*, 1 - 0.55 * gap);
        }
        for ([_]f32{ 0.21, 0.51, 0.575 }) |row| rivet(h, c, r, round - row, along, 0.02);
        // One hoop across them.
        rivet(h, c, r, along - 0.3, round, 0.0214467);
    }
    return out;
}

fn rivet(h: *f32, c: *material.Color, r: *f32, off: f32, along: f32, apart: f32) void {
    const d = std.math.hypot(off, @mod(along, apart) - 0.5 * apart);
    const head = smooth(0.0048, 0.0016, d);
    h.* += 0.0017 * head;
    c.* = material.shade(c.*, 1 - 0.3 * smooth(0.0068, 0.005, d) * smooth(0.0036, 0.005, d));
    r.* -= 0.06 * head;
}
