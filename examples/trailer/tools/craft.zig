//! `craft <output folder>`: a capsule, the module it parts from and a small globe behind them, as glTF, made of the
//! material tool's machine parts. An invented craft. x runs along its axis from the module to the capsule's tip, y is up
//! and z towards the camera; the module's front rim is at x = 0, the capsule about the middle of its rounded shoulder.

const std = @import("std");
const material = @import("material");
const machine = material.machine;
const space = material.space;
const V = space.V;
const Mesh = material.Mesh;
const Corner = machine.Corner;
const Place = machine.Place;
const Skin = machine.Skin;
const turned = machine.turned;
const plate = machine.plate;
const bolts = machine.bolts;

/// The module's ring, the cone behind it and the tank.
const ring_r = 2.52;
const ring_back = -0.9;
const tank_r = 2.048;
const cone: Skin = .{ .round = .{ .from = .{ .x = -1.33, .r = 2.07 }, .to = .{ .x = -0.97, .r = 2.47 } } };
const tank: Skin = .{ .round = .{ .from = .{ .x = -6, .r = tank_r }, .to = .{ .x = 0, .r = tank_r } } };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    inline for (.{ "module", "capsule", "arm", "socket", "globe" }, .{ module, capsule, arm, socket, globe }) |name, make| {
        var mesh: Mesh = .{ .gpa = arena };
        try make(&mesh);
        try mesh.write(init.io, dir, name, &.{});
    }
}

/// The outside of a straight piece from `from` to `to` along x, both of radius `r`.
fn hoop(from: f32, to: f32, r: f32) Skin {
    return .{ .round = .{ .from = .{ .x = from, .r = r }, .to = .{ .x = to, .r = r } } };
}

