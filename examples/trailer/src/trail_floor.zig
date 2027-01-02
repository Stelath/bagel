const plant = @import("plant");
const trail = @import("trail.zig");

pub const materials = .{};

pub fn make(p: *plant.Plant) !void {
    if (p.age == 0) return sheet(p, "floor", 240, 600, .{ trail.begin, trail.end }, trail.wide, 0.07, under);
    const from = trail.begin - trail.stretch * (p.age - 1);
    const reach = .{ from, from - trail.stretch };
    try sheet(p, "floor", 160, 128, reach, near, 0.4, trail.height);
    try sheet(p, "path", 72, 128, reach, 1.8, 0.4, trail.trodden);
}

const near = 3.6;

fn under(x: f32, z: f32) f32 {
    return trail.height(x, z) - 0.15 * trail.smooth(near, near - 0.5, trail.off(x, z));
}

fn sheet(p: *plant.Plant, name: []const u8, across: u32, down: u32, reach: [2]f32, wide: f32, fine: f32, comptime height: fn (f32, f32) f32) !void {
    const tile = 2;
    const first: u32 = @intCast(p.mesh.positions.items.len);
    for (0..down + 1) |j| for (0..across + 1) |i| {
        const z = reach[0] + (reach[1] - reach[0]) * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(down));
        const a = 2 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(across)) - 1;
        const x = trail.aside(z) + wide * a * (fine + (1 - fine) * a * a);
        const e = 0.02;
        const n: plant.V = .{ height(x - e, z) - height(x + e, z), 2 * e, height(x, z - e) - height(x, z + e) };
        _ = try p.mesh.vertex(.{ x, height(x, z), z }, n, .{ x / tile, z / tile });
    };
    for (0..down) |j| for (0..across) |i| try p.mesh.cell(name, first, across, @intCast(i), @intCast(j));
}
