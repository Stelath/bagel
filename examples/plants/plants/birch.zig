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
    .twig = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0001, .plate = .{ 0.005, 0.015 }, .lift = 0.00005, .furrow = .{ 0.062, 0.050, 0.038 }, .side = .{ 0.082, 0.068, 0.050 }, .crest = .{ 0.105, 0.088, 0.066 }, .algae = 0, .lichen = 0, .pores = 0.2 }),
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
        .roughness = 0.5,
        .under = .{ 1.8, 1.55, 1.9, 1.4 },
        .tones = &.{
            .{ .young = .{ 0.036, 0.064, 0.037 }, .old = .{ 0.041, 0.070, 0.039 }, .vein = .{ 0.060, 0.085, 0.048 } },
            .{ .young = .{ 0.030, 0.056, 0.035 }, .old = .{ 0.035, 0.062, 0.037 }, .vein = .{ 0.054, 0.077, 0.045 } },
            .{ .young = .{ 0.045, 0.074, 0.039 }, .old = .{ 0.053, 0.080, 0.041 }, .vein = .{ 0.068, 0.090, 0.048 }, .spots = 0.1 },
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
    for (try p.along(trunk, .{ .count = 32, .from = 0.28, .to = 0.985, .stray = 0.5 }), 0..) |b, i| {
        const q = (b.t - 0.28) / 0.705;
        // Two of the lowest are as good as trunks.
        const heavy = i == 0 or i == 1;
        const long = std.math.lerp(4.6, 1.2, q) * p.between(0.75, 1.15) * p.age * @as(f32, if (heavy) 1.6 else 1);
        // Steeply up; it is the thin ends that go over.
        const bough = try p.grow(.{ .at = b.at, .way = b.lean(if (heavy) 0.6 else std.math.lerp(0.75, 0.45, q)), .long = long, .thick = .{ @min((if (heavy) @as(f32, 0.017) else 0.0135) * long, 0.62 * b.thick), 0.0035 }, .wander = 0.45, .pull = .{ 0, @as(f32, if (heavy) 0.5 else 0.2), 0 }, .steps = @intFromFloat(@max(5, long / 0.3)), .on = &trunk });
        try white(p, bough);
        for (try p.along(bough, .{ .count = @intFromFloat(@max(6, 7 * long)), .from = 0.28, .stray = 0.4 })) |s| {
            const branch = try p.grow(.{ .at = s.at, .way = s.lean(if (s.t > 0.99) 0 else 0.75), .long = p.between(0.5, 1.2) * (1.25 - 0.55 * s.t), .thick = .{ @min(0.0045, 0.8 * s.thick), 0.0016 }, .wander = 0.3, .pull = .{ 0, -1.0, 0 }, .steps = 5 });
            try p.wood("twig", branch);
            for (try p.along(branch, .{ .count = 10, .from = 0.12 })) |h| {
                const shoot = try p.grow(.{ .at = h.at, .way = h.lean(0.5) - plant.up * plant.splat(0.4), .long = p.between(0.35, 1.2), .thick = .{ 0.0014, 0.0007 }, .wander = 0.15, .pull = .{ 0, -1.7, 0 }, .steps = 6 });
                try p.wood("twig", shoot);
                const many: u32 = @intFromFloat(@max(5, shoot.long() / 0.04));
                for (try p.along(shoot, .{ .count = many, .from = 0.06, .turn = std.math.pi, .stray = 0.6 })) |l|
                    try p.leaf("leaf", l.at, l.lean(0.9) - plant.up * plant.splat(0.5), plant.up + l.out + p.stray(0.4), p.between(0.055, 0.085));
            }
        }
    }
}

/// A bough is white as the trunk is until it is thinner than a finger, and brown from there on.
fn white(p: *plant.Plant, bough: plant.Axis) !void {
    var to: usize = 0;
    while (to + 1 < bough.radii.len and bough.radii[to] > 0.006) to += 1;
    if (to == 0) return p.wood("twig", bough);
    if (to + 1 == bough.radii.len) return p.wood("bark", bough);
    try p.wood("bark", .{ .points = bough.points[0 .. to + 1], .radii = bough.radii[0 .. to + 1], .on = bough.on, .phase = bough.phase, .open = true });
    try p.wood("twig", .{ .points = bough.points[to..], .radii = bough.radii[to..], .phase = bough.phase });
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
            m.scatter(.{ .density = if (old) 38 else 9, .size = .{ if (old) 0.3 else 0.32, if (old) 0.34 else 0.24 }, .smallest = 0.35, .turn = 0.12, .seed = 4 }, Mark{ .s = out, .crumbs = crumbs, .bent = 1 });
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
        const thick = (if (k.bent > 0) @as(f32, 0.5) else 0.8) * (1 - at.x * at.x);
        const dark = smooth(0, 0.25, thick - @abs(off) + 0.12 * k.crumbs[at.texel]);
        if (dark <= 0) return;
        k.s.color[at.texel] = mix(k.s.color[at.texel], .{ 0.030, 0.026, 0.022 }, (0.6 + 0.35 * k.bent) * dark);
        k.s.height[at.texel] -= 0.002 * k.bent * dark;
        k.s.roughness[at.texel] = 0.9;
    }
};
