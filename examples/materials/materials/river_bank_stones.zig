//! The image of river_bank.zig's larger stones, each unrolled on a square of its own.

const material = @import("material");
const bank = @import("river_bank.zig");
const gravel = @import("river_gravel.zig");
const space = material.space;
const smooth = material.smooth;

pub const size = .{ 1, 1 };
pub const finish: material.Finish = .{ .specular = gravel.finish.specular };

pub fn make(m: material.Maker) !material.Surface {
    const out = try m.surface();
    const n: f32 = @floatFromInt(m.side);
    for (0..bank.count) |k| {
        const cell = bank.cell(@intCast(k));
        const body, const rock = bank.stone(@intCast(k));
        const solid: material.Solid = .init(body);
        const first = [2]usize{ @intFromFloat(cell[0] * n), @intFromFloat(cell[1] * n) };
        const side: usize = @intFromFloat(cell[2] * n);
        // Metres of the image to one of the stone, nearly: its slopes are read off the image.
        const larger = cell[2] / (3.54 * @sqrt(body.half[0] * body.half[1]));
        for (0..side) |y| for (0..side) |x| {
            const share = 2 / @as(f32, @floatFromInt(side));
            const way = material.unrolled((@as(f32, @floatFromInt(x)) + 0.5) * share - 1, (@as(f32, @floatFromInt(y)) + 0.5) * share - 1);
            const on = solid.at(way);
            const look = gravel.paint(rock, on, @intCast(k + 9000));
            const i = (first[1] + y) * m.side + first[0] + x;
            // Silt to where it lay in the ground, thin and in its pits above.
            const up = on[2] / body.half[2] + 0.35 * space.layers(on * space.splat(70), 41, 4);
            const lies = 0.55 * smooth(0.15, -0.35, up) + 0.10 * smooth(-0.2, 0.8, space.layers(on * space.splat(160), 42, 3));
            out.color[i] = material.mix(look.color, .{ 0.225, 0.186, 0.140 }, lies);
            out.roughness[i] = material.lerp(look.roughness, 0.93, lies);
            out.height[i] = larger * look.height;
        };
    }
    return out;
}
