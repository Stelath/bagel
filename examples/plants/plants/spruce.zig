//! A spruce with room about it: whorls of boughs that dip and rise again, down to the ground, hung with needled shoots, the lower
//! ones bare near the trunk.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{
        .size = .{ 0.8, 1.6 },
        .ridge = .{ 0.02, 0.035 },
        .deep = 0.0015,
        .plate = .{ 0.008, 0.010 },
        .furrow = .{ 0.035, 0.024, 0.018 },
        .side = .{ 0.100, 0.078, 0.062 },
        .crest = .{ 0.175, 0.153, 0.132 },
        .algae = 0.2,
        .lichen = 0.45,
    }),
    .young = young,
    .shoot = Shoot(190),
};

/// The skin of its boughs and twigs: smooth beside the trunk's, and warmer.
pub const young = plant.Bark(.{ .size = .{ 0.08, 0.16 }, .texels = 512, .ridge = .{ 0.005, 0.012 }, .deep = 0.0002, .plate = .{ 0.004, 0.006 }, .lift = 0.0002, .furrow = .{ 0.070, 0.042, 0.026 }, .side = .{ 0.200, 0.095, 0.042 }, .crest = .{ 0.265, 0.140, 0.066 }, .algae = 0.1, .lichen = 0.12 });

/// A shoot of so many needles on 16 cm, 15 mm long: of 320 each is a millimetre wide, as a living one's are, of fewer wider.
pub fn Shoot(comptime needles: u32) type {
    return plant.Leaf(.{
        .long = 0.16,
        .texels = 1024,
        .wide = 0.165,
        .foot = 0.3,
        .tip = 0.35,
        .stalk = 0.03,
        .needles = 58,
        .needle = 0.00625 * std.math.pow(f32, @max(1, 320 / @as(f32, needles)), 0.7),
        .round = needles,
        .slant = 1.15,
        .curl = 0.25,
        .roll = 0,
        .fold = 0,
        .wave = 0,
        .through = .{ 1, 0.85, 0.3 },
        // Waxed.
        .roughness = 0.4,
        .tones = &.{
            .{ .young = .{ 0.033, 0.072, 0.021 }, .old = .{ 0.042, 0.084, 0.024 }, .vein = .{ 0.27, 0.12, 0.045 } },
            .{ .young = .{ 0.040, 0.082, 0.022 }, .old = .{ 0.052, 0.098, 0.026 }, .vein = .{ 0.31, 0.15, 0.06 } },
        },
    });
}

/// Metres; `load` is how far snow bends the boughs, 1 to the ground.
pub const Shape = struct {
    /// The materials of its boughs' wood and of its shoots.
    bark: []const u8 = "young",
    shoot: []const u8 = "shoot",
    high: f32 = 15,
    /// The lowest boughs' length.
    wide: f32 = 3.1,
    whorls: u32 = 38,
    load: f32 = 0,
    /// The share of the lowest boughs that no light reaches: bare from the trunk outwards. Those above are less so. Over 0.3,
    /// as in a wood, some of the lower ones are dead.
    bare: f32 = 0.3,
    /// Small boughs between two whorls, as long as this share of theirs.
    between: f32 = 0.45,
    /// From 0, a crown slim above as in a wood, to 1, the straight cone of one in the open.
    cone: f32 = 0,
    /// How much the twigs of its lower boughs hang.
    hang: f32 = 0.7,
    /// Metres from one twig on a bough to the next, and how long they are against an old tree's.
    twigs: f32 = 0.078,
    full: f32 = 1,
    /// How many boughs are drawn for all of its larger ones; 0 draws each.
    kinds: u32 = 24,
};

pub fn make(p: *plant.Plant) !void {
    try grown(p, .{});
}

pub fn grown(p: *plant.Plant, shape: Shape) !void {
    const small = shape.high / 15;
    const trunk = try p.grow(.{ .at = .{ 0, -0.3, 0 }, .long = shape.high, .thick = .{ 0.19 * small, 0.012 * @sqrt(small) }, .wander = 0.05, .pull = .{ 0, 0.5, 0 }, .steps = 24, .gnarl = 0.04, .foot = .{ .reach = 0.8 } });
    try p.wood("bark", trunk);
    try crown(p, trunk, shape, 0.03);
}

/// Radians from straight up that a bough leaves the trunk at, `below` metres under its top: the older the flatter.
fn angle(below: f32) f32 {
    return std.math.degreesToRadians(40 + 48 * (1 - @exp(-below / 5)));
}

