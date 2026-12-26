//! The trail's ground as a mesh, for `bagel.makePlant`: the wood's floor and, coming up through it, the trodden earth. What
//! grows and lies on it is in land.zig.

const plant = @import("plant");
const trail = @import("trail.zig");

/// build.zig gives `floor` and `path` theirs.
pub const materials = .{};

pub fn make(p: *plant.Plant) !void {
    try sheet(p, "floor", 240, trail.wide, 1.2, trail.height);
    try sheet(p, "path", 48, 1.2, 1, trail.trodden);
}

/// `across` cells from side to side, `wide` metres to either side of the trail, with an image every `tile` metres.
fn sheet(p: *plant.Plant, name: []const u8, across: u32, wide: f32, tile: f32, comptime height: fn (f32, f32) f32) !void {
    const down = 1250;
    const first: u32 = @intCast(p.mesh.positions.items.len);
    for (0..down + 1) |j| for (0..across + 1) |i| {
        const z = trail.begin + (trail.end - trail.begin) * @as(f32, @floatFromInt(j)) / down;
        // Finest in the middle, where one looks down on it.
        const a = 2 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(across)) - 1;
        const x = trail.aside(z) + wide * a * (0.07 + 0.93 * a * a);
        const e = 0.02;
        const n: plant.V = .{ height(x - e, z) - height(x + e, z), 2 * e, height(x, z - e) - height(x, z + e) };
        _ = try p.mesh.vertex(.{ x, height(x, z), z }, n, .{ x / tile, z / tile });
    };
    for (0..down) |j| for (0..across) |i| try p.mesh.cell(name, first, across, @intCast(i), @intCast(j));
}