fn module(m: *Mesh) !void {
    const round: machine.Turned = .{ .sides = 256, .tile = .{ 2, 2 } };
    // The ring: painted skin, scorched rim, and a hollow front with a crumpled lining, which the capsule's base mirrors.
    try turned(m, "white_panel", .{}, &.{ .{ .x = ring_back, .r = 2.4 }, .{ .x = ring_back, .r = ring_r, .round = 0.004 }, .{ .x = -0.083, .r = ring_r } }, round);
    try turned(m, "scorched_band", .{}, &.{ .{ .x = -0.083, .r = ring_r }, .{ .x = -0.083, .r = ring_r + 0.004, .round = 0.001 }, .{ .x = 0, .r = ring_r + 0.004, .round = 0.004 }, .{ .x = 0, .r = ring_r - 0.006 } }, .{ .sides = 256, .tile = .{ 1, 0.25 } });
    try turned(m, "primer", .{}, &.{ .{ .x = 0, .r = ring_r - 0.006 }, .{ .x = 0, .r = 2.45, .round = 0.004 }, .{ .x = -0.1, .r = 2.45 } }, round);
    try turned(m, "primer", .{}, &.{ .{ .x = -0.1, .r = 2.45 }, .{ .x = -0.3, .r = 2.45, .round = 0.02 }, .{ .x = -0.3, .r = 1.95, .round = 0.01 } }, round);
    try turned(m, "primer", .{}, &.{ .{ .x = -0.3, .r = 1.95 }, .{ .x = -0.95, .r = 1.88 }, .{ .x = -0.83, .r = 0 } }, .{ .sides = 192, .tile = .{ 0.4, 0.4 } });
    const front: Skin = .{ .round = .{ .from = .{ .x = -0.3, .r = 2.4 }, .to = .{ .x = -0.3, .r = 2 } } };
    for (0..24) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 24;
        try plate(m, if (i % 3 == 0) "dark_metal" else "primer", front, .{ 0.17, a }, .{ .size = .{ 0.2, if (i % 2 == 0) 0.32 else 0.16 }, .thick = if (i % 3 == 1) 0.12 else 0.05, .corner = 0.02, .bevel = 0.006 });
    }
    // On the bulkhead a pale cover, low and to the right, where the sun gets in; on that smooth tanks, each of which throws it
    // back from one spot. The rest is dark: boxes and pipes.
    try turned(m, "bare_metal", .along(.{ -0.95, -0.62, 0.16 }, .{ 1, 0, 0 }, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 1.22 }, .{ .x = 0.1, .r = 1.17, .round = 0.08 }, .{ .x = 0.2, .r = 0 } }, .{ .sides = 192, .tile = .{ 0.4, 0.4 }, .cell = 0.03, .relief = lining });
    for ([_][3]f32{ .{ -0.23, 0.04, 0.17 }, .{ -0.34, 0.72, 0.2 }, .{ -0.86, 0.3, 0.32 }, .{ 0.7, 1.2, 0.2 }, .{ 0.2, -0.9, 0.16 } }) |t| {
        try turned(m, "foil", .along(.{ -0.88, t[0], t[1] }, .{ 1, 0, 0 }, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = t[2] }, .{ .x = 0.12 + t[2], .r = t[2], .round = 0.98 * t[2] }, .{ .x = 0.12 + t[2], .r = 0 } }, .{ .sides = 96, .tile = .{ 0.6, 0.6 } });
    }
    // One wide and dull among them: the soft sheen round the bright spots.
    try turned(m, "bare_metal", .along(.{ -0.88, -0.98, 0.12 }, .{ 1, 0, 0 }, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 0.72 }, cap.arc(-0.39, 0, 0.9, std.math.pi - 0.9273, std.math.pi), .{ .x = 0.51, .r = 0 } }, .{ .sides = 128, .tile = .{ 0.4, 0.4 } });
    for (0..6) |i| {
        const a = scatter(i, 31, 0.2, 2.9);
        const away = scatter(i, 32, 0.9, 1.7);
        const wide = scatter(i, 33, 0.12, 0.33);
        try plate(m, "dark_metal", .{ .flat = .{ .at = .{ -0.93, away * @sin(a), away * @cos(a) }, .x = .{ 0, 0, 1 }, .y = .{ 0, 1, 0 }, .z = .{ 1, 0, 0 } } }, .{ 0, 0 }, .{ .size = .{ 1.4 * wide, wide }, .thick = 0.25, .corner = 0.03, .bevel = 0.01 });
    }

    // Panels round the ring, each with a double row of bolts at its joint and blocks of six near the rim.
    const head: machine.Bolt = .{ .radius = 0.0085, .high = 0.0105 };
    const outside = hoop(-1, 0, ring_r);
    for (0..6) |i| {
        const joint = 1.619 - 1.0972 * @as(f32, @floatFromInt(i));
        if (i % 2 == 0) try plate(m, "dull_panel", outside, .{ 0.485, joint - 0.5236 }, .{ .size = .{ 0.8, 2.63 }, .thick = 0.0015 });
        try plate(m, "white_panel", outside, .{ 0.485, joint }, .{ .size = .{ 0.8, 0.012 }, .thick = 0.004 });
        for ([_]f32{ 0.0214, -0.0214 }) |off| try bolts(m, "dark_metal", outside, .{ 0.084, joint + off }, .{ 0.834, joint + off }, 10, head);
        for (0..8) |k| {
            const a = joint - 0.0906 - 0.1296 * @as(f32, @floatFromInt(k));
            for ([_]f32{ 0.624, 0.69 }) |x| try bolts(m, "dark_metal", outside, .{ x, a + 0.0244 }, .{ x, a - 0.0244 }, 3, head);
        }
        const middle = joint - 0.5435;
        try machine.bolt(m, "dark_metal", outside, .{ 0.114, middle }, .{ .radius = 0.021, .high = 0.004 });
        try machine.bolt(m, "bare_metal", outside, .{ 0.114, middle }, .{ .radius = 0.012, .high = 0.013, .kind = .hex });
        for ([_]f32{ 0.016, -0.016 }) |off| {
            for ([_]f32{ 0.219, 0.3 }) |x| {
                try machine.bolt(m, "bare_metal", outside, .{ x, middle + off }, .{ .radius = 0.017, .high = 0.004 });
                try machine.bolt(m, "bare_metal", outside, .{ x, middle + off }, .{ .radius = 0.0085, .high = 0.01, .kind = .hex });
            }
            try bolts(m, "dark_metal", outside, .{ 0.381, middle + off }, .{ 0.621, middle + off }, 4, .{ .radius = 0.0075, .high = 0.008 });
        }
        // Single ones along the rim, and close together through the band.
        for ([_]f32{ 0.062, 0.035, -0.035, -0.062, -0.48, -0.51, -0.57, -0.6 }) |off| try machine.bolt(m, "dark_metal", outside, .{ 0.906, joint + off }, .{ .radius = 0.0075, .high = 0.006 });
        for ([_]f32{ -0.28, -0.81 }) |off| try machine.bolt(m, "dark_metal", outside, .{ 0.876, joint + off }, .{ .radius = 0.0075, .high = 0.006 });
        try bolts(m, "dark_metal", hoop(-1, 0, ring_r + 0.004), .{ 0.982, joint - 0.05 }, .{ 0.982, joint - 1.05 }, 34, .{ .radius = 0.0065, .high = 0.005, .sides = 10 });
        // Clips over the rim, two a panel, each with a loose end of wire.
        for ([_]f32{ 0, 0.5435 }) |off| {
            const rim = hoop(-1, 0, ring_r + 0.004);
            try plate(m, "bare_metal", rim, .{ 0.962, joint - off }, .{ .size = .{ 0.088, 0.075 }, .thick = 0.006, .corner = 0.006, .bevel = 0.002 });
            const a = rim.at(.{ 0.99, joint - off + 0.024 }, .{ 0, 0 }, 0.006).p;
            try wire(m, "yellow_tape", &.{ a, a + V{ 0.04, 0.004, 0.004 }, a + V{ 0.075, 0.016, 0.002 } }, 0.0016);
        }
    }
    // What is let into the panel that faces the camera and those beside it.
    try cover(m, outside, .{ 0.294, 0.36 }, .{ 0.42, 0.56 });
    const fairing = outside.at(.{ 0.1, 0.86 }, .{ 0, 0 }, -0.03);
    try turned(m, "white_panel", .along(fairing.p, .{ 1, 0, 0 }, fairing.n), &.{ .{ .x = 0, .r = 0 }, .{ .x = 0, .r = 0.17, .round = 0.02 }, .{ .x = 0.46, .r = 0.05, .round = 0.1 }, .{ .x = 0.52, .r = 0 } }, .{ .sides = 64, .tile = .{ 2, 2 } });
    try plate(m, "soot", outside, .{ 0.075, 0.82 }, .{ .size = .{ 0.05, 0.22 }, .thick = 0.15, .corner = 0.01, .bevel = 0.004 });
    // A bay with its frame, half in the shade.
    const bay = [2]f32{ 0.42, -0.9 };
    try plate(m, "grey_panel", outside, bay, .{ .size = .{ 0.76, 1.03 }, .thick = 0.014, .corner = 0.05, .bevel = 0.005 });
    try plate(m, "dark_metal", outside, .{ bay[0] - 0.03, bay[1] - 0.02 }, .{ .size = .{ 0.58, 0.84 }, .thick = 0.018, .corner = 0.02 });
    for ([_]f32{ -0.702, -0.735 }) |a| try bolts(m, "bare_metal", outside, .{ 0.084, a }, .{ 0.7, a }, 8, head);
    for ([_]f32{ 0.72, 0.772 }) |x| try bolts(m, "bare_metal", outside, .{ x, -0.71 }, .{ x, -1.09 }, 12, head);
    try fan(m, outside.stand(.{ 0.345, -0.891 }, 0.018), 0.1);
    try plate(m, "grey_panel", outside, .{ 0.56, -0.885 }, .{ .size = .{ 0.13, 0.13 }, .thick = 0.04, .corner = 0.012, .bevel = 0.004 });
    try plate(m, "soot", outside, .{ 0.56, -0.885 }, .{ .size = .{ 0.095, 0.095 }, .thick = 0.044, .corner = 0.01 });
    try machine.bolt(m, "bare_metal", outside, .{ 0.56, -0.885 }, .{ .radius = 0.025, .high = 0.06, .kind = .hex });
    for (0..26) |i| {
        const p = [2]f32{ scatter(i, 1, 0.13, 0.66), scatter(i, 2, -1.05, -0.76) };
        try plate(m, if (i % 3 == 0) "bare_metal" else "dark_metal", outside, p, .{ .size = .{ scatter(i, 3, 0.02, 0.1), scatter(i, 4, 0.02, 0.05) }, .thick = scatter(i, 5, 0.025, 0.05), .corner = 0.006, .bevel = 0.003 });
    }

    // The strip that joins ring and cone: dark, a bolt every hand's breadth, a pale mark at every third.
    try turned(m, "dark_metal", .{}, &.{ .{ .x = -0.975, .r = 2.44 }, .{ .x = -0.975, .r = 2.532, .round = 0.004 }, .{ .x = -0.905, .r = 2.532, .round = 0.004 }, .{ .x = -0.905, .r = 2.5 } }, .{ .sides = 256, .tile = .{ 0.4, 0.4 } });
    const strip = hoop(-1, 0, 2.532);
    for (0..50) |i| {
        const a = 0.09 + std.math.tau * @as(f32, @floatFromInt(i)) / 50;
        try plate(m, "white_panel", strip, .{ 0.06, a }, .{ .size = .{ 0.066, 0.006 }, .thick = 0.004 });
        try bolts(m, "bare_metal", strip, .{ 0.06, a + 0.018 }, .{ 0.06, a + 0.108 }, 4, .{ .radius = 0.0075, .high = 0.006 });
    }

    // The cone and what is fastened to it.
    try turned(m, "grey_panel", .{}, &.{ .{ .x = -1.33, .r = 1.95 }, .{ .x = -1.33, .r = 2.07, .round = 0.01 }, .{ .x = -0.97, .r = 2.47 } }, round);
    for (0..3) |i| {
        const a = 0.565 + std.math.tau / 3.0 * @as(f32, @floatFromInt(i));
        try plate(m, "thermal_cloth", cone, .{ 0.32, a }, .{ .size = .{ 0.36, 1.99 }, .thick = 0.02, .corner = 0.02, .bevel = 0.012, .cell = 0.005, .relief = folds, .tile = .{ 0.4, 0.4 } });
        // Below it, black film crumpled over whatever lies there.
        if (i != 1) try plate(m, "black_foil", cone, .{ 0.22, a - 1.52 }, .{ .size = .{ 0.4, 1.6 }, .thick = 0.05, .corner = 0.06, .bevel = 0.03, .cell = 0.012, .relief = lump, .tile = .{ 0.6, 0.6 } });
    }
    for (0..60) |i| try machine.bolt(m, "dark_metal", cone, .{ scatter(i, 6, 0.04, 0.5), scatter(i, 7, -0.62, 1.5) }, .{ .radius = 0.005, .high = 0.004 });
    for ([_]f32{ -0.005, -0.04 }) |a| try bolts(m, "dark_metal", cone, .{ 0.125, a }, .{ 0.255, a }, 3, .{ .radius = 0.007, .high = 0.006 });
    for ([_]f32{ 0.03, -0.075, -0.17, -0.31, -0.42 }) |a| try bolts(m, "dark_metal", cone, .{ 0.515, a + 0.02 }, .{ 0.515, a - 0.02 }, 4, .{ .radius = 0.005, .high = 0.005 });
    // A mark for cameras to find: a pale tray with a disc in it.
    const mark = [2]f32{ 0.4, -0.021 };
    try plate(m, "white_panel", cone, mark, .{ .size = .{ 0.2, 0.165 }, .thick = 0.045, .corner = 0.008, .bevel = 0.003 });
    for ([_]f32{ 1, -1 }) |side| {
        try plate(m, "white_panel", cone, .{ mark[0] + side * 0.085, mark[1] }, .{ .size = .{ 0.022, 0.165 }, .thick = 0.078, .corner = 0.004 });
        try plate(m, "white_panel", cone, .{ mark[0], mark[1] + side * 0.031 }, .{ .size = .{ 0.2, 0.022 }, .thick = 0.078, .corner = 0.004 });
    }
    try machine.bolt(m, "dark_metal", cone, mark, .{ .radius = 0.034, .high = 0.052 });
    try machine.bolt(m, "white_panel", cone, mark, .{ .radius = 0.02, .high = 0.06 });
    try plate(m, "soot", cone, .{ 0.52, mark[1] }, .{ .size = .{ 0.035, 0.2 }, .thick = 0.06, .corner = 0.006 });
    try plate(m, "dark_metal", cone, .{ 0.08, 0.108 }, .{ .size = .{ 0.17, 0.075 }, .thick = 0.06, .corner = 0.01, .bevel = 0.004 });
    try plate(m, "dark_metal", cone, .{ 0.03, -0.03 }, .{ .size = .{ 0.13, 0.12 }, .thick = 0.05, .corner = 0.01, .bevel = 0.004 });
    for ([_][2]f32{ .{ 0.32, -0.54 }, .{ 0.3, -0.64 } }) |p| {
        try plate(m, "dark_metal", cone, p, .{ .size = .{ 0.09, 0.09 }, .thick = 0.035, .corner = 0.006, .turn = 0.12 });
        try plate(m, "soot", cone, p, .{ .size = .{ 0.055, 0.05 }, .thick = 0.05, .corner = 0.006, .turn = 0.12 });
    }
    // Two thin wires side by side, tied down every hand's breadth.
    for ([_]f32{ -0.007, 0.007 }) |off| {
        try cable(m, off, &.{ .{ 0.305, 0.117 }, .{ 0.3, 0.06 }, .{ 0.308, 0 }, .{ 0.305, -0.08 }, .{ 0.315, -0.135 }, .{ 0.31, -0.19 }, .{ 0.31, -0.245 }, .{ 0.318, -0.285 }, .{ 0.322, -0.314 }, .{ 0.29, -0.345 }, .{ 0.325, -0.365 }, .{ 0.295, -0.414 }, .{ 0.25, -0.449 }, .{ 0.205, -0.475 }, .{ 0.275, -0.496 } });
        try cable(m, off, &.{ .{ 0.318, -0.288 }, .{ 0.262, -0.283 }, .{ 0.19, -0.3 }, .{ 0.185, -0.353 }, .{ 0.12, -0.41 }, .{ 0.06, -0.457 }, .{ 0.0, -0.49 } });
    }

    // The tank: riveted sheets below, a smooth cover above, rails along its joints.
    try turned(m, "tank_skin", .{}, &.{ .{ .x = -6, .r = 1.9 }, .{ .x = -6, .r = tank_r, .round = 0.01 }, .{ .x = -1.38, .r = tank_r, .round = 0.012 }, .{ .x = -1.38, .r = 1.9 } }, .{ .sides = 256, .tile = .{ 1.2868, 1.2 } });
    // Where the two meet it is dark: cloth deep in the joint, and a brown seal over the foot of the wall.
    try turned(m, "primer", .{}, &.{ .{ .x = -1.34, .r = 2.06 }, .{ .x = -1.33, .r = 2.09 }, .{ .x = -1.245, .r = 2.183, .round = 0.006 }, .{ .x = -1.235, .r = 2.17 } }, round);
    try turned(m, "thermal_cloth", .{}, &.{ .{ .x = -1.45, .r = 1.9 }, .{ .x = -1.42, .r = 1.95, .round = 0.02 }, .{ .x = -1.32, .r = 1.97, .round = 0.02 }, .{ .x = -1.3, .r = 1.9 } }, .{ .sides = 360, .tile = .{ 0.4, 0.4 }, .cell = 0.012, .relief = folded });
    for (0..4) |i| {
        const a = 0.47 + 0.5 * std.math.pi * @as(f32, @floatFromInt(i));
        try plate(m, if (i == 3) "dark_metal" else "warm_panel", tank, .{ 3.97, a + 0.01 }, .{ .size = .{ 1.17, 1.8 }, .thick = 0.004, .corner = 0.01, .tile = .{ 2, 2 } });
        for ([_]f32{ -0.443, -0.538 }) |off| try bolts(m, "bare_metal", tank, .{ 3.55, a + off }, .{ 4.42, a + off }, 6, .{ .radius = 0.007, .high = 0.008 });
        for ([_]f32{ 3.45, 4.55 }) |x| try bolts(m, "bare_metal", tank, .{ x, a - 0.35 }, .{ x, a + 0.4 }, 7, .{ .radius = 0.007, .high = 0.008 });
        // Rows of small rivets where something is fastened from within.
        for ([_]f32{ -0.33, 0.13, 0.33, -0.66 }) |off| for ([_]f32{ 3.52, 4.45 }) |x| for (0..9) |k| {
            const n: f32 = @floatFromInt(k % 3);
            try machine.bolt(m, "warm_panel", tank, .{ x + 0.025 * n - 0.01 * @as(f32, @floatFromInt(k / 3)), a + off + 0.012 * @as(f32, @floatFromInt(k / 3)) }, .{ .radius = 0.004, .high = 0.004, .sides = 8 });
        };
        for ([_]f32{ -0.469, 0.487 }) |off| {
            if (i == 3 and off > 0) continue;
            for ([_]f32{ 0.0135, -0.0275 }) |half| try plate(m, "white_panel", tank, .{ 3.915, a + off + half }, .{ .size = .{ 1.11, 0.05 }, .thick = 0.016, .corner = 0.004, .bevel = 0.003 });
            try plate(m, "white_panel", tank, .{ 4.54, a + off - 0.014 }, .{ .size = .{ 0.14, 0.2 }, .thick = 0.065, .corner = 0.035, .bevel = 0.008 });
        }
        for ([_]f32{ -0.31, 0.25, -0.68 }) |off| if (i != 3 or off < 0) try stub(m, tank.stand(.{ if (off > 0) 3.9 else 3.95, a + off }, 0));
        // The next bay, past a frame.
        try plate(m, "dark_metal", tank, .{ 3.3, a }, .{ .size = .{ 0.02, 3.1 }, .thick = 0.012, .corner = 0.004 });
        try plate(m, "warm_panel", tank, .{ 2.63, a }, .{ .size = .{ 1.3, 1.78 }, .thick = 0.02, .corner = 0.01 });
        for ([_]f32{ 0.36, 0.3 }) |off| try machine.bolt(m, "soot", tank, .{ 3.23, a + off }, .{ .radius = 0.05, .high = 0.026 });
    }

    // Thrusters under it: small ones out of a crumpled pod, a wide one in white cloth.
    for ([_]f32{ -0.82, 2.2 }) |a| {
        try plate(m, "black_foil", tank, .{ 4.55, a }, .{ .size = .{ 0.42, 0.44 }, .thick = 0.17, .corner = 0.08, .bevel = 0.06, .cell = 0.012, .relief = lump, .tile = .{ 0.6, 0.6 } });
        try plate(m, "warm_panel", tank, .{ 4.42, a + 0.05 }, .{ .size = .{ 0.024, 0.3 }, .thick = 0.4, .corner = 0.01, .turn = 0.2 });
        for ([_]f32{ 0.075, -0.045 }) |off| {
            const p = tank.at(.{ 4.6, a + off }, .{ 0, 0 }, 0.25);
            try bell(m, .along(p.p, V{ 0.75, 0, 0 } + p.n * space.splat(0.66), .{ 0, 0, 1 }), 0.055);
        }
        const wide = tank.stand(.{ 4.06, a - 0.11 }, 0);
        try plate(m, "dark_metal", tank, .{ 4.06, a - 0.1 }, .{ .size = .{ 0.5, 0.34 }, .thick = 0.06, .corner = 0.03, .bevel = 0.01 });
        // Sewn from flat pieces.
        try turned(m, "rose_cloth", wide, &.{ .{ .x = 0, .r = 0.11 }, .{ .x = 0.05, .r = 0.13, .round = 0.01 }, .{ .x = 0.27, .r = 0.22, .round = 0.02 }, .{ .x = 0.6, .r = 0.205 } }, .{ .sides = 128, .tile = .{ 0.4, 0.4 }, .cell = 0.01, .relief = sleeve });
        try turned(m, "yellow_tape", wide, &.{ .{ .x = 0.59, .r = 0.206 }, .{ .x = 0.635, .r = 0.21, .round = 0.004 }, .{ .x = 0.635, .r = 0.17 } }, .{ .sides = 128, .tile = .{ 0.2, 0.2 }, .cell = 0.02, .relief = eightSided });
        try turned(m, "soot", wide, &.{ .{ .x = 0.63, .r = 0.18 }, .{ .x = 0.4, .r = 0.08, .round = 0.05 }, .{ .x = 0.4, .r = 0 } }, .{ .sides = 48 });
    }
}