/// The boughs of `trunk` from the share `from` of its height up.
pub fn crown(p: *plant.Plant, trunk: plant.Axis, shape: Shape, from: f32) !void {
    // Over the last whorl stands the year's leader, 0.3 m or more.
    const top = @min(0.95, 1 - 0.3 / shape.high);
    try needled(p, shape.shoot, trunk, top);
    // Of the larger boughs so many are drawn, by length and none twice in a whorl, and placed again and again.
    const each = 6;
    const lengths = shape.kinds / each;
    const kinds = try p.gpa.alloc(?u32, lengths * each);
    @memset(kinds, null);
    var twigs: Twigs = @splat(@splat(null));
    const shortest = 0.25 * shape.wide;
    const step = std.math.pow(f32, 1.2 * shape.wide / shortest, 1 / @as(f32, @floatFromInt(@max(lengths, 1))));
    const small_too = shape.between > 0;
    for (try p.along(trunk, .{ .count = if (small_too) 2 * shape.whorls - 1 else shape.whorls, .from = from, .to = top, .each = each, .turn = 0.6 }), 0..) |whorl, i| {
        const small_one = small_too and i / each % 2 == 1;
        if (small_one and i % each >= 3) continue;
        // No whorl is a ring.
        const gap = (top - from) / @as(f32, @floatFromInt(shape.whorls));
        var b = whorl;
        b.t = std.math.clamp(whorl.t + gap * p.between(-0.15, 0.15) * @as(f32, if (small_one) 2 else 1), from, top);
        b.at = trunk.at(b.t);
        const low = 1 - b.t;
        const share = if (small_one) shape.between * p.between(0.75, 1.3) else 1;
        const slim = std.math.pow(f32, top - b.t, 0.75) * (1.15 - 0.5 * b.t);
        const taper = std.math.lerp(slim, std.math.pow(f32, top - b.t, 0.6), shape.cone);
        const long = share * (shape.wide * taper * p.between(0.7, 1.1) + 0.06);
        if (p.random.float(f32) < 2.5 * @max(0, shape.bare - 0.3) * @max(0, low - 0.4)) {
            try dead(p, shape.bark, b, 0.7 * long, 0.0028 + 0.0045 * long);
            continue;
        }
        // Those that an eye walks by, and not up to one height, which would show as a line.
        if (b.at[1] < p.between(2.8, 3.6)) {
            try nearBough(p, shape, b, low, long, &twigs);
            continue;
        }
        const nth = @log(@max(long / shortest, 0.5)) / @log(step);
        if (lengths == 0 or nth < 0) {
            try p.put(try p.once(b.at[1], Bough{ .shape = shape, .low = low, .long = long }, bough), b.at, b.out, b.way, 1);
            continue;
        }
        const row = @min(@as(u32, @intFromFloat(nth)), lengths - 1);
        const drawn = shortest * std.math.pow(f32, step, @as(f32, @floatFromInt(row)) + 0.5);
        const kind = &kinds[row * each + (i + 2 * (i / each)) % each];
        if (kind.* == null) kind.* = try p.once(10, Bough{ .shape = shape, .low = low, .long = drawn }, bough);
        const side = plant.cross(b.out, b.way);
        try p.put(kind.*.?, b.at, b.out + b.way * plant.splat(p.between(-0.2, 0.25)), b.way + side * plant.splat(p.between(-0.3, 0.3)), long / drawn);
    }
}

const Bough = struct { shape: Shape, low: f32, long: f32 };

/// From the trunk's middle outwards along x.
fn bough(p: *plant.Plant, b: Bough) anyerror!void {
    const shape = b.shape;
    const low = b.low;
    const long = b.long;
    const lean = angle(low * shape.high);
    const load = shape.load * p.between(0.55, 1.15);
    const limb = try p.grow(.{ .way = .{ @sin(lean), @cos(lean), 0 }, .long = long, .thick = .{ 0.0028 + 0.0053 * long, 0.002 }, .wander = 0.18, .pull = .{ 0, (0.1 + 0.4 * low) * (1 - load) - 1.1 * load, 0 }, .steps = 8 });
    try p.wood(shape.bark, limb);
    const from = 0.04 + shape.bare * low;
    const pairs: u32 = @intFromFloat(@max(3, long * (1 - from) / shape.twigs));
    try needled(p, shape.shoot, limb, from + 0.1);
    for (try p.along(limb, .{ .count = 2 * pairs, .from = from, .turn = std.math.pi, .start = 0 })) |t| {
        // They hang, the more the longer they are.
        const reach = twigLength(shape, long, t.t) * p.between(0.75, 1.15);
        const twig = try p.grow(.{ .at = t.at, .way = t.lean(0.95), .long = reach, .thick = .{ 0.0032, 0.0014 }, .pull = .{ 0, -shape.hang * low, 0 }, .steps = 3 });
        try p.wood(shape.bark, twig);
        try needled(p, shape.shoot, twig, 0.1);
        const shoots: u32 = @intFromFloat(@max(2, reach / 0.043));
        for (try p.along(twig, .{ .count = shoots, .from = 0.12, .turn = 3.14, .start = 0, .stray = 0.5 })) |s| {
            const way = s.lean(if (s.t == 1) 0 else 0.75);
            try p.leaf(shape.shoot, s.at, way, plant.up + p.stray(0.3), p.between(0.13, 0.19));
        }
    }
}

/// A twig's length at `t` of a bough so long.
fn twigLength(shape: Shape, long: f32, t: f32) f32 {
    return @min(0.16 + 0.25 * shape.full * long * (1 - t), 0.75, 0.05 + 0.6 * long);
}

