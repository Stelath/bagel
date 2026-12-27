//! A silver birch: a slender white trunk with black marks, boughs that go up steeply and arch over, and from them long thin
//! shoots that hang straight down with small leaves all along.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const mix = material.mix;
const smooth = material.smooth;

pub const materials = .{
    .bark = White(false),
    .foot = White(true),
    .twig = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0001, .plate = .{ 0.005, 0.015 }, .lift = 0.00005, .furrow = .{ 0.040, 0.026, 0.020 }, .side = .{ 0.060, 0.040, 0.030 }, .crest = .{ 0.080, 0.056, 0.042 }, .algae = 0, .lichen = 0, .pores = 0.2 }),
    .leaf = plant.Leaf(.{
        // Three-cornered blades of 50 to 75 mm by 45 to 60 on stalks of 20 to 30 (Trees and Shrubs Online, Betula pendula).
        .long = 0.085,
        .texels = 1024,
        .wide = 0.6,
        .widest = 0.25,
        .foot = 0.5,
        .tip = 1.05,
        .drawn = 0.08,
        .stalk = 0.28,
        .teeth = 18,
        .bite = 0.07,
        .veins = 6,
        .slant = 0.75,
        .fold = 0.15,
        .curl = 0.3,
        .tilt = .{ 56, 20 },
        .rows = 2,
        .roughness = 0.55,
        .tones = &.{
            .{ .young = .{ 0.050, 0.095, 0.028 }, .old = .{ 0.060, 0.105, 0.030 }, .vein = .{ 0.085, 0.115, 0.045 } },
            .{ .young = .{ 0.042, 0.082, 0.028 }, .old = .{ 0.050, 0.092, 0.030 }, .vein = .{ 0.075, 0.105, 0.042 } },
            .{ .young = .{ 0.075, 0.115, 0.028 }, .old = .{ 0.100, 0.125, 0.030 }, .vein = .{ 0.110, 0.130, 0.045 }, .spots = 0.15 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    const high = 17 * p.age;
    const r = 0.19 * p.age;
    const trunk = try p.grow(.{ .at = .{ 0, -0.3, 0 }, .way = plant.up + p.stray(0.02), .long = high, .thick = .{ r, 0.012 }, .wander = 0.12, .steps = 30, .foot = .{ .roots = 5, .reach = 0.45, .high = 0.3 } });
    // Near the ground the white is broken up by black, corky cracks.
    const rough = 5;
    try p.wood("foot", .{ .points = trunk.points[0 .. rough + 1], .radii = trunk.radii[0 .. rough + 1], .foot = trunk.foot, .phase = trunk.phase, .open = true });
    try p.wood("bark", .{ .points = trunk.points[rough..], .radii = trunk.radii[rough..], .phase = trunk.phase });
    for (try p.along(trunk, .{ .count = 36, .from = 0.24, .to = 0.985, .stray = 0.5 }), 0..) |b, i| {
        const q = (b.t - 0.24) / 0.745;
        const heavy = i == 0 or i == 3;
        const long = std.math.lerp(3.9, 0.9, q) * p.between(0.7, 1.15) * p.age * @as(f32, if (heavy) 1.35 else 1);
        const bough = try p.grow(.{ .at = b.at, .way = b.lean(if (heavy) 0.55 else std.math.lerp(0.85, 0.5, q)), .long = long, .thick = .{ @min((if (heavy) @as(f32, 0.017) else 0.0105) * long, 0.62 * b.thick), 0.0035 }, .wander = 0.35, .pull = .{ 0, -0.3, 0 }, .steps = @intFromFloat(@max(5, long / 0.3)), .on = &trunk });
        try p.wood(if (heavy) "bark" else "twig", bough);
        for (try p.along(bough, .{ .count = @intFromFloat(@max(4, 4.5 * long)), .from = 0.22, .stray = 0.4 })) |s| {
            const branch = try p.grow(.{ .at = s.at, .way = s.lean(if (s.t > 0.99) 0 else 0.75), .long = p.between(0.45, 1.05) * (1.25 - 0.55 * s.t), .thick = .{ @min(0.0045, 0.8 * s.thick), 0.0016 }, .wander = 0.3, .pull = .{ 0, -0.9, 0 }, .steps = 5 });
            try p.wood("twig", branch);
            for (try p.along(branch, .{ .count = 6, .from = 0.3 })) |h| {
                const shoot = try p.grow(.{ .at = h.at, .way = h.lean(0.5) - plant.up * plant.splat(0.6), .long = p.between(0.35, 1.3), .thick = .{ 0.0014, 0.0007 }, .wander = 0.15, .pull = .{ 0, -2.5, 0 }, .steps = 6 });
                try p.wood("twig", shoot);
                const many: u32 = @intFromFloat(@max(5, plant.length(shoot.points[6] - shoot.points[0]) / 0.05));
                for (try p.along(shoot, .{ .count = many, .from = 0.06, .turn = std.math.pi, .stray = 0.6 })) |l|
                    try p.leaf("leaf", l.at, l.lean(0.9) - plant.up * plant.splat(0.5), plant.up + l.out + p.stray(0.4), p.between(0.055, 0.092));
            }
        }
    }
}

/// White paper with short dark dashes round it and black chevrons under where boughs were; with `old` a net of black cracks.
fn White(comptime old: bool) type {
    return struct {
        pub const size = .{ 0.6, 1.2 };
        pub const texels = 1024;

        pub fn make(m: material.Maker) !material.Surface {
            const bands = try m.noise(.{ .size = .{ 0.4, 0.05 }, .seed = 1, .octaves = 4 });
            const crumbs = try m.noise(.{ .size = .{ 0.012, 0.009 }, .seed = 2, .octaves = 4, .gain = 0.7 });
            const out = try m.surface();
            for (out.height, out.color, out.roughness, bands, crumbs) |*h, *c, *r, b, k| {
                h.* = 0.0002 * k;
                c.* = mix(.{ 0.60, 0.58, 0.53 }, .{ 0.40, 0.37, 0.32 }, smooth(0.2, 1.8, b + 0.4 * k));
                r.* = 0.65;
            }
            m.scatter(.{ .density = 260, .size = .{ 0.05, 0.004 }, .smallest = 0.3, .turn = 0.06, .seed = 3 }, Mark{ .s = out, .crumbs = crumbs, .bent = 0 });
            m.scatter(.{ .density = if (old) 60 else 9, .size = .{ if (old) 0.2 else 0.24, if (old) 0.16 else 0.1 }, .smallest = 0.4, .turn = 0.12, .seed = 4 }, Mark{ .s = out, .crumbs = crumbs, .bent = 1 });
            return out;
        }
    };
}

const Mark = struct {
    s: material.Surface,
    crumbs: material.Field,
    /// 0 for a dash, 1 for a chevron that points up.
    bent: f32,

    pub fn draw(k: Mark, at: material.Spot) void {
        const off = if (k.bent > 0) at.y - 1.2 * @abs(at.x) + 0.45 else at.y;
        const thick = (if (k.bent > 0) @as(f32, 0.42) else 0.8) * (1 - at.x * at.x);
        const dark = smooth(0, 0.25, thick - @abs(off) + 0.12 * k.crumbs[at.texel]);
        if (dark <= 0) return;
        k.s.color[at.texel] = mix(k.s.color[at.texel], .{ 0.030, 0.026, 0.022 }, (0.6 + 0.35 * k.bent) * dark);
        k.s.height[at.texel] -= 0.002 * k.bent * dark;
        k.s.roughness[at.texel] = 0.9;
    }
};