/// A round grille, `r` wide: three hoops, four spokes and a hub.
fn fan(m: *Mesh, place: Place, r: f32) !void {
    for ([_]f32{ 1, 0.72, 0.44 }) |s| {
        var hoops: [33]V = undefined;
        for (&hoops, 0..) |*p, i| {
            const a = std.math.tau * @as(f32, @floatFromInt(i)) / 32;
            p.* = place.point(.{ 0.012, s * r * @sin(a), s * r * @cos(a) });
        }
        try wire(m, "bare_metal", &hoops, 0.006);
    }
    for (0..4) |i| {
        const a = std.math.pi * @as(f32, @floatFromInt(i)) / 4;
        const end = V{ 0, r * @sin(a), r * @cos(a) };
        try wire(m, "bare_metal", &.{ place.point(V{ 0.012, 0, 0 } - end), place.point(V{ 0.012, 0, 0 } + end) }, 0.004);
    }
    try turned(m, "bare_metal", place, &.{ .{ .x = 0, .r = 0.2 * r }, .{ .x = 0.02, .r = 0.2 * r, .round = 0.004 }, .{ .x = 0.02, .r = 0 } }, .{ .sides = 24, .tile = .{ 0.4, 0.4 } });
}

/// A cover let into a skin, with a screw every so often along its edge.
fn cover(m: *Mesh, on: Skin, centre: [2]f32, size: [2]f32) !void {
    try plate(m, "soot", on, centre, .{ .size = .{ size[0] + 0.007, size[1] + 0.007 }, .thick = 0.0022, .corner = 0.033 });
    try plate(m, "dull_panel", on, centre, .{ .size = size, .thick = 0.0055, .corner = 0.03 });
    const x = 0.5 * size[0] - 0.022;
    const a = (0.5 * size[1] - 0.022) / ring_r;
    for ([_]f32{ -1, 1 }) |side| {
        try bolts(m, "dark_metal", on, .{ centre[0] - x, centre[1] + side * a }, .{ centre[0] + x, centre[1] + side * a }, 3, .{ .radius = 0.0075, .high = 0.0105 });
        try bolts(m, "dark_metal", on, .{ centre[0] + side * x, centre[1] - 0.33 * a }, .{ centre[0] + side * x, centre[1] + 0.33 * a }, 2, .{ .radius = 0.0075, .high = 0.0105 });
    }
}

