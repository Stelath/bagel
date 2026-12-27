//! Wild mustard in flower: a tall thin herb that branches near its top, yellow crosses crowded at every end and the pods
//! of the first of them below.

const plant = @import("plant");

pub const materials = .{
    .stem = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.004, 0.06 }, .deep = 0.0002, .plate = .{ 0.004, 0.02 }, .lift = 0.0001, .furrow = .{ 0.06, 0.09, 0.025 }, .side = .{ 0.09, 0.14, 0.035 }, .crest = .{ 0.13, 0.18, 0.055 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{ .long = 0.14, .texels = 1024, .wide = 0.42, .widest = 0.6, .foot = 1.2, .tip = 0.6, .stalk = 0.15, .lobes = 3, .cut = 0.55, .teeth = 11, .bite = 0.12, .slant = 0.95, .wave = 0.05, .tones = &.{ .{ .young = .{ 0.055, 0.105, 0.022 }, .old = .{ 0.085, 0.145, 0.030 } }, .{ .young = .{ 0.07, 0.115, 0.022 }, .old = .{ 0.12, 0.155, 0.032 }, .dry = 0.03, .spots = 0.25 } } }),
    .petal = plant.Leaf(.{ .eaten = 0, .long = 0.01, .texels = 256, .wide = 0.75, .widest = 0.72, .foot = 1.4, .tip = 0.45, .stalk = 0.12, .veins = 5, .slant = 0.4, .curl = 0.5, .roll = 0.1, .fold = 0.1, .rows = 2, .tones = &.{.{ .young = .{ 0.78, 0.56, 0.012 }, .old = .{ 0.85, 0.66, 0.02 }, .vein = .{ 0.66, 0.46, 0.01 }, .edge = .{ 0.8, 0.6, 0.02 }, .dry = 0, .spots = 0 }}, .roughness = 0.65 }),
};

pub fn make(p: *plant.Plant) !void {
    const stem = try p.grow(.{ .at = .{ 0, -0.03, 0 }, .long = p.between(1.0, 1.25), .thick = .{ 0.0055, 0.002 }, .wander = 0.2, .steps = 9 });
    try p.wood("stem", stem);
    for (try p.along(stem, .{ .count = 14, .from = 0.015, .to = 0.5 })) |l| {
        const size = 0.24 * (1.15 - l.t * 1.5);
        try p.leaf("leaf", l.at, l.lean(1.05), plant.up + p.stray(0.15), size * p.between(0.8, 1.1));
    }
    try raceme(p, stem);
    for (try p.along(stem, .{ .count = 12, .from = 0.32, .to = 0.86 })) |b| {
        const branch = try p.grow(.{ .at = b.at, .way = b.lean(0.65), .long = p.between(0.28, 0.5) * (1.3 - 0.6 * b.t), .thick = .{ 0.0026, 0.0012 }, .wander = 0.25, .pull = .{ 0, 0.7, 0 }, .steps = 5, .on = &stem });
        try p.wood("stem", branch);
        try p.leaf("leaf", b.at, b.lean(1.0), plant.up + p.stray(0.2), p.between(0.05, 0.08));
        try raceme(p, branch);
        for (try p.along(branch, .{ .count = 2, .from = 0.35, .to = 0.6 })) |s| {
            const side = try p.grow(.{ .at = s.at, .way = s.lean(0.6), .long = p.between(0.12, 0.2), .thick = .{ 0.0014, 0.0009 }, .pull = .{ 0, 0.7, 0 }, .steps = 3 });
            try p.wood("stem", side);
            try raceme(p, side);
        }
    }
}

/// Pods along `a`, open flowers round its tip and buds on it.
fn raceme(p: *plant.Plant, a: plant.Axis) !void {
    for (try p.along(a, .{ .count = 9, .from = 0.55, .to = 0.9 })) |f| {
        const pod = try p.grow(.{ .at = f.at, .way = f.lean(0.45), .long = p.between(0.018, 0.028), .thick = .{ 0.0007, 0.0004 }, .pull = f.way * plant.splat(1), .steps = 2 });
        try p.wood("stem", pod);
    }
    for (try p.along(a, .{ .count = 17, .from = 0.9 })) |f| {
        const open = f.t < 0.972;
        const stalk = try p.grow(.{ .at = f.at, .way = f.lean(if (open) 1.0 else 0.5), .long = if (open) p.between(0.010, 0.016) else 0.006, .thick = .{ 0.0005, if (open) 0.0005 else 0.0014 }, .pull = f.way * plant.splat(0.6), .steps = 2 });
        try p.wood("stem", stalk);
        if (open) for (try p.along(stalk, .{ .count = 1, .from = 1, .to = 1, .each = 4, .stray = 0.1 })) |c|
            try p.leaf("petal", stalk.at(1), c.lean(1.25), c.way, p.between(0.0085, 0.0105));
        // The pistil and what stands round it.
        if (open) try p.wood("stem", try p.grow(.{ .at = stalk.at(1), .way = stalk.way(1), .long = 0.0035, .thick = .{ 0.0006, 0.0009 }, .steps = 2 }));
    }
}
