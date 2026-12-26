//! A dead tree that still stands, its top snapped off. The older, the shorter it has rotted: 6 m at `-Dage=0`, 2 m at 1, a
//! mossy stump at 2.

const std = @import("std");
const plant = @import("plant");
const moss = @import("moss.zig");
const broken = @import("broken.zig");

pub const materials = @import("log.zig").materials;

pub fn make(p: *plant.Plant) !void {
    const high = 6.2 * std.math.pow(f32, 0.33, p.age);
    const r = 0.17;
    const tip = r * (1 - 0.055 * high);
    var trunk = try p.grow(.{ .at = .{ 0, -0.25, 0 }, .way = plant.up + p.stray(0.05), .long = high + 0.25, .thick = .{ r, tip }, .wander = 0.08, .pull = .{ 0, 0, 0 }, .steps = 8, .gnarl = 0.08, .foot = .{ .reach = 1.3, .high = 0.35 } });
    trunk.open = true;
    try p.wood("bark", trunk);
    try broken.end(p, trunk, 1, p.between(3, 6) * r);
    for (try p.along(trunk, .{ .count = @intFromFloat(@round(2.5 * high)), .from = @min(0.9, 1 / high), .to = 0.95 })) |b| {
        const thick = p.between(0.012, 0.03);
        const whole = p.random.float(f32) < 0.35;
        var limb = try p.grow(.{ .at = b.at, .way = b.lean(p.between(0.9, 1.5)), .long = b.thick + if (whole) p.between(0.5, 1.4) else p.between(0.03, 0.2), .thick = .{ thick, if (whole) 0.004 else 0.8 * thick }, .wander = if (whole) 0.3 else 0.08, .pull = .{ 0, -0.1, 0 }, .steps = 5, .on = &trunk });
        limb.open = !whole;
        try p.wood("bark", limb);
        if (!whole) try broken.end(p, limb, 1, 4 * thick);
    }
    const climbs = 0.35 + 0.45 * p.age;
    const first = p.mesh.positions.items.len;
    try p.wood("cushion", moss.foot(trunk, climbs + 0.25));
    try moss.grow(p, first, .{ .apart = 0.0075, .wet = 0.25 + 0.6 * p.wilt, .top = climbs, .under = 0.014 });
}