/// A release post: a square sleeve on a foot, out of it a dark metal head with a ball and a pin across.
fn stub(m: *Mesh, place: Place) !void {
    const on: Skin = .{ .flat = .{ .at = place.at, .x = place.y, .y = place.z, .z = place.x } };
    try plate(m, "warm_panel", on, .{ -0.01, 0 }, .{ .size = .{ 0.14, 0.115 }, .thick = 0.035, .corner = 0.01, .bevel = 0.005 });
    try plate(m, "thermal_cloth", on, .{ 0, 0 }, .{ .size = .{ 0.098, 0.092 }, .thick = 0.165, .corner = 0.022, .bevel = 0.012, .tile = .{ 0.4, 0.4 } });
    try turned(m, "old_brass", place, &.{ .{ .x = 0.16, .r = 0.021 }, .{ .x = 0.188, .r = 0.021, .round = 0.003 }, .{ .x = 0.188, .r = 0.04, .round = 0.002 }, .{ .x = 0.204, .r = 0.04, .round = 0.002 }, .{ .x = 0.204, .r = 0.024, .round = 0.003 }, .{ .x = 0.235, .r = 0.03, .round = 0.02 }, .{ .x = 0.235, .r = 0.013, .round = 0.002 }, .{ .x = 0.21, .r = 0 } }, .{ .sides = 32, .tile = .{ 0.4, 0.4 } });
    const head = place.at + place.x * space.splat(0.196);
    try wire(m, "old_brass", &.{ head - place.y * space.splat(0.068), head + place.y * space.splat(0.068) }, 0.0045);
    try wire(m, "warm_panel", &.{ place.point(.{ 0.02, -0.062, 0.02 }), place.point(.{ 0.12, -0.066, 0.02 }), place.point(.{ 0.17, -0.04, 0.015 }) }, 0.0045);
}

/// A small rocket's bell, its mouth towards x, `r` wide there.
fn bell(m: *Mesh, place: Place, r: f32) !void {
    try turned(m, "bare_metal", place, &.{ .{ .x = -2 * r, .r = 0.9 * r }, .{ .x = -0.6 * r, .r = 0.45 * r, .round = 0.5 * r }, .{ .x = 1.6 * r, .r = r }, .{ .x = 1.62 * r, .r = 0.97 * r } }, .{ .sides = 40, .tile = .{ 0.4, 0.4 } });
    try turned(m, "soot", place, &.{ .{ .x = 1.62 * r, .r = 0.97 * r }, .{ .x = -0.4 * r, .r = 0.4 * r, .round = 0.3 * r }, .{ .x = -0.6 * r, .r = 0 } }, .{ .sides = 40 });
}

fn wire(m: *Mesh, name: []const u8, points: []const V, r: f32) !void {
    const radii: [64]f32 = @splat(r);
    try m.tube(name, points, radii[0..points.len], 8, 3);
}

/// A thin wire along the cone, `beside` metres off the line, tied down at each point.
fn cable(m: *Mesh, beside: f32, points: []const [2]f32) !void {
    var line: [64]V = undefined;
    const steps = 4;
    var n: usize = 0;
    for (0..points.len - 1) |i| for (0..steps) |k| {
        const t = @as(f32, @floatFromInt(k)) / steps;
        const p = [4][2]f32{ points[i -| 1], points[i], points[i + 1], points[@min(i + 2, points.len - 1)] };
        var q: [2]f32 = undefined;
        for (&q, 0..) |*c, j| c.* = p[1][j] + 0.5 * t * (p[2][j] - p[0][j] + t * (2 * p[0][j] - 5 * p[1][j] + 4 * p[2][j] - p[3][j] + t * (3 * (p[1][j] - p[2][j]) + p[3][j] - p[0][j])));
        line[n] = cone.at(q, .{ beside, 0 }, 0.007).p;
        n += 1;
    };
    line[n] = cone.at(points[points.len - 1], .{ beside, 0 }, 0.007).p;
    try wire(m, "soot", line[0 .. n + 1], 0.002);
    if (beside > 0) for (points) |p| try plate(m, "soot", cone, p, .{ .size = .{ 0.024, 0.014 }, .thick = 0.01, .corner = 0.005, .bevel = 0.003 });
}

/// The capsule's outline: a ball's cap for a base, a shoulder, a cone. Found by fitting its silhouette.
const cap = struct {
    /// The base: a ball about a point `middle` along the axis, from `hand` radians on straight out to its edge.
    const ball = 6.04;
    const middle = ball - 0.722;
    const hand = std.math.asin(@as(f32, 2.0 / ball));
    const edge = out(2.445);
    const shoulder = 0.357;
    const widest = 2.51;
    const slope = 28.85 * std.math.rad_per_deg;
    /// Its skin is rounded less than that, about a point `rim_x` along the axis, and ends in a crease where the cone begins.
    const rim = 0.58;
    const rim_x = 0.0418;
    const crease = 103 * std.math.rad_per_deg;
    /// Radians round the shoulder at which its skin begins.
    const turn = 62.6 * std.math.rad_per_deg;
    const tip = 2.83;

    /// On the straight part of the base, `r` from the axis.
    fn out(r: f32) Corner {
        return .{ .x = middle - ball * @cos(hand) + (r - 2) * @tan(hand), .r = r };
    }
    fn on(centre: f32, off: f32, r: f32, a: f32) Corner {
        return .{ .x = centre - r * @cos(a), .r = off + r * @sin(a) };
    }
    /// The corner that `r`'s arc from `a` to `b` rounds off.
    fn arc(centre: f32, off: f32, r: f32, a: f32, b: f32) Corner {
        var c = on(centre, off, r / @cos(0.5 * (b - a)), 0.5 * (a + b));
        c.round = r;
        return c;
    }
};

