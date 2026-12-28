//! What the plants stand on: short dry turf.

const plant = @import("plant");
const material = @import("material");
const mix = material.mix;
const shade = material.shade;

pub const materials = .{ .turf = Turf };

/// A sod of four tiles a side, for the game to lay one beside another: the indirect light sees any mesh as 16 blocks along
/// its longest side, so a whole field would be blocks taller than what stands on it, and a flat sheet's lie half above it.
pub fn make(p: *plant.Plant) !void {
    const half = 2 * Turf.size[0];
    for ([_]f32{ 0.5, -0.5 }) |z| for ([_]f32{ -0.5, 0.5 }) |x| {
        _ = try p.mesh.vertex(.{ 2 * half * x, 0, 2 * half * z }, plant.up, .{ 4 * x, 4 * z });
    };
    try p.mesh.cell("turf", 0, 1, 0, 0);
    try p.mesh.lathe("turf", &.{ .{ half, -0.6 }, .{ half, -0.01 } }, 4, .{ 16, 0.4 });
}

const Turf = struct {
    pub const size = .{ 1.6, 1.6 };
    pub const finish: material.Finish = .{ .vary = 0.8 };

    pub fn make(m: material.Maker) !material.Surface {
        const lumps = try m.noise(.{ .size = .{ 0.2, 0.2 }, .seed = 1, .octaves = 5 });
        const crumbs = try m.cells(.{ .size = .{ 0.007, 0.007 }, .seed = 2 });
        const out = try m.surface();
        for (out.height, out.color, out.roughness, lumps, crumbs.inside, crumbs.id) |*h, *c, *r, l, edge, id| {
            h.* = 0.004 * l + 0.002 * edge * id;
            c.* = shade(mix(.{ 0.03, 0.02, 0.012 }, .{ 0.09, 0.062, 0.038 }, id), 0.4 + 0.6 * edge);
            r.* = 0.95;
        }
        for (0..4) |i| m.scatter(.{ .density = 2600, .size = .{ 0.075, 0.0036 }, .smallest = 0.4, .seed = @intCast(3 + i) }, Blade{ .s = out, .over = @as(f32, @floatFromInt(i)) / 3 });
        const open = try m.openness(out.height, 0.012);
        for (out.color, open) |*c, o| c.* = shade(c.*, 0.3 + 0.7 * material.smooth(0.35, 0.9, o));
        return out;
    }
};

const Blade = struct {
    s: material.Surface,
    /// 0 for the thatch at the bottom, 1 for the blades on top.
    over: f32,

    pub fn draw(b: Blade, at: material.Spot) void {
        const y = at.y + 5 * (at.random[0] - 0.5) * (at.x * at.x - 0.4);
        const wide = 1 - material.smooth(0.2, 1, at.x);
        const round = 1 - y * y / @max(wide * wide, 0.001);
        if (round <= 0) return;
        const h = b.s.height[at.middle] + 0.002 + 0.004 * at.random[1] * (1 + at.x);
        if (h < b.s.height[at.texel]) return;
        b.s.height[at.texel] = h + 0.0004 * round;
        const dry = material.smooth(0.25, 0.75, at.random[2] + 0.45 - 0.75 * b.over);
        const c = mix(.{ 0.06, 0.105, 0.022 }, .{ 0.26, 0.205, 0.095 }, dry);
        b.s.color[at.texel] = shade(c, (0.65 + 0.7 * at.random[3]) * (0.8 + 0.2 * round));
        b.s.roughness[at.texel] = 0.75;
    }
};
