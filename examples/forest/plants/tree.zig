//! The forest's broad-leaved tree where it has light all round: 12 m high and leafy almost to the ground. Its leaves stand at the
//! ends of short shoots on boughs of a metre and a half, of which a few are drawn and each is placed many times (docs/plants.md).
//! Its tones, like the fir's and the shrub's, are lighter than leaves are, for `Environment.foliage_variation` takes a third off.

const plant = @import("plant");

pub const materials = dressed(.{ 1, 1, 1 });

/// Its bark, and its leaves with so much of the usual red, green and blue.
pub fn dressed(comptime of: plant.V) struct { bark: type, leaf: type } {
    return .{
        .bark = plant.Bark(.{ .texels = 512 }),
        .leaf = plant.Leaf(.{ .long = 0.09, .texels = 1024, .wide = 0.6, .widest = 0.45, .tip = 0.75, .stalk = 0.14, .teeth = 9, .bite = 0.1, .outline = 8, .curl = 0.6, .fold = 0.25, .roughness = 0.75, .tones = &.{
            .{ .young = of * plant.V{ 0.067, 0.133, 0.052 }, .old = of * plant.V{ 0.102, 0.179, 0.069 } },
            .{ .young = of * plant.V{ 0.046, 0.103, 0.042 }, .old = of * plant.V{ 0.075, 0.147, 0.059 } },
            .{ .young = of * plant.V{ 0.078, 0.147, 0.055 }, .old = of * plant.V{ 0.124, 0.200, 0.073 }, .spots = 0.2 },
        } }),
    };
}

pub fn make(p: *plant.Plant) !void {
    _ = try grown(p, .{ .high = 12, .wide = 10.2, .clear = 2.7, .leafy = 2.0, .trunk = 0.24, .leader = 0.4, .limbs = 6, .mass = 1.1, .gap = 1.45, .apart = 0.9, .branch = 1.4, .foot = .{ .reach = 1.1 }, .form = open });
}

pub const open: plant.Crown.Form = blk: {
    var f: plant.Crown.Form = .open;
    f.under = 0.2;
    break :blk f;
};

/// How many boughs are drawn for all of a tree's.
const kinds = 9;
/// Metres one is long as drawn.
const long = 1.6;

pub fn grown(p: *plant.Plant, crown: plant.Crown) !plant.Tree {
    const tree = try p.crown(crown);
    for (tree.wood) |limb| try p.wood("bark", limb);
    var drawn: [kinds]u32 = undefined;
    for (&drawn) |*d| d.* = try p.once(10, {}, bough);
    for (tree.branches, 0..) |branch, i| {
        const way = branch.at(0.7) - branch.at(0);
        try p.put(drawn[i % kinds], branch.at(0), way, plant.up + p.stray(0.25), @min(@max(branch.long() / long, 0.75), 1.3) * p.between(0.92, 1.08));
    }
    return tree;
}

/// Along x: side twigs, the lower the longer, and on each a few shoots whose leaves crowd at their ends, so that light falls between them.
fn bough(p: *plant.Plant, _: void) anyerror!void {
    const limb = try p.grow(.{ .way = .{ 1, 0.1, 0 }, .long = long, .thick = .{ 0.0095, 0.0022 }, .wander = 0.4, .pull = .{ 0, 0.25, 0 }, .steps = 9 });
    try p.wood("bark", limb);
    for (try p.along(limb, .{ .count = 13, .from = 0.2, .stray = 0.4 })) |b| {
        const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else p.between(0.7, 1.05)), .long = p.between(0.38, 0.7) * (1.25 - 0.65 * b.t), .thick = .{ @min(0.0042, 0.75 * b.thick), 0.0016 }, .wander = 0.35, .pull = .{ 0, 0.15, 0 }, .steps = 3 });
        try p.wood("bark", twig);
        for (try p.along(twig, .{ .count = 5, .from = 0.3, .stray = 0.5 })) |s| {
            const shoot = try p.grow(.{ .at = s.at, .way = s.lean(if (s.t == 1) 0 else 0.8), .long = p.between(0.06, 0.13), .thick = .{ 0.0016, 0.001 }, .steps = 1 });
            try p.wood("bark", shoot);
            for (try p.along(shoot, .{ .count = 8 + p.random.uintLessThan(u32, 5), .from = 0.35, .stray = 0.35 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.35 - 0.7 * l.t) + p.stray(0.15) - plant.up * plant.splat(0.15), plant.up + p.stray(0.35), p.between(0.06, 0.115));
        }
    }
}
