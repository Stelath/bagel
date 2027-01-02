const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.12, 0.24 }, .texels = 1024, .ridge = .{ 0.010, 0.020 }, .deep = 0.0022, .plate = .{ 0.012, 0.014 }, .lift = 0.0012, .furrow = .{ 0.012, 0.010, 0.010 }, .side = .{ 0.040, 0.032, 0.030 }, .crest = .{ 0.095, 0.078, 0.070 }, .algae = 0, .lichen = 0.3 }),
};

pub fn make(p: *plant.Plant) !void {
    const stem = try p.grow(.{ .at = .{ 0, -0.03, 0 }, .way = .{ 0.02, 1, 0.02 }, .long = 1.3, .thick = .{ 0.017, 0.009 }, .wander = 0.12, .pull = .{ 0, 0.5, 0 }, .steps = 14, .gnarl = 0.08, .foot = .{ .reach = 0.5, .high = 0.8 } });
    try p.wood("bark", stem);
    for (try p.along(stem, .{ .count = 14, .from = 0.18, .stray = 0.6 })) |b| {
        const twig = try p.grow(.{ .at = b.at, .way = b.lean(p.between(0.8, 1.3)), .long = p.between(0.06, 0.24), .thick = .{ 0.0028, 0.0006 }, .wander = 0.6, .pull = .{ 0, 0.1, 0 }, .steps = 6 });
        try p.wood("bark", twig);
        for (try p.along(twig, .{ .count = 4, .from = 0.3, .stray = 0.6 })) |t|
            try p.wood("bark", try p.grow(.{ .at = t.at, .way = t.lean(0.8), .long = p.between(0.02, 0.08), .thick = .{ 0.0010, 0.0005 }, .wander = 0.6, .steps = 3 }));
    }
}