fn capsule(m: *Mesh) !void {
    const out = cap.widest - cap.shoulder;
    const lip = cap.edge;
    const top = cap.on(0, out, cap.shoulder, 0.5 * std.math.pi + cap.slope);
    const rim = cap.on(cap.rim_x, cap.widest - cap.rim, cap.rim, cap.crease);
    const end: Corner = .{ .x = cap.tip, .r = top.r - (cap.tip - top.x) * @tan(cap.slope) };
    try turned(m, "mirror_tape", .{}, &.{
        .{ .x = cap.middle - cap.ball, .r = 0 },
        cap.arc(cap.middle, 0, cap.ball, 0, cap.hand),
        lip,
        .{ .x = lip.x + 0.012, .r = lip.r - 0.012 },
    }, .{ .sides = 384, .tile = .{ 2, 2 }, .face = true });
    try turned(m, "dark_tape", .{}, &.{ .{ .x = lip.x + 0.012, .r = lip.r - 0.012 }, .{ .x = lip.x + 0.004, .r = lip.r + 0.0015, .round = 0.004 }, cap.arc(cap.rim_x, cap.widest - cap.rim, cap.rim, cap.turn, cap.crease), rim, .{ .x = rim.x + 0.006, .r = top.r - 0.01 } }, .{ .sides = 384, .tile = .{ 2, 2 } });
    // Thin edges, near flush: a bright one where it begins, a dark one where the cone takes over.
    try turned(m, "satin_metal", .{}, &.{ .{ .x = lip.x + 0.004, .r = lip.r - 0.011 }, .{ .x = lip.x - 0.0035, .r = lip.r - 0.0085, .round = 0.0005 }, .{ .x = lip.x - 0.0005, .r = lip.r + 0.0015, .round = 0.0005 }, .{ .x = lip.x + 0.008, .r = lip.r + 0.005 } }, .{ .sides = 384, .tile = .{ 0.7, 0.7 } });
    try turned(m, "dark_metal", .{}, &.{ .{ .x = rim.x - 0.002, .r = rim.r - 0.002 }, .{ .x = rim.x - 0.001, .r = rim.r + 0.0015, .round = 0.0005 }, .{ .x = rim.x + 0.008, .r = rim.r + 0.001, .round = 0.0005 }, .{ .x = rim.x + 0.012, .r = top.r - 0.01 } }, .{ .sides = 384, .tile = .{ 0.4, 0.4 } });
    const side: Skin = .{ .round = .{ .from = top, .to = end } };
    // Its skin: large panels, each of tiles of one kind, over a dark body that shows in the gaps.
    const deep = 0.012;
    const under = [2]Corner{ .{ .x = top.x - deep * @sin(cap.slope), .r = top.r - deep * @cos(cap.slope) }, .{ .x = end.x - deep * @sin(cap.slope), .r = end.r - deep * @cos(cap.slope) } };
    const body: Skin = .{ .round = .{ .from = under[0], .to = under[1] } };
    try turned(m, "soot", .{}, &under, .{ .sides = 256 });
    try turned(m, "dark_tiles", .{}, &.{ .{ .x = end.x - 0.03, .r = end.r + 0.0165 }, .{ .x = end.x, .r = end.r, .round = 0.02 }, .{ .x = end.x, .r = 0.6, .round = 0.02 }, .{ .x = end.x - 0.3, .r = 0.55 }, .{ .x = end.x - 0.3, .r = 0 } }, .{ .sides = 256, .tile = .{ 2.4, 2.4 } });
    const stops = [_]f32{ 0.012, 0.843, 2.06, 2.92 };
    for (0..6) |i| for (stops[0..3], stops[1..], 0..) |from, to, k| {
        const joint = -0.012 + std.math.tau / 6.0 * (@as(f32, @floatFromInt(i)) + 0.5); // its middle
        const kind = switch (i) {
            0 => ([_][]const u8{ "blue_tiles", "navy_tiles", "teal_tiles" })[k],
            5 => ([_][]const u8{ "grey_tiles", "murky_tiles", "murky_tiles" })[k],
            else => ([_][]const u8{ "navy_tiles", "dark_tiles", "blue_tiles" })[(i + k) % 3],
        };
        const half = 0.5 * (from + to);
        const wide = std.math.tau / 6.0 * (under[0].r - half * @sin(cap.slope));
        try plate(m, kind, body, .{ half, joint }, .{ .size = .{ to - from - 0.009, wide - 0.009 }, .thick = deep, .corner = 0.004, .bevel = 0.002, .cell = 0.05, .tile = .{ 2.4, 2.4 } });
    };

    // The pads through which it was held: very flat cones on the curved base, so that each mirrors in wedges, with a hole and
    // what is left of a bolt.
    for ([_]f32{ -0.01, 0.88, -0.89, -1.78, 1.77 }) |a| {
        const n = V{ -@cos(cap.hand), @sin(cap.hand) * @sin(a), @sin(cap.hand) * @cos(a) };
        const p = cap.out(2.12);
        const place: Place = .along(V{ p.x, p.r * @sin(a), p.r * @cos(a) } - n * space.splat(0.004), n, .{ 1, 0, 0 });
        try turned(m, "turned_metal", place, &.{ .{ .x = -0.02, .r = 0.345 }, .{ .x = -0.003, .r = 0.345, .round = 0.001 }, .{ .x = 0.055, .r = 0.112, .round = 0.002 }, .{ .x = 0.008, .r = 0.107 } }, .{ .sides = 128, .tile = .{ 0.7, 0.7 }, .face = true });
        try turned(m, "slate_panel", place, &.{ .{ .x = 0.045, .r = 0.1085 }, .{ .x = 0.0065, .r = 0.106 }, .{ .x = 0.007, .r = 0.034 } }, .{ .sides = 64 });
        try turned(m, "satin_metal", place, &.{ .{ .x = 0.007, .r = 0.05 }, .{ .x = 0.014, .r = 0.048, .round = 0.002 }, .{ .x = 0.014, .r = 0.034, .round = 0.002 }, .{ .x = 0.028, .r = 0.032, .round = 0.004 }, .{ .x = 0.028, .r = 0 } }, .{ .sides = 64, .tile = .{ 0.4, 0.4 } });
    }

    // Small squares of duller tape round the shoulder, stuck on by hand: one stretch of them is left and a few strays, and no
    // two lie quite alike, so each takes the sun at another moment. Where the cone begins a row of studs.
    for (0..174) |i| {
        if ((i < 3 or i > 16) and scatter(i, 71, 0, 1) < 0.85) continue;
        const a = std.math.tau * (@as(f32, @floatFromInt(i)) + scatter(i, 72, -0.09, 0.09)) / 174;
        const p = cap.on(cap.rim_x, cap.widest - cap.rim, cap.rim, 1.325 + scatter(i, 73, -0.004, 0.004));
        const lean = 1.325 + scatter(i, 74, -0.07, 0.07);
        const facing = Skin{ .round = .{ .from = .{ .x = p.x - @sin(lean), .r = p.r - @cos(lean) }, .to = p } };
        try plate(m, if (scatter(i, 78, 0, 1) < 0.6) "satin_metal" else "slate_panel", facing, .{ 1, a }, .{ .size = .{ scatter(i, 75, 0.022, 0.028), scatter(i, 76, 0.024, 0.031) }, .thick = 0.006, .corner = 0.003, .bevel = 0.001, .turn = scatter(i, 77, -0.06, 0.06) });
    }
    // Along its joints small dark plugs on either side, and pairs of screws down the hoops.
    for (0..6) |i| {
        const joint = -0.012 + std.math.tau / 6.0 * @as(f32, @floatFromInt(i));
        for ([_]f32{ 0.022, -0.024 }) |off| for (0..28) |k| {
            const x = 0.06 + 0.07 * @as(f32, @floatFromInt(k));
            const a = joint + off * (1 + 0.25 * x);
            if (x < 0.84 or off < 0) {
                try plate(m, "soot", side, .{ x, a }, .{ .size = .{ 0.036, 0.034 }, .thick = 0.004, .corner = 0.004 });
            } else for ([_]f32{ -0.012, 0.012 }) |b| try machine.bolt(m, "slate_panel", side, .{ x + b, a }, .{ .radius = 0.008, .high = 0.005, .sides = 10 });
        };
        for ([_]f32{ 0.8, 0.886, 2.017, 2.103 }) |x| for (0..26) |k| {
            const a = joint + std.math.pi / 6.0 + 0.0385 * (@as(f32, @floatFromInt(k)) - 12.5);
            if (k % 5 == 3) try machine.bolt(m, "slate_panel", side, .{ x, a }, .{ .radius = 0.009, .high = 0.005, .sides = 10 }) else try plate(m, "soot", side, .{ x, a }, .{ .size = .{ 0.022, 0.03 }, .thick = 0.004, .corner = 0.003 });
        };
    }

    // The hatch, its pale frame, and what is on it.
    const hatch = [2]f32{ 1.493, 0.476 };
    try plate(m, "satin_metal", side, hatch, .{ .size = .{ 1.074, 1.092 }, .thick = 0.012, .corner = 0.18, .bevel = 0.003, .cell = 0.05, .tile = .{ 0.4, 0.4 } });
    try plate(m, "dark_tiles", side, hatch, .{ .size = .{ 1.044, 1.065 }, .thick = 0.015, .corner = 0.155, .bevel = 0.003, .cell = 0.05, .tile = .{ 2.4, 2.4 } });
    const on = struct {
        /// The hatch's own face, for what lies on it.
        fn face(s: Skin) Skin {
            var up = s;
            const by = [2]f32{ 0.0145 * @sin(cap.slope), 0.0145 * @cos(cap.slope) };
            up.round.from = .{ .x = up.round.from.x + by[0], .r = up.round.from.r + by[1] };
            up.round.to = .{ .x = up.round.to.x + by[0], .r = up.round.to.r + by[1] };
            return up;
        }
    }.face(side);
    // A window without light behind it, in a pale rim.
    const window = on.stand(.{ 1.553, 0.484 }, 0);
    try turned(m, "dark_metal", window, &.{ .{ .x = 0, .r = 0.11 }, .{ .x = 0.014, .r = 0.106, .round = 0.004 }, .{ .x = 0.014, .r = 0.092, .round = 0.003 }, .{ .x = 0.003, .r = 0.09 } }, .{ .sides = 64, .tile = .{ 0.4, 0.4 } });
    try turned(m, "black_glass", window, &.{ .{ .x = 0.004, .r = 0.09 }, .{ .x = 0.0045, .r = 0 } }, .{ .sides = 64 });
    // A wheel to open it by, marks set round that, a lever over it.
    const wheel = on.stand(.{ 1.29, 0.5 }, 0.03);
    var hoops: [33]V = undefined;
    for (&hoops, 0..) |*p, i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 32;
        p.* = wheel.point(.{ 0, 0.07 * @sin(a), 0.07 * @cos(a) });
    }
    try wire(m, "dark_metal", &hoops, 0.009);
    try machine.bolt(m, "satin_metal", on, .{ 1.29, 0.5 }, .{ .radius = 0.024, .high = 0.05, .kind = .hex });
    for (0..12) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 12;
        const away = scatter(i, 45, 0.13, 0.17);
        const p = [2]f32{ 1.277 + away * @cos(a), 0.369 + away / 1.85 * @sin(a) };
        try plate(m, if (i % 3 == 0) "white_panel" else "slate_panel", on, p, .{ .size = .{ scatter(i, 41, 0.012, 0.045), scatter(i, 42, 0.008, 0.03) }, .thick = 0.006, .corner = 0.003, .turn = a + scatter(i, 44, -0.7, 0.7) });
        if (i % 2 == 0) try machine.bolt(m, "satin_metal", on, .{ 1.277 + 0.105 * @cos(a), 0.369 + 0.105 / 1.85 * @sin(a) }, .{ .radius = 0.009, .high = 0.014 });
    }
    const lever = [3]V{ on.at(.{ 1.31, 0.592 }, .{ 0, 0 }, 0.03).p, on.at(.{ 1.44, 0.62 }, .{ 0, 0 }, 0.04).p, on.at(.{ 1.6, 0.66 }, .{ 0, 0 }, 0.03).p };
    try wire(m, "satin_metal", &lever, 0.016);
    for (0..5) |i| try plate(m, if (i % 2 == 0) "white_panel" else "satin_metal", on, .{ 1.48 + 0.036 * @as(f32, @floatFromInt(i)), 0.63 + 0.008 * @as(f32, @floatFromInt(i)) }, .{ .size = .{ 0.026, scatter(i, 43, 0.05, 0.11) }, .thick = 0.03, .corner = 0.004, .turn = 0.2 });
    for (0..46) |i| {
        const p = [2]f32{ hatch[0] + scatter(i, 11, -0.44, 0.44), hatch[1] + scatter(i, 12, -0.25, 0.24) };
        if (i % 5 == 0) try plate(m, "dark_metal", on, p, .{ .size = .{ scatter(i, 13, 0.03, 0.11), 0.02 }, .thick = 0.014, .corner = 0.004, .turn = scatter(i, 14, -0.6, 0.6) }) else try machine.bolt(m, if (i % 3 == 0) "white_panel" else "slate_panel", on, p, .{ .radius = scatter(i, 13, 0.006, 0.013), .high = 0.01 });
    }
    // Screws right round its edge.
    for ([_]f32{ -0.482, 0.482 }) |x| try bolts(m, "slate_panel", on, .{ hatch[0] + x, hatch[1] - 0.19 }, .{ hatch[0] + x, hatch[1] + 0.19 }, 11, .{ .radius = 0.007, .high = 0.006 });
    for ([_]f32{ -0.262, 0.262 }) |a| try bolts(m, "slate_panel", on, .{ hatch[0] - 0.36, hatch[1] + a }, .{ hatch[0] + 0.36, hatch[1] + a }, 11, .{ .radius = 0.007, .high = 0.006 });
    try plate(m, "yellow_tape", on, .{ 1.235, 0.625 }, .{ .size = .{ 0.09, 0.22 }, .thick = 0.012, .corner = 0.006, .turn = -0.24 });
    try plate(m, "yellow_tape", on, .{ 1.123, 0.495 }, .{ .size = .{ 0.105, 0.165 }, .thick = 0.014, .corner = 0.006 });

    // Two small jets in a grey block, ports, a copper plug, and the wide jet at the front.
    const jets = [2]f32{ 0.6, 0.469 };
    try plate(m, "slate_panel", side, jets, .{ .size = .{ 0.3, 0.385 }, .thick = 0.012, .corner = 0.13, .bevel = 0.008, .cell = 0.03 });
    for ([_]f32{ 0.04, -0.041 }) |off| try dish(m, side.stand(.{ jets[0] - 0.09 * off, jets[1] + off }, 0.01), 0.07, 0.04);
    for ([_][2]f32{ .{ 0.192, 0.136 }, .{ 0.42, -0.25 }, .{ 1.1, -0.62 } }) |p| {
        try plate(m, "slate_panel", side, p, .{ .size = .{ 0.13, 0.105 }, .thick = 0.012, .corner = 0.03 });
        try plate(m, "soot", side, p, .{ .size = .{ 0.095, 0.075 }, .thick = 0.014, .corner = 0.02 });
        try machine.bolt(m, "slate_panel", side, .{ p[0] + 0.02, p[1] - 0.012 }, .{ .radius = 0.014, .high = 0.025 });
    }
    try plate(m, "soot", side, .{ 0.538, 0.186 }, .{ .size = .{ 0.13, 0.1 }, .thick = 0.008, .corner = 0.01 });
    try machine.bolt(m, "slate_panel", side, .{ 0.538, 0.186 }, .{ .radius = 0.017, .high = 0.014 });
    try machine.bolt(m, "old_brass", side, .{ 0.323, -0.012 }, .{ .radius = 0.034, .high = 0.02 });
    try plate(m, "soot", side, .{ 0.44, -0.05 }, .{ .size = .{ 0.17, 0.07 }, .thick = 0.004, .corner = 0.01, .turn = -0.3 });
    // The wide one is a long pocket: black above, where it looks away from the sun, its floor lit.
    try plate(m, "dark_tiles", side, .{ 2.45, -0.03 }, .{ .size = .{ 0.68, 0.3 }, .thick = 0.012, .corner = 0.15, .bevel = 0.01, .cell = 0.03, .tile = .{ 2.4, 2.4 } });
    try plate(m, "soot", side, .{ 2.45, -0.03 }, .{ .size = .{ 0.62, 0.245 }, .thick = 0.014, .corner = 0.12, .cell = 0.03 });
    try plate(m, "slate_panel", side, .{ 2.45, -0.077 }, .{ .size = .{ 0.59, 0.115 }, .thick = 0.02, .corner = 0.057, .bevel = 0.012, .cell = 0.03 });

    // On the far side: where the cables went in, dark ports in rims, plugs, and a window.
    const plug = [2]f32{ 0.4, 2.46 };
    try plate(m, "slate_panel", side, plug, .{ .size = .{ 0.38, 0.6 }, .thick = 0.005, .corner = 0.07, .bevel = 0.002, .cell = 0.05 });
    try plate(m, "satin_metal", side, plug, .{ .size = .{ 0.37, 0.59 }, .thick = 0.006, .corner = 0.07, .bevel = 0.002, .cell = 0.05, .tile = .{ 0.4, 0.4 } });
    for (0..70) |i| {
        const p = [2]f32{ plug[0] + scatter(i, 61, -0.14, 0.14), plug[1] + scatter(i, 62, -0.1, 0.1) };
        try machine.bolt(m, if (i % 5 == 0) "slate_panel" else "satin_metal", side, p, .{ .radius = scatter(i, 63, 0.005, 0.014), .high = scatter(i, 64, 0.016, 0.022) });
    }
    for ([_][2]f32{ .{ 0.6, 2.73 }, .{ 0.565, 2.998 }, .{ 1.425, 2.987 } }, [_][2]f32{ .{ 0.28, 0.21 }, .{ 0.24, 0.17 }, .{ 0.16, 0.13 } }) |p, size| {
        try plate(m, "slate_panel", side, p, .{ .size = size, .thick = 0.012, .corner = 0.5 * size[1], .bevel = 0.008, .cell = 0.03 });
        try plate(m, "soot", side, p, .{ .size = .{ size[0] - 0.045, size[1] - 0.045 }, .thick = 0.014, .corner = 0.5 * size[1] - 0.023, .cell = 0.03 });
        try plate(m, "satin_metal", side, .{ p[0] - 0.02, p[1] + 0.01 }, .{ .size = .{ 0.45 * size[0], 0.4 * size[1] }, .thick = 0.018, .corner = 0.2 * size[1], .bevel = 0.004 });
    }
    for ([_][3]f32{ .{ 0.144, 2.624, 0.024 }, .{ 0.258, 2.876, 0.026 }, .{ 1.157, 2.734, 0.034 }, .{ 1.172, 2.619, 0.03 }, .{ 0.9, 2.86, 0.02 } }) |p|
        try machine.bolt(m, "soot", side, .{ p[0], p[1] }, .{ .radius = p[2], .high = 0.006 });
    // The window: two panes that lean, in a frame of paler tiles.
    try plate(m, "teal_tiles", side, .{ 1.66, 2.42 }, .{ .size = .{ 0.95, 0.66 }, .thick = 0.02, .corner = 0.09, .bevel = 0.006, .turn = 0.3, .cell = 0.05, .tile = .{ 2.4, 2.4 } });
    for ([_][2]f32{ .{ 1.4, 2.38 }, .{ 1.87, 2.46 } }, [_][2]f32{ .{ 0.17, 0.6 }, .{ 0.34, 0.5 } }, [_]f32{ -0.26, -0.5 }) |p, size, lean| {
        try plate(m, "soot", side, p, .{ .size = .{ size[0] + 0.03, size[1] + 0.03 }, .thick = 0.022, .corner = 0.05, .turn = lean, .cell = 0.05 });
        try plate(m, "black_glass", side, p, .{ .size = size, .thick = 0.024, .corner = 0.04, .turn = lean, .cell = 0.05 });
    }
    for ([_][2]f32{ .{ 1.34, 2.926 }, .{ 1.96, 2.988 } }, [_][2]f32{ .{ 0.33, 0.36 }, .{ 0.5, 0.42 } }) |p, size|
        try plate(m, "dark_tiles", side, p, .{ .size = size, .thick = 0.006, .corner = 0.02, .cell = 0.05, .tile = .{ 2.4, 2.4 } });
    // A hatch in a thin bright line, hoops of pale fillers between the tiles across it, screws strewn about.
    try plate(m, "satin_metal", side, .{ 0.52, 3.52 }, .{ .size = .{ 0.57, 1.16 }, .thick = 0.006, .corner = 0.15, .cell = 0.05 });
    try plate(m, "navy_tiles", side, .{ 0.52, 3.52 }, .{ .size = .{ 0.556, 1.146 }, .thick = 0.008, .corner = 0.143, .cell = 0.05, .tile = .{ 2.4, 2.4 } });
    for (0..5) |i| for (0..44) |k| {
        const n = 44 * i + k;
        if (scatter(n, 81, 0, 1) < 0.1 + 0.007 * @as(f32, @floatFromInt(k))) continue;
        const p = [2]f32{ 0.13 + 0.215 * @as(f32, @floatFromInt(i)), 2.96 + 0.02 * @as(f32, @floatFromInt(i % 3)) + 0.0155 * @as(f32, @floatFromInt(k)) };
        try plate(m, "satin_metal", side, p, .{ .size = .{ 0.026, scatter(n, 82, 0.02, 0.026) }, .thick = 0.013, .corner = 0.002 });
    };
    for (0..70) |i| try machine.bolt(m, "bare_metal", side, .{ scatter(i, 83, 0.1, 1.5), scatter(i, 84, 2.9, 3.62) }, .{ .radius = scatter(i, 85, 0.007, 0.012), .high = 0.018 });

    // A field of dark boxes behind a trellis of thin pale rails.
    const field = [4]f32{ 1.51, 2.06, -0.45, -0.03 };
    for ([_]f32{ 0, 0.34, 1 }) |t| try plate(m, "slate_panel", side, .{ std.math.lerp(field[0], field[1], t), 0.5 * (field[2] + field[3]) }, .{ .size = .{ 0.011, 0.72 }, .thick = 0.012, .corner = 0.002 });
    for (0..9) |i| {
        const a = std.math.lerp(field[2], field[3], (@as(f32, @floatFromInt(i)) + 0.5) / 9);
        try plate(m, "slate_panel", side, .{ field[0] + 0.095, a }, .{ .size = .{ 0.2, 0.01 }, .thick = 0.014, .corner = 0.002, .turn = scatter(i, 51, -0.45, -0.1) });
        if (i % 2 == 0) try plate(m, "slate_panel", side, .{ field[1] - 0.09, a }, .{ .size = .{ 0.18, 0.009 }, .thick = 0.014, .corner = 0.002, .turn = scatter(i, 52, -0.3, 0.7) });
        try plate(m, "slate_panel", side, .{ field[0] + 0.19 + scatter(i, 53, 0, 0.3), a }, .{ .size = .{ 0.01, scatter(i, 54, 0.05, 0.16) }, .thick = 0.012, .corner = 0.002 });
        for (0..4) |k| {
            const n = 4 * i + k;
            if (scatter(n, 55, 0, 1) < 0.7) try plate(m, if (n % 5 == 0) "slate_panel" else "soot", side, .{ field[0] + 0.07 + 0.135 * @as(f32, @floatFromInt(k)), a }, .{ .size = .{ scatter(n, 56, 0.05, 0.11), scatter(n, 57, 0.03, 0.065) }, .thick = scatter(n, 58, 0.005, 0.01), .corner = 0.005 });
        }
    }
    // Three more loose pieces of it beside.
    for (0..3) |i| {
        const p = [2]f32{ 1.36 + 0.05 * @as(f32, @floatFromInt(i)), -0.27 - 0.03 * @as(f32, @floatFromInt(i)) };
        try plate(m, "slate_panel", side, p, .{ .size = .{ 0.1, 0.01 }, .thick = 0.012, .corner = 0.002, .turn = scatter(i, 59, -0.5, 0.5) });
        try plate(m, "slate_panel", side, p, .{ .size = .{ 0.01, 0.13 }, .thick = 0.012, .corner = 0.002 });
    }
}

