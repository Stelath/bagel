//! The beach's stone: the quarried boulders heaped along the dune's foot, and a few dark slabs lying on the sand.

const std = @import("std");
const site = @import("../site.zig");
const beach = @import("beach.zig");
const Scene = @import("../world.zig").Scene;

const photo: site.Photo = .{ .eye = 1.65, .pitch = 2.1, .fov = 28.4 };

pub fn place(s: *Scene) !void {
    // Three deep and two high, closest at the front, each lying as it fell.
    for (beach.boulders[0 .. beach.boulders.len - 1], beach.boulders[1..]) |a, b| {
        const long = std.math.hypot(b[0] - a[0], b[1] - a[1]);
        const d = [2]f32{ (b[0] - a[0]) / long, (b[1] - a[1]) / long };
        for ([_]struct { f32, f32 }{ .{ 0.0, 0.15 }, .{ 1.0, 0.42 }, .{ 1.9, 0.8 }, .{ 0.9, 0.0 } }) |row| {
            var t: f32 = 0;
            while (t < long) {
                const scale = s.between(0.42, 0.62) + 0.35 * std.math.pow(f32, s.random.float(f32), 3);
                t += scale * s.between(1.6, 2.3);
                const in = row[0] + s.between(-0.35, 0.35);
                const right = a[0] + d[0] * t + d[1] * in;
                const ahead = a[1] + d[1] * t - d[0] * in;
                if (ahead < 20 or ahead > 230) continue;
                try s.add(([_][]const u8{ "rock_quarry_a", "rock_quarry_b", "rock_quarry_c" })[s.random.uintLessThan(usize, 3)], right, ahead, .{ .scale = scale, .lift = row[1] + s.between(-0.1, 0.25), .rotation = anyWay(s) });
            }
        }
    }
    for ([_][4]f32{ .{ 0.637, 0.650, 0.95, 0.1 }, .{ 0.652, 0.652, 0.6, 1.0 }, .{ 0.664, 0.650, 0.5, 2.3 }, .{ 0.688, 0.6465, 1.05, 0.05 }, .{ 0.702, 0.6465, 0.75, 3.2 }, .{ 0.752, 0.6365, 0.45, 0.4 }, .{ 0.768, 0.6365, 0.25, 1.4 } }) |k| {
        const at = photo.onto(s, k[0], k[1], false) orelse continue;
        try s.add("rock_awash", at[0], at[1], .{ .scale = 0.65 * k[2], .turn = k[3], .lift = -0.05 });
    }
}

/// An even choice of all rotations (Shoemake 1992).
fn anyWay(s: *Scene) [4]f32 {
    const tau = 2 * std.math.pi;
    const u = s.random.float(f32);
    const a = tau * s.random.float(f32);
    const b = tau * s.random.float(f32);
    return .{ @sqrt(1 - u) * @sin(a), @sqrt(1 - u) * @cos(a), @sqrt(u) * @sin(b), @sqrt(u) * @cos(b) };
}
