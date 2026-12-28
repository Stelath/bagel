//! What stands still behind the two trees of gale.zig, in metres from the eye's foot, z towards the viewer: at `age` 1 the lawn's
//! sod, at 2 the hill, at 3 the house, at 4 the paths and walls.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const hills = @import("gale_hill.zig");
const hill = hills.hill;
const wood_from = hills.wood_from;
const wood_to = hills.wood_to;
const V = plant.V;
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const materials = .{
    .lawn = Lawn,
    .meadow = Plain(.{ 0.15, 0.19, 0.085 }, 0.08, 12),
    .wood = Plain(.{ 0.018, 0.032, 0.026 }, 0.5, 5),
    .white = Plain(.{ 0.74, 0.74, 0.74 }, 0.03, 0.4),
    .front = Plain(.{ 0.33, 0.355, 0.45 }, 0.03, 0.4),
    .ochre = Plain(.{ 0.6, 0.36, 0.17 }, 0.05, 0.4),
    .dark = Plain(.{ 0.05, 0.055, 0.065 }, 0.1, 0.4),
    .stone = Plain(.{ 0.2, 0.19, 0.16 }, 0.35, 0.3),
    .asphalt = Plain(.{ 0.42, 0.41, 0.41 }, 0.12, 0.3),
    .roof = Tiled(.{ 0.115, 0.065, 0.065 }),
    .slate = Tiled(.{ 0.15, 0.155, 0.18 }),
};

pub fn make(p: *plant.Plant) !void {
    switch (@as(u32, @intFromFloat(p.age))) {
        1 => {
            // As ground.zig's: in sods, for the indirect light sees a mesh as a few blocks.
            try flat(p, "lawn", .{ -3.2, 0, 3.2 }, .{ 6.4, 0, 0 }, .{ 0, 0, -6.4 });
            try p.mesh.lathe("lawn", &.{ .{ 3.2, -0.6 }, .{ 3.2, -0.01 } }, 4, .{ 16, 0.4 });
        },
        2 => {
            try slope(p, "meadow", 90, wood_from, 90, 60);
            try slope(p, "wood", wood_from, wood_to, 60, 60);
        },
        3 => try house(p),
        else => {
            try box(p, "asphalt", .{ -40, -0.2, -33.3 }, .{ -0.4, 0.02, -31 });
            try box(p, "asphalt", .{ -60, -0.2, -56 }, .{ 40, 0.02, -46 });
            try box(p, "stone", .{ 2, -0.1, -57.4 }, .{ 11.6, 1.08, -57 });
            try box(p, "dark", .{ 13.4, -0.1, -57.2 }, .{ 30, 1.66, -57 });
            try box(p, "stone", .{ 8, -0.1, -63.5 }, .{ 11, 1.9, -62.5 });
        },
    }
}

/// Its long side is square to the view: a white gable to the left of a front under the roof, an annex behind.
fn house(p: *plant.Plant) !void {
    const left = 14.4;
    const right = 32;
    try box(p, "white", .{ left, 1.9, -74 }, .{ left + 0.5, 5.1, -60 });
    try box(p, "front", .{ left + 0.35, 1.9, -61 }, .{ right, 5.1, -60.01 });
    try box(p, "white", .{ left - 0.05, 1.9, -60.6 }, .{ right, 2.16, -59.95 });
    try box(p, "white", .{ left, 0, -60.6 }, .{ left + 0.5, 2.16, -60 });
    try box(p, "dark", .{ left + 1, 0, -74 }, .{ right, 1.9, -62 });
    // The gable, which faces left.
    const n: V = .{ -1, 0, 0 };
    const a = try p.mesh.vertex(.{ left, 5.05, -74 }, n, .{ 0, 0 });
    _ = try p.mesh.vertex(.{ left, 5.05, -60 }, n, .{ 14, 0 });
    _ = try p.mesh.vertex(.{ left, 10.6, -67 }, n, .{ 7, -5.5 });
    try p.mesh.triangle("white", .{ a, a + 1, a + 2 });
    for ([_]f32{ -63.2, -67.1, -71 }) |z| {
        try box(p, "white", .{ left - 0.04, 2.95, z - 0.4 }, .{ left + 0.1, 4.7, z + 0.4 });
        try box(p, "dark", .{ left - 0.06, 3.15, z - 0.22 }, .{ left + 0.1, 4.5, z + 0.22 });
    }
    try box(p, "white", .{ 15.83, 3.2, -60.2 }, .{ 17.0, 4.66, -59.96 });
    try box(p, "dark", .{ 15.97, 3.36, -60.2 }, .{ 16.86, 4.47, -59.94 });
    // The roof, a slab each way.
    for ([_]f32{ 1, -1 }) |s| {
        const eave: V = .{ left - 1.1, 5.02, -67 + 7.5 * s };
        const ridge: V = .{ left - 1.1, 10.78, -67 };
        const along: V = .{ right - left + 1.1, 0, 0 };
        if (s > 0) try flat(p, "roof", eave, along, ridge - eave) else try flat(p, "roof", eave + along, -along, ridge - eave);
        const under: V = .{ 0, 0.22, 0 };
        if (s > 0) try flat(p, "white", ridge - under, along, eave - ridge) else try flat(p, "white", ridge - under + along, -along, eave - ridge);
        if (s > 0) try flat(p, "white", eave - under, along, under) else try flat(p, "white", eave - under + along, -along, under);
        const verge = if (s > 0) [2]V{ ridge, eave } else [2]V{ eave, ridge };
        try flat(p, "white", verge[0] - under, verge[1] - verge[0], under);
    }
    // A window in it.
    const up: V = plant.unit(.{ 0, 5.76, -7.5 });
    const out: V = .{ 0, 0.1, 0.08 };
    try flat(p, "white", V{ 16.4, 6.95, -62.0 } + out, .{ 0.95, 0, 0 }, up * plant.splat(1.25));
    try box(p, "ochre", .{ 10.95, 0, -78 }, .{ left, 3.7, -73 });
    try box(p, "dark", .{ 11.35, 2, -73.2 }, .{ 11.8, 3.5, -72.95 });
    try flat(p, "slate", .{ 10.2, 3.72, -72.4 }, .{ left - 10.2, 0, 0 }, .{ 0, 1.75, -3.6 });
    try box(p, "dark", .{ 10.2, 3.6, -72.5 }, .{ left, 3.73, -72.4 });
}