/// The arm that carries the cables over the joint, and swings away before the two part: a shallow box, open below. x runs along
/// it from its hinge, z out from the craft; its face is as round as the craft.
fn arm(m: *Mesh) !void {
    const long = 1.056;
    const wide = 0.73;
    const deep = 0.28;
    const face_r = 2.73;
    const middle: Place = .{ .at = .{ 0, 0, -face_r } };
    const inner: Skin = .{ .round = .{ .place = middle, .from = .{ .x = 0, .r = face_r - deep }, .to = .{ .x = long, .r = face_r - deep } } };
    const face: Skin = .{ .round = .{ .place = middle, .from = .{ .x = 0, .r = face_r }, .to = .{ .x = long, .r = face_r } } };
    try plate(m, "dull_panel", inner, .{ 0.5 * long, 0 }, .{ .size = .{ long, wide }, .thick = deep, .corner = 0.01, .bevel = 0.006, .cell = 0.05 });
    // A doubler at the free end, and studs round the edge.
    try plate(m, "white_panel", face, .{ 0.93, 0 }, .{ .size = .{ 0.24, 0.78 }, .thick = 0.004, .corner = 0.004, .cell = 0.05 });
    const stud: machine.Bolt = .{ .radius = 0.008, .high = 0.006 };
    for ([_]f32{ -0.142, 0.142 }) |a| try bolts(m, "dull_panel", face, .{ 0.05, a }, .{ 0.78, a }, 12, stud);
    for ([_]f32{ 0.05, 1.02 }) |x| try bolts(m, "dull_panel", face, .{ x, -0.12 }, .{ x, 0.12 }, 9, stud);
    // Its sides: a red stripe along the outer edge of each, a torn seal along the inner one.
    for ([_]f32{ 1, -1 }) |sign| {
        const a = sign * 0.149;
        const n = V{ 0, @sin(a), @cos(a) }; // outwards there
        const out = V{ 0, sign * @cos(a), sign * -@sin(a) };
        const side: Skin = .{ .flat = .{ .at = V{ 0.5 * long, 0, -face_r } + n * space.splat(face_r - 0.5 * deep) + out * space.splat(0.001), .x = .{ 1, 0, 0 }, .y = space.cross(out, .{ 1, 0, 0 }), .z = out } };
        try plate(m, "white_panel", side, .{ 0, 0 }, .{ .size = .{ long, deep - 0.01 }, .thick = 0.003 });
        try plate(m, "red_paint", side, .{ 0, -sign * 0.108 }, .{ .size = .{ long, 0.05 }, .thick = 0.008, .corner = 0.004, .bevel = 0.004 });
        try plate(m, "thermal_cloth", side, .{ 0.1, sign * 0.133 }, .{ .size = .{ 0.84, 0.04 }, .thick = 0.012, .corner = 0.006, .bevel = 0.004, .cell = 0.008, .relief = seal, .tile = .{ 0.4, 0.4 } });
        try plate(m, "soot", side, .{ 0.1, sign * 0.11 }, .{ .size = .{ 0.84, 0.008 }, .thick = 0.006 });
    }
    try plate(m, "bare_metal", .{ .flat = .{ .at = .{ long, 0, -0.5 * deep - 0.02 }, .x = .{ 0, 1, 0 }, .y = .{ 0, 0, 1 }, .z = .{ 1, 0, 0 } } }, .{ 0, 0 }, .{ .size = .{ 0.74, 0.27 }, .thick = 0.004 });
}

