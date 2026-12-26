//! A stone in a wet wood, under its moss.

const plant = @import("plant");
const material = @import("material");
const moss = @import("moss.zig");

pub const materials = .{ .rock = @import("lichen_rock.zig"), .cushion = moss.Cushion, .shoot = plant.Leaf(moss.shoot) };

pub fn make(p: *plant.Plant) !void {
    const stone: material.Boulder = .init(p.random, .{ p.between(0.35, 0.55), p.between(0.28, 0.4), p.between(0.35, 0.5) });
    try p.mesh.boulder("rock", stone, 48, @import("lichen_rock.zig").size);
    const first = p.mesh.positions.items.len;
    try p.mesh.boulder("cushion", stone, 96, moss.Cushion.size);
    try moss.grow(p, first, .{});
}
