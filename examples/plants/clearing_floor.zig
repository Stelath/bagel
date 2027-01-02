const plant = @import("plant");
const ground = @import("clearing_ground.zig");

pub const materials = .{};

pub fn make(p: *plant.Plant) !void {
    if (p.age == 0) return sheet(p, .{ -ground.wide, -ground.wide }, 2 * ground.wide, 256, under);
    const i: u32 = @intFromFloat(p.age - 1);
    const from = -0.5 * ground.side * @as(f32, ground.across);
    try sheet(p, .{ from + ground.side * @as(f32, @floatFromInt(i % ground.across)), from + ground.side * @as(f32, @floatFromInt(i / ground.across)) }, ground.side, 160, ground.height);
}

fn under(x: f32, z: f32) f32 {
    const edge = 0.5 * ground.side * @as(f32, ground.across);
    return ground.height(x, z) - 0.2 * ground.smooth(edge, edge - 0.5, @max(@abs(x), @abs(z)));
}

fn sheet(p: *plant.Plant, at: [2]f32, side: f32, cells: u32, comptime height: fn (f32, f32) f32) !void {
    const tile = 2;
    for (0..cells + 1) |j| for (0..cells + 1) |i| {
        const x = at[0] + side * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(cells));
        const z = at[1] + side - side * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(cells));
        const e = 0.02;
        const n: plant.V = .{ height(x - e, z) - height(x + e, z), 2 * e, height(x, z - e) - height(x, z + e) };
        _ = try p.mesh.vertex(.{ x, height(x, z), z }, n, .{ x / tile, z / tile });
    };
    for (0..cells) |j| for (0..cells) |i| try p.mesh.cell("floor", 0, cells, @intCast(i), @intCast(j));
}