fn seal(p: [2]f32) f32 {
    return 0.35 * crumple(.{ p[0] * 9, p[1] * 14, 0 }, 13);
}

/// What the arm is hinged to: a sloped box on the ring, the hinge, and a thin plate that covers the cables' way.
fn socket(m: *Mesh) !void {
    const outside = hoop(-1, 0, ring_r);
    const at = -0.86;
    try plate(m, "grey_panel", outside, .{ 0.4, at - 0.03 }, .{ .size = .{ 0.36, 0.82 }, .thick = 0.17, .corner = 0.008, .bevel = 0.008, .cell = 0.05 });
    try bolts(m, "bare_metal", hoop(-1, 0, ring_r + 0.168), .{ 0.4, at - 0.13 }, .{ 0.4, at + 0.08 }, 5, .{ .radius = 0.009, .high = 0.007 });
    try plate(m, "soot", outside, .{ 0.555, at }, .{ .size = .{ 0.055, 0.76 }, .thick = 0.2, .corner = 0.01, .bevel = 0.006, .cell = 0.05 });
    try bolts(m, "dark_metal", hoop(-1, 0, ring_r + 0.2), .{ 0.555, at - 0.13 }, .{ 0.555, at + 0.13 }, 14, .{ .radius = 0.008, .high = 0.005 });
    try plate(m, "dull_panel", outside, .{ 0.62, at + 0.12 }, .{ .size = .{ 0.92, 0.3 }, .thick = 0.03, .corner = 0.006, .bevel = 0.003, .turn = 0.28, .cell = 0.05 });
}

