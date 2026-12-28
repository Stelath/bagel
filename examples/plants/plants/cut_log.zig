//! A length sawn from a trunk, for a pile beside a path: `-Dage` for a thin or a thick one, `-Dwilt` for how much snow
//! lies on it.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const broken = @import("broken.zig");
const moss = @import("moss.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .cell = 0.007, .ridge = .{ 0.02, 0.09 }, .deep = 0.003, .plate = .{ 0.02, 0.03 }, .lift = 0.003, .furrow = .{ 0.04, 0.036, 0.031 }, .side = .{ 0.13, 0.122, 0.11 }, .crest = .{ 0.225, 0.215, 0.2 }, .algae = 0.1, .lichen = 0.5 }),
    .heart = broken.Heart,
    .snow = struct {
        pub const size = .{ 0.3, 0.3 };
        pub const cell = 0.01;

        pub fn make(m: material.Maker) !material.Surface {
            const grain = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 1, .octaves = 4 });
            const out = try m.surface();
            for (out.height, out.color, out.roughness, grain) |*h, *c, *r, g| {
                h.* = 0.0012 * g;
                c.* = material.shade(.{ 0.62, 0.65, 0.68 }, 1 + 0.12 * g);
                r.* = 0.8;
            }
            return out;
        }
    },
};

pub fn make(p: *plant.Plant) !void {
    const trunk = try sawn(p);
    if (p.wilt == 0) return;
    const first = p.mesh.positions.items.len;
    try p.wood("snow", trunk);
    _ = moss.swell(p, first, snow(p));
}

fn snow(p: *const plant.Plant) moss.Where {
    return .{ .wet = p.wilt - 1, .thick = 0.014, .under = 0.006 };
}

pub fn sawn(p: *plant.Plant) !plant.Axis {
    const r = 0.15 * p.age;
    const long = p.between(1.1, 1.4);
    var trunk = try p.grow(.{ .at = .{ -0.5 * long, 0.8 * r, 0 }, .way = .{ 1, 0, 0 }, .long = long, .thick = .{ r, 0.93 * r }, .wander = 0.02, .pull = .{ 0, 0, 0 }, .steps = 6, .gnarl = 0.04 });
    trunk.open = true;
    try p.wood("bark", trunk);
    try broken.end(p, trunk, 0, 0.004);
    try broken.end(p, trunk, 1, 0.004);
    return trunk;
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

        fn lay(f: @This(), mesh: *material.Mesh, name: []const u8, triangles: []const [3]u32) !void {
            for (triangles) |t| {
                var flat: [3]u32 = undefined;
                for (t, &flat) |k, *v| {
                    const x, const y, const z = mesh.positions.items[k];
                    const e = 0.002;
                    const n: plant.V = .{ f.at(x - e, z) - f.at(x + e, z), 2 * e, f.at(x, z - e) - f.at(x, z + e) };
                    v.* = try mesh.vertex(.{ x, y, z }, n, .{ z / broken.Heart.size[0], x / broken.Heart.size[1] });
                }
                try mesh.triangle(name, flat);
            }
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
    try face.lay(m, "heart", bare.items);
    if (p.wilt == 0) return;
    const first = m.positions.items.len;
    try face.lay(m, "snow", bare.items);
    _ = moss.swell(p, first, snow(p));
}
