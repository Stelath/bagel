const plant = @import("plant");

pub const materials = .{ .rock = @import("lichen_rock.zig") };

pub fn make(p: *plant.Plant) !void {
    const first = p.mesh.positions.items.len;
    try p.mesh.boulder("rock", .init(p.random, .{ p.between(0.9, 1.5), p.between(0.7, 1), p.between(0.9, 1.3) }), 96, @import("lichen_rock.zig").size);
    for (p.mesh.positions.items[first..]) |*q| q[1] += 0.25;
}