/// Four corners from `at` along `u` and `v`, seen from the side that u x v points to, its image in metres.
fn flat(p: *plant.Plant, name: []const u8, at: V, u: V, v: V) !void {
    const n = plant.cross(u, v);
    const a = plant.length(u);
    const b = plant.length(v);
    const tile = tileOf(name);
    const first = try p.mesh.vertex(at, n, .{ 0, 0 });
    _ = try p.mesh.vertex(at + u, n, .{ a / tile, 0 });
    _ = try p.mesh.vertex(at + v, n, .{ 0, -b / tile });
    _ = try p.mesh.vertex(at + u + v, n, .{ a / tile, -b / tile });
    try p.mesh.triangle(name, .{ first, first + 1, first + 3 });
    try p.mesh.triangle(name, .{ first, first + 3, first + 2 });
}

fn tileOf(name: []const u8) f32 {
    inline for (@typeInfo(@TypeOf(materials)).@"struct".field_names) |f| if (std.mem.eql(u8, f, name)) return @field(materials, f).size[0];
    unreachable;
}

fn box(p: *plant.Plant, name: []const u8, lo: V, hi: V) !void {
    const s = hi - lo;
    const x: V = .{ s[0], 0, 0 };
    const y: V = .{ 0, s[1], 0 };
    const z: V = .{ 0, 0, s[2] };
    try flat(p, name, lo + z, x, y);
    try flat(p, name, lo + x, -x, y);
    try flat(p, name, lo, z, y);
    try flat(p, name, hi - y, -z, y);
    try flat(p, name, lo + y + z, x, -z);
}

fn slope(p: *plant.Plant, name: []const u8, near: f32, far: f32, across: u32, deep: u32) !void {
    const Lie = struct {
        fn at(aside: f32, z: f32) V {
            return .{ aside * z, hill(aside, z), -z };
        }
    };
    const first: u32 = @intCast(p.mesh.positions.items.len);
    for (0..deep + 1) |j| for (0..across + 1) |i| {
        const z = near + (far - near) * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(deep));
        const aside = -0.42 + 0.84 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(across));
        const e = 0.8;
        const n = plant.cross(Lie.at(aside + e / z, z) - Lie.at(aside - e / z, z), Lie.at(aside, z + e) - Lie.at(aside, z - e));
        const at = Lie.at(aside, z);
        _ = try p.mesh.vertex(at, n, .{ at[0] / 60, at[2] / 60 });
    };
    for (0..deep) |j| for (0..across) |i| try p.mesh.cell(name, first, across, @intCast(i), @intCast(j));
}

const Lawn = struct {
    const turf = @import("ground.zig").materials.turf;
    pub const size = turf.size;
    pub const finish = turf.finish;
    pub fn make(m: material.Maker) !material.Surface {
        const out = try turf.make(m);
        for (out.color) |*c| {
            const l = 0.3 * c[0] + 0.6 * c[1] + 0.1 * c[2];
            c.* = shade(mix(shade(.{ 0.70, 1.12, 0.86 }, l), c.*, 0.12), 1.7);
        }
        return out;
    }
};

/// One colour, `uneven` in lumps `lump` metres large.
fn Plain(comptime color: material.Color, comptime uneven: f32, comptime lump: f32) type {
    return struct {
        pub const size = .{ 6 * lump, 6 * lump };
        pub fn make(m: material.Maker) !material.Surface {
            const lumps = try m.noise(.{ .size = .{ lump, lump }, .seed = 1, .octaves = 5 });
            const out = try m.surface();
            for (out.height, out.color, out.roughness, lumps) |*h, *c, *r, l| {
                h.* = 0;
                c.* = shade(color, 1 + uneven * 0.5 * l);
                r.* = 0.9;
            }
            return out;
        }
    };
}

fn Tiled(comptime color: material.Color) type {
    return struct {
        pub const size = .{ 3.6, 3.6 };
        pub fn make(m: material.Maker) !material.Surface {
            const t = try m.tiles(.{ .size = .{ 0.3, 0.36 }, .seed = 2 });
            const out = try m.surface();
            for (out.height, out.color, out.roughness, t.edge, t.id) |*h, *c, *r, edge, id| {
                h.* = 0.02 * smooth(0, 0.05, edge);
                c.* = shade(color, (0.75 + 0.5 * id) * (0.35 + 0.65 * smooth(0, 0.035, edge)));
                r.* = 0.7;
            }
            return out;
        }
    };
}
