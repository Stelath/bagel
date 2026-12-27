//! A length sawn from a trunk, for a pile beside a path: `-Dage` for a thin or a thick one.

const std = @import("std");
const plant = @import("plant");
const broken = @import("broken.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .cell = 0.007, .ridge = .{ 0.02, 0.09 }, .deep = 0.003, .plate = .{ 0.02, 0.03 }, .lift = 0.003, .furrow = .{ 0.07, 0.06, 0.05 }, .side = .{ 0.33, 0.31, 0.28 }, .crest = .{ 0.48, 0.46, 0.43 }, .algae = 0.1, .lichen = 0.5 }),
    .heart = broken.Heart,
};

pub fn make(p: *plant.Plant) !void {
    try sawn(p);
}

pub fn sawn(p: *plant.Plant) !void {
    const r = 0.15 * p.age;
    const long = p.between(1.1, 1.4);
    var trunk = try p.grow(.{ .at = .{ -0.5 * long, 0.8 * r, 0 }, .way = .{ 1, 0, 0 }, .long = long, .thick = .{ r, 0.93 * r }, .wander = 0.02, .pull = .{ 0, 0, 0 }, .steps = 6, .gnarl = 0.04 });
    trunk.open = true;
    try p.wood("bark", trunk);
    try broken.end(p, trunk, 0, 0.004);
    try broken.end(p, trunk, 1, 0.004);
}

/// Splits what is drawn down its length: all that stood above the split lies in it, bare wood.
pub fn split(p: *plant.Plant) !void {
    const Face = struct {
        high: f32,
        phase: f32,

        fn at(f: @This(), x: f32, z: f32) f32 {
            // It follows the fibres, which run along x.
            return f.high + 0.012 * @sin(3 * x + f.phase) + 0.003 * @sin(70 * z + 2 * @sin(5 * x + f.phase)) + 0.0015 * @sin(190 * z + 3 * @sin(4 * x));
        }
    };
    const m = &p.mesh;
    var top: f32 = 0;
    for (m.positions.items) |q| top = @max(top, q[1]);
    const face: Face = .{ .high = top * p.between(0.4, 0.62), .phase = p.between(0, std.math.tau) };
    var bare: std.ArrayList([3]u32) = .empty;
    for (m.parts.items) |*part| {
        var kept: usize = 0;
        for (part.triangles.items) |t| {
            const above = for (t) |k| {
                const q = m.positions.items[k];
                if (q[1] < face.at(q[0], q[2])) break false;
            } else true;
            if (above) try bare.append(p.gpa, t) else {
                part.triangles.items[kept] = t;
                kept += 1;
            }
        }
        part.triangles.shrinkRetainingCapacity(kept);
    }
    for (m.positions.items) |*q| q[1] = @min(q[1], face.at(q[0], q[2]));
    for (bare.items) |t| {
        var flat: [3]u32 = undefined;
        for (t, &flat) |k, *v| {
            const x, const y, const z = m.positions.items[k];
            const e = 0.002;
            const n: plant.V = .{ face.at(x - e, z) - face.at(x + e, z), 2 * e, face.at(x, z - e) - face.at(x, z + e) };
            v.* = try m.vertex(.{ x, y, z }, n, .{ z / broken.Heart.size[0], x / broken.Heart.size[1] });
        }
        try m.triangle("heart", flat);
    }
}