/// A round hollow, `r` wide, in a soft rim that stands `deep` off what it is on; open towards x.
fn dish(m: *Mesh, place: Place, r: f32, deep: f32) !void {
    try turned(m, "slate_panel", place, &.{ .{ .x = 0, .r = 1.35 * r }, .{ .x = deep, .r = 1.02 * r, .round = 0.2 * r }, .{ .x = 0.004, .r = 0.45 * r, .round = 0.3 * r }, .{ .x = 0.003, .r = 0.3 * r } }, .{ .sides = 64, .tile = .{ 2, 2 }, .cell = 0.01 });
    try turned(m, "soot", place, &.{ .{ .x = 0.0035, .r = 0.3 * r }, .{ .x = 0.0035, .r = 0 } }, .{ .sides = 32 });
}

/// shortcut: a sunlit ball 140 m wide whose edge stands where the planet's does in the picture; goes when the sky draws one.
fn globe(m: *Mesh) !void {
    const way = V{ 0.3, -0.738, -0.605 };
    const r = 140.0;
    const reach = 60.0 * std.math.rad_per_deg;
    const far = r / @sin(44.5 * std.math.rad_per_deg);
    // Its far side is never seen.
    const edge: Corner = .{ .x = r * @cos(reach), .r = r * @sin(reach) };
    const corner: Corner = .{ .x = r, .r = r * @tan(0.5 * reach), .round = r };
    try turned(m, "globe", .along(space.unit(way) * space.splat(far), -way, .{ 0, 1, 0 }), &.{ edge, corner, .{ .x = r, .r = 0 } }, .{ .sides = 512, .tile = .{ 242.5, 242.5 }, .face = true });
}

/// A number from `lo` to `hi`, the same for the same `i` and `of`.
fn scatter(i: usize, of: u32, lo: f32, hi: f32) f32 {
    var r: std.Random.DefaultPrng = .init(i * 7919 + of);
    _ = r.next();
    return std.math.lerp(lo, hi, r.random().float(f32));
}

/// A quilt pulled long: pleats that wander along it, come and go, and pinch the cloth into small sharp creases on either side.
fn folds(p: [2]f32) f32 {
    const along = V{ p[1], 0, 0 };
    var high: f32 = 1;
    for ([_][3]f32{ .{ -0.118, 0.03, 0.55 }, .{ -0.02, 0.06, 1 }, .{ 0.062, 0.04, 0.6 }, .{ 0.135, 0.016, 0.6 } }, 0..) |pleat, i| {
        const n: u32 = @intCast(i);
        const wander = pleat[1] * (space.noise(along * space.splat(1.7), 20 + n) + 0.3 * space.noise(along * space.splat(6), 30 + n) + 0.1 * space.noise(along * space.splat(19), 40 + n));
        const off = p[0] - pleat[0] - wander;
        const deep = pleat[2] * material.smooth(-0.5, 0.35, space.noise(along * space.splat(1.3), 50 + n));
        // Steeper on one side, as cloth falls over a fold.
        high *= 1 - deep * @exp(-@abs(off) / @as(f32, if (off < 0) 0.034 else 0.011));
    }
    // Along the pull the creases are long and fine, and most where it is pinched.
    const pinched = 1.2 - high;
    return 0.034 * high + pinched * (0.009 * @abs(space.noise(.{ p[0] * 34 + 3 * p[1], p[1] * 7, 0 }, 61)) + 0.007 * @abs(space.noise(.{ p[0] * 21, p[1] * 38 + 9 * p[0], 0 }, 62))) + 0.1 * crumple(.{ p[0] * 7, p[1] * 3, 0 }, 3);
}

fn folded(p: V) f32 {
    return 0.007 * space.layers(p * V{ 9, 5, 5 }, 6, 2);
}

fn lining(p: V) f32 {
    return 0.012 * space.layers(p * space.splat(2.6), 7, 2);
}

/// What a round body loses on its way to eight flat sides.
fn eightSided(p: V) f32 {
    const wedge = std.math.tau / 8.0;
    const off = @mod(std.math.atan2(p[1], p[2]), wedge) - 0.5 * wedge;
    return @sqrt(p[1] * p[1] + p[2] * p[2]) * (@cos(0.5 * wedge) / @cos(off) - 1);
}

fn sleeve(p: V) f32 {
    return eightSided(p) + 0.35 * crumple(p * space.splat(7), 8);
}

fn lump(p: [2]f32) f32 {
    return 0.5 * crumple(.{ p[0] * 9, p[1] * 9, 0 }, 9);
}

/// Sharp straight creases with the film drawn tight between them, as when it was crushed and pulled out again.
fn crumple(p: V, seed: u32) f32 {
    const wide = space.cells(p, seed).near;
    const small = space.cells(p * space.splat(2.7), seed + 1).near;
    return 0.09 * wide * wide + 0.03 * small * small;
}