/// The twigs drawn for all near boughs: of each of these lengths a few, and as the last some shoots by themselves.
const twig_lengths = [_]f32{ 0.15, 0.26, 0.42, 0.66 };
const twig_kinds = 4;
const Twigs = [twig_lengths.len][twig_kinds]?u32;

/// A bough as an eye beside it sees it: no other is like it, and only its twigs, each needle and all, are the same few again.
fn nearBough(p: *plant.Plant, shape: Shape, b: plant.Place, low: f32, long: f32, twigs: *Twigs) !void {
    const load = shape.load * p.between(0.55, 1.15);
    var limb = try p.grow(.{ .at = b.at, .way = b.lean(angle(low * shape.high) + p.between(-0.2, 0.2)), .long = b.thick + long, .thick = .{ 0.0028 + 0.0053 * long, 0.002 }, .wander = 0.18, .pull = .{ 0, (0.1 + 0.4 * low) * (1 - load) - 1.1 * load, 0 }, .steps = 8 });
    limb.collar = 1.7;
    try p.wood(shape.bark, limb);
    const from = 0.04 + shape.bare * low;
    const pairs: u32 = @intFromFloat(@max(3, long * (1 - from) / (1.3 * shape.twigs)));
    for (try p.along(limb, .{ .count = 2 * pairs, .from = from, .turn = std.math.pi, .start = 0 })) |t| {
        const reach = twigLength(shape, long, t.t) * p.between(0.75, 1.15);
        var row: usize = 0;
        while (row + 1 < twig_lengths.len and reach > @sqrt(twig_lengths[row] * twig_lengths[row + 1])) row += 1;
        const twig = &twigs[row][p.random.uintLessThan(usize, twig_kinds)];
        if (twig.* == null) twig.* = try p.once(0, Twig{ .shape = shape, .long = twig_lengths[row] }, twigged);
        try p.put(twig.*.?, t.at, t.lean(if (t.t == 1) 0 else 0.95) - plant.up * plant.splat(if (t.t == 1) 0 else 0.6 * @max(shape.hang - 0.7, 0) * low), plant.up + p.stray(0.15), reach / twig_lengths[row]);
    }
    // A limb keeps the needles of its last years only.
    try needled(p, shape.shoot, limb, @max(from + 0.1, 1 - 1.1 / long));
}

const Twig = struct { shape: Shape, long: f32 };

/// Along x: a year's shoot behind the other, and out of each joint a pair, the shorter the nearer to the tip. It hangs by its weight.
fn twigged(p: *plant.Plant, t: Twig) anyerror!void {
    const twig = try p.grow(.{ .way = .{ 1, 0, 0 }, .long = t.long, .thick = .{ 0.001 + 0.0032 * t.long, 0.0008 }, .pull = .{ 0, -0.5, 0 }, .steps = 3 });
    try p.wood(t.shape.bark, twig);
    const years = @max(1, @round(t.long / 0.075));
    for (try p.along(twig, .{ .count = @intFromFloat(years), .each = 2, .from = 0.03, .to = 1 - 0.97 / years, .turn = 0, .start = 0, .stray = 0.15 }), 0..) |s, i| {
        const up = plant.up + p.stray(0.15);
        if (i % 2 == 0) try p.leaf(t.shape.shoot, s.at, s.way, up, t.long / years * p.between(0.95, 1.1));
        if (i >= 2) try p.leaf(t.shape.shoot, s.at, s.lean(0.95 + 0.12 * p.random.floatNorm(f32)), up, @min(0.115, 0.03 + 0.8 * t.long * (1 - s.t)) * p.between(0.75, 1.15));
    }
}

/// A bough that got too little light: no needles left, a few twigs.
pub fn dead(p: *plant.Plant, bark: []const u8, b: plant.Place, long: f32, thick: f32) !void {
    var limb = try p.grow(.{ .at = b.at, .way = b.lean(p.between(1.25, 1.6)), .long = b.thick + long, .thick = .{ thick, 0.0012 }, .wander = 0.25, .pull = .{ 0, -0.2, 0 }, .steps = 6 });
    limb.collar = 1.7;
    try p.wood(bark, limb);
    for (try p.along(limb, .{ .count = 3 + @as(u32, @intFromFloat(6 * long)), .from = 0.15 + b.thick / long, .to = 0.95, .turn = std.math.pi, .start = 0 })) |t|
        try p.wood(bark, try p.grow(.{ .at = t.at, .way = t.lean(0.9), .long = p.between(0.12, 0.42) * (1.15 - t.t), .thick = .{ 0.0022, 0.0007 }, .wander = 0.4, .pull = .{ 0, -0.3, 0 }, .steps = 3 }));
}

/// Needles on the wood itself, which keeps them for some years: shoots one behind the other from `from` on.
fn needled(p: *plant.Plant, shoot: []const u8, a: plant.Axis, from: f32) !void {
    const count: u32 = @intFromFloat(@max(1, a.long() * (1 - from) / 0.14));
    for (0..count) |i| {
        const t = from + (1 - from) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(count));
        try p.leaf(shoot, a.at(t), a.way(t), plant.up + p.stray(0.3), 0.16);
    }
}
