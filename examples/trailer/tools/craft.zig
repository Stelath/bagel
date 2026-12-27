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
    inline for (.{ "module", "capsule", "globe" }, .{ module, capsule, globe }) |name, make| {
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
    try turned(m, "scorched_band", .{}, &.{ .{ .x = -0.083, .r = ring_r }, .{ .x = -0.083, .r = ring_r + 0.004, .round = 0.001 }, .{ .x = 0, .r = ring_r + 0.004, .round = 0.004 }, .{ .x = 0, .r = 2.45, .round = 0.004 }, .{ .x = -0.1, .r = 2.45 } }, .{ .sides = 256, .tile = .{ 1, 0.25 } });
    try turned(m, "primer", .{}, &.{ .{ .x = -0.1, .r = 2.45 }, .{ .x = -0.3, .r = 2.45, .round = 0.02 }, .{ .x = -0.3, .r = 1.95, .round = 0.01 }, .{ .x = -0.62, .r = 1.85 } }, round);
    try turned(m, "dark_metal", .{}, &.{ .{ .x = -0.62, .r = 1.85 }, .{ .x = -0.5, .r = 0 } }, .{ .sides = 192, .tile = .{ 0.4, 0.4 }, .face = true });
    const front: Skin = .{ .round = .{ .from = .{ .x = -0.3, .r = 2.4 }, .to = .{ .x = -0.3, .r = 2 } } };
    for (0..24) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 24;
        try plate(m, if (i % 3 == 0) "dark_metal" else "primer", front, .{ 0.17, a }, .{ .size = .{ 0.2, if (i % 2 == 0) 0.32 else 0.16 }, .thick = if (i % 3 == 1) 0.12 else 0.05, .corner = 0.02, .bevel = 0.006 });
    }
    // Tanks under foil, boxes and pipes on the bulkhead.
    for (0..15) |i| {
        const a = std.math.tau * scatter(i, 31, 0, 1);
        const away = 1.55 * @sqrt(scatter(i, 32, 0.02, 1));
        const wide = scatter(i, 33, 0.12, 0.33);
        const place: Place = .along(.{ -0.6, away * @sin(a), away * @cos(a) }, .{ 1, 0, 0 }, .{ 0, 1, 0 });
        if (i % 3 == 2) {
            try plate(m, "white_panel", .{ .flat = .{ .at = place.at, .x = place.z, .y = place.y, .z = place.x } }, .{ 0, 0 }, .{ .size = .{ 1.4 * wide, wide }, .thick = 0.3, .corner = 0.03, .bevel = 0.01 });
        } else try turned(m, "foil", place, &.{ .{ .x = 0, .r = wide }, .{ .x = 0.15 + wide, .r = wide, .round = 0.98 * wide }, .{ .x = 0.15 + wide, .r = 0 } }, .{ .sides = 64, .tile = .{ 0.6, 0.6 }, .cell = 0.03, .relief = lining });
    }

    // Six panels round the ring, each with a double row of bolts at its joint and blocks of six near the rim.
    const head: machine.Bolt = .{ .radius = 0.0085, .high = 0.0105 };
    for (0..6) |i| {
        const joint = 0.525 - std.math.tau / 6.0 * @as(f32, @floatFromInt(i));
        const outside = hoop(-1, 0, ring_r);
        try plate(m, "white_panel", outside, .{ 0.485, joint }, .{ .size = .{ 0.8, 0.012 }, .thick = 0.0015 });
        for ([_]f32{ 0.02, -0.02 }) |off| try bolts(m, "bare_metal", outside, .{ 0.09, joint + off }, .{ 0.84, joint + off }, 9, head);
        for (0..8) |k| {
            const a = joint - 0.095 - 0.1305 * @as(f32, @floatFromInt(k));
            for ([_]f32{ 0.65, 0.69 }) |x| try bolts(m, "bare_metal", outside, .{ x, a + 0.015 }, .{ x, a - 0.015 }, 3, head);
        }
        const middle = joint - 0.533;
        try bolts(m, "bare_metal", outside, .{ 0.38, middle }, .{ 0.62, middle }, 4, head);
        for ([_]f32{ 0.11, 0.22, 0.3 }) |x| {
            try machine.bolt(m, "dark_metal", outside, .{ x, middle }, .{ .radius = 0.019, .high = 0.004 });
            try machine.bolt(m, "bare_metal", outside, .{ x, middle }, .{ .radius = 0.009, .high = 0.011, .kind = .hex });
        }
        // Single ones along the rim.
        try bolts(m, "bare_metal", outside, .{ 0.9, joint - 0.09 }, .{ 0.9, joint - 0.96 }, 7, .{ .radius = 0.007, .high = 0.006 });
        // Clips over the rim, two a panel, each with a loose end of wire.
        for ([_]f32{ 0, 0.545 }) |off| {
            const rim = hoop(-1, 0, ring_r + 0.004);
            try plate(m, "bare_metal", rim, .{ 0.962, joint - off }, .{ .size = .{ 0.088, 0.075 }, .thick = 0.006, .corner = 0.006, .bevel = 0.002 });
            const a = rim.at(.{ 0.99, joint - off + 0.024 }, .{ 0, 0 }, 0.006).p;
            try wire(m, "yellow_tape", &.{ a, a + V{ 0.04, 0.004, 0.004 }, a + V{ 0.075, 0.016, 0.002 } }, 0.0016);
        }
    }
    // What is let into the panel that faces the camera and those beside it.
    const outside = hoop(-1, 0, ring_r);
    try cover(m, outside, .{ 0.298, 0.355 }, .{ 0.415, 0.545 });
    try plate(m, "white_panel", outside, .{ 0.33, 0.8 }, .{ .size = .{ 0.46, 0.3 }, .thick = 0.11, .corner = 0.05, .bevel = 0.09 });
    try plate(m, "dark_metal", outside, .{ 0.13, 0.76 }, .{ .size = .{ 0.05, 0.09 }, .thick = 0.13, .corner = 0.01, .bevel = 0.004 });
    try plate(m, "bare_metal", outside, .{ 0.36, -0.88 }, .{ .size = .{ 0.6, 0.72 }, .thick = 0.012, .corner = 0.03, .bevel = 0.003 });
    try plate(m, "dark_metal", outside, .{ 0.36, -0.88 }, .{ .size = .{ 0.56, 0.68 }, .thick = 0.014, .corner = 0.02 });
    for ([_]f32{ 0.08, 0.64 }) |x| try bolts(m, "bare_metal", outside, .{ x, -0.75 }, .{ x, -1.01 }, 9, head);
    try bolts(m, "bare_metal", outside, .{ 0.08, -0.745 }, .{ 0.64, -0.745 }, 9, head);
    for (0..14) |i| {
        const p = [2]f32{ scatter(i, 1, 0.14, 0.58), scatter(i, 2, -1.0, -0.79) };
        try plate(m, if (i % 3 == 0) "bare_metal" else "dark_metal", outside, p, .{ .size = .{ scatter(i, 3, 0.03, 0.12), scatter(i, 4, 0.03, 0.08) }, .thick = scatter(i, 5, 0.02, 0.05), .corner = 0.006, .bevel = 0.003 });
    }

    // The strip that joins ring and cone: dark, a bolt every hand's breadth, a pale mark at every third.
    try turned(m, "dark_metal", .{}, &.{ .{ .x = -0.975, .r = 2.44 }, .{ .x = -0.975, .r = 2.532, .round = 0.004 }, .{ .x = -0.905, .r = 2.532, .round = 0.004 }, .{ .x = -0.905, .r = 2.5 } }, .{ .sides = 256, .tile = .{ 0.4, 0.4 } });
    const strip = hoop(-1, 0, 2.532);
    for (0..171) |i| {
        const a = 0.09 + std.math.tau * @as(f32, @floatFromInt(i)) / 171;
        if (i % 3 == 0) try plate(m, "white_panel", strip, .{ 0.06, a }, .{ .size = .{ 0.066, 0.005 }, .thick = 0.0015 });
        try machine.bolt(m, "bare_metal", strip, .{ 0.06, a + 0.018 }, .{ .radius = 0.0075, .high = 0.006 });
    }

    // The cone and what is fastened to it.
    try turned(m, "white_panel", .{}, &.{ .{ .x = -1.33, .r = 1.95 }, .{ .x = -1.33, .r = 2.07, .round = 0.01 }, .{ .x = -0.97, .r = 2.47 } }, round);
    for (0..3) |i| {
        const a = 0.55 + std.math.tau / 3.0 * @as(f32, @floatFromInt(i));
        try plate(m, "thermal_cloth", cone, .{ 0.3, a }, .{ .size = .{ 0.32, 1.95 }, .thick = 0.035, .corner = 0.02, .bevel = 0.018, .cell = 0.008, .relief = folds, .tile = .{ 0.4, 0.4 } });
    }
    for (0..90) |i| try machine.bolt(m, "dark_metal", cone, .{ scatter(i, 6, 0.04, 0.5), scatter(i, 7, -1.5, 1.5) }, .{ .radius = 0.007, .high = 0.006 });
    try bolts(m, "dark_metal", cone, .{ 0.5, -1.6 }, .{ 0.5, 1.6 }, 80, .{ .radius = 0.006, .high = 0.005 });
    try plate(m, "dark_metal", cone, .{ 0.42, -0.02 }, .{ .size = .{ 0.17, 0.17 }, .thick = 0.07, .corner = 0.008, .bevel = 0.004 });
    try plate(m, "bare_metal", cone, .{ 0.42, -0.02 }, .{ .size = .{ 0.11, 0.11 }, .thick = 0.075, .corner = 0.004 });
    try machine.bolt(m, "soot", cone, .{ 0.42, -0.02 }, .{ .radius = 0.025, .high = 0.085 });
    try plate(m, "dark_metal", cone, .{ 0.08, 0.1 }, .{ .size = .{ 0.13, 0.09 }, .thick = 0.06, .corner = 0.01, .bevel = 0.004 });
    for ([_]f32{ -0.44, -0.52 }) |a| try plate(m, "soot", cone, .{ 0.3, a }, .{ .size = .{ 0.06, 0.06 }, .thick = 0.02 });
    try cable(m, &.{ .{ 0.3, 0.12 }, .{ 0.27, 0.02 }, .{ 0.29, -0.09 }, .{ 0.28, -0.2 }, .{ 0.27, -0.28 }, .{ 0.24, -0.33 }, .{ 0.27, -0.38 }, .{ 0.24, -0.44 }, .{ 0.16, -0.46 }, .{ 0.2, -0.5 } });
    try cable(m, &.{ .{ 0.27, -0.27 }, .{ 0.2, -0.26 }, .{ 0.17, -0.29 }, .{ 0.18, -0.34 }, .{ 0.12, -0.38 }, .{ 0.05, -0.4 } });

    // The tank: riveted sheets below, a smooth cover above, rails along its joints.
    try turned(m, "tank_skin", .{}, &.{ .{ .x = -6, .r = 1.9 }, .{ .x = -6, .r = tank_r, .round = 0.01 }, .{ .x = -1.38, .r = tank_r, .round = 0.012 }, .{ .x = -1.38, .r = 1.9 } }, .{ .sides = 256, .tile = .{ 0.6434, 1.2 } });
    try turned(m, "thermal_cloth", .{}, &.{ .{ .x = -1.45, .r = 1.9 }, .{ .x = -1.42, .r = 2.03, .round = 0.02 }, .{ .x = -1.32, .r = 2.06, .round = 0.02 }, .{ .x = -1.3, .r = 1.9 } }, .{ .sides = 360, .tile = .{ 0.4, 0.4 }, .cell = 0.012, .relief = folded });
    for (0..4) |i| {
        const a = 0.47 + 0.5 * std.math.pi * @as(f32, @floatFromInt(i));
        try plate(m, "white_panel", tank, .{ 3.97, a }, .{ .size = .{ 1.17, 1.78 }, .thick = 0.004, .corner = 0.01, .tile = .{ 2, 2 } });
        try bolts(m, "bare_metal", tank, .{ 3.46, a - 0.4 }, .{ 3.46, a + 0.4 }, 10, .{ .radius = 0.007, .high = 0.008 });
        try bolts(m, "bare_metal", tank, .{ 4.5, a - 0.4 }, .{ 4.5, a + 0.4 }, 10, .{ .radius = 0.007, .high = 0.008 });
        try bolts(m, "bare_metal", tank, .{ 3.46, a - 0.41 }, .{ 4.4, a - 0.41 }, 8, .{ .radius = 0.007, .high = 0.008 });
        for ([_]f32{ -0.495, 0.455 }) |off| {
            try plate(m, "white_panel", tank, .{ 3.96, a + off }, .{ .size = .{ 1.08, 0.075 }, .thick = 0.03, .corner = 0.004, .bevel = 0.003 });
            try plate(m, "white_panel", tank, .{ 4.56, a + off }, .{ .size = .{ 0.15, 0.19 }, .thick = 0.085, .corner = 0.03, .bevel = 0.03 });
        }
        for ([_]f32{ -0.31, 0.25, -0.68 }) |off| try stub(m, tank.stand(.{ if (off > 0) 3.9 else 3.98, a + off }, 0));
        // The next bay, past a frame.
        try plate(m, "dark_metal", tank, .{ 3.3, a }, .{ .size = .{ 0.02, 3.1 }, .thick = 0.012, .corner = 0.004 });
        try plate(m, "white_panel", tank, .{ 2.63, a }, .{ .size = .{ 1.3, 1.78 }, .thick = 0.02, .corner = 0.01 });
        for ([_]f32{ 0.36, 0.3 }) |off| try machine.bolt(m, "soot", tank, .{ 3.23, a + off }, .{ .radius = 0.05, .high = 0.026 });
    }

    // Thrusters under it: a pod wrapped in foil with small bells.
    for ([_]f32{ -0.82, 2.2 }) |a| {
        try plate(m, "foil", tank, .{ 4.55, a }, .{ .size = .{ 0.42, 0.4 }, .thick = 0.24, .corner = 0.08, .bevel = 0.07, .cell = 0.015, .relief = lump, .tile = .{ 0.6, 0.6 } });
        try plate(m, "white_panel", tank, .{ 4.42, a + 0.05 }, .{ .size = .{ 0.02, 0.36 }, .thick = 0.42, .corner = 0.004 });
        for ([_]f32{ 0.07, -0.04 }) |off| {
            const p = tank.at(.{ 4.62, a + off }, .{ 0, 0 }, 0.27);
            try bell(m, .along(p.p, V{ 0.75, 0, 0 } + p.n * space.splat(0.66), .{ 0, 0, 1 }), 0.055);
        }
        try plate(m, "foil", tank, .{ 3.95, a - 0.1 }, .{ .size = .{ 0.5, 0.42 }, .thick = 0.26, .corner = 0.1, .bevel = 0.08, .cell = 0.015, .relief = lump, .tile = .{ 0.6, 0.6 } });
    }
}

/// A cover let into a skin, with a screw every so often along its edge.
fn cover(m: *Mesh, on: Skin, centre: [2]f32, size: [2]f32) !void {
    try plate(m, "grey_panel", on, centre, .{ .size = size, .thick = 0.0025, .corner = 0.03 });
    const x = 0.5 * size[0] - 0.022;
    const a = (0.5 * size[1] - 0.022) / ring_r;
    for ([_]f32{ -1, 1 }) |side| {
        try bolts(m, "dark_metal", on, .{ centre[0] - x, centre[1] + side * a }, .{ centre[0] + x, centre[1] + side * a }, 3, .{ .radius = 0.0075, .high = 0.005 });
        try bolts(m, "dark_metal", on, .{ centre[0] + side * x, centre[1] - 0.33 * a }, .{ centre[0] + side * x, centre[1] + 0.33 * a }, 2, .{ .radius = 0.0075, .high = 0.005 });
    }
}

/// A spring post in a cloth sleeve with a small head and two pins across it.
fn stub(m: *Mesh, place: Place) !void {
    try plate(m, "white_panel", .{ .flat = .{ .at = place.at, .x = place.y, .y = place.z, .z = place.x } }, .{ -0.02, 0 }, .{ .size = .{ 0.2, 0.17 }, .thick = 0.012, .corner = 0.03, .bevel = 0.006 });
    try turned(m, "thermal_cloth", place, &.{ .{ .x = 0, .r = 0.06 }, .{ .x = 0.04, .r = 0.052, .round = 0.02 }, .{ .x = 0.15, .r = 0.044, .round = 0.012 }, .{ .x = 0.16, .r = 0.025 } }, .{ .sides = 48, .tile = .{ 0.4, 0.4 }, .cell = 0.006, .relief = sleeve });
    try turned(m, "bare_metal", place, &.{ .{ .x = 0.15, .r = 0.022 }, .{ .x = 0.19, .r = 0.022, .round = 0.003 }, .{ .x = 0.19, .r = 0.032, .round = 0.002 }, .{ .x = 0.215, .r = 0.032, .round = 0.008 }, .{ .x = 0.215, .r = 0.012 }, .{ .x = 0.2, .r = 0 } }, .{ .sides = 24, .tile = .{ 0.4, 0.4 } });
    const head = place.at + place.x * space.splat(0.2);
    try wire(m, "bare_metal", &.{ head - place.y * space.splat(0.06), head + place.y * space.splat(0.06) }, 0.004);
    try wire(m, "soot", &.{ place.point(.{ 0.01, -0.07, 0.02 }), place.point(.{ 0.1, -0.075, 0.03 }), place.point(.{ 0.17, -0.02, 0.02 }) }, 0.004);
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

/// A thin wire along the cone, held down by clamps.
fn cable(m: *Mesh, points: []const [2]f32) !void {
    var line: [64]V = undefined;
    const steps = 5;
    var n: usize = 0;
    for (0..points.len - 1) |i| for (0..steps) |k| {
        const t = @as(f32, @floatFromInt(k)) / steps;
        const p = [4][2]f32{ points[i -| 1], points[i], points[i + 1], points[@min(i + 2, points.len - 1)] };
        var q: [2]f32 = undefined;
        for (&q, 0..) |*c, j| c.* = p[1][j] + 0.5 * t * (p[2][j] - p[0][j] + t * (2 * p[0][j] - 5 * p[1][j] + 4 * p[2][j] - p[3][j] + t * (3 * (p[1][j] - p[2][j]) + p[3][j] - p[0][j])));
        line[n] = cone.at(q, .{ 0, 0 }, 0.008).p;
        n += 1;
    };
    line[n] = cone.at(points[points.len - 1], .{ 0, 0 }, 0.008).p;
    try wire(m, "soot", line[0 .. n + 1], 0.004);
    for (points, 0..) |p, i| if (i % 3 == 1) try plate(m, "soot", cone, p, .{ .size = .{ 0.02, 0.016 }, .thick = 0.012, .corner = 0.004 });
}

/// The capsule's outline: a ball's cap for a base, a shoulder, a cone. Found by fitting its silhouette.
const cap = struct {
    const ball = 6.04;
    const shoulder = 0.357;
    const widest = 2.51;
    const slope = 28.85 * std.math.rad_per_deg;
    /// Radians from the axis at which the ball hands over to the shoulder, and at which the base's skin ends there.
    const hand = std.math.asin(@as(f32, (widest - shoulder) / (ball - shoulder)));
    const seam = 62 * std.math.rad_per_deg;
    const tip = 2.83;

    fn on(centre: f32, out: f32, r: f32, a: f32) Corner {
        return .{ .x = centre - r * @cos(a), .r = out + r * @sin(a) };
    }
    /// The corner that `r`'s arc from `a` to `b` rounds off.
    fn arc(centre: f32, out: f32, r: f32, a: f32, b: f32) Corner {
        var c = on(centre, out, r / @cos(0.5 * (b - a)), 0.5 * (a + b));
        c.round = r;
        return c;
    }
};

fn capsule(m: *Mesh) !void {
    const middle = (cap.ball - cap.shoulder) * @cos(cap.hand);
    const out = cap.widest - cap.shoulder;
    const lip = cap.on(0, out, cap.shoulder, cap.seam);
    const top = cap.on(0, out, cap.shoulder, 0.5 * std.math.pi + cap.slope);
    const end: Corner = .{ .x = cap.tip, .r = top.r - (cap.tip - top.x) * @tan(cap.slope) };
    try turned(m, "mirror_tape", .{}, &.{
        .{ .x = middle - cap.ball, .r = 0 },
        cap.arc(middle, 0, cap.ball, 0, cap.hand),
        cap.arc(0, out, cap.shoulder, cap.hand, cap.seam),
        lip,
        .{ .x = lip.x + 0.012, .r = lip.r - 0.012 },
    }, .{ .sides = 384, .tile = .{ 2, 2 }, .face = true });
    try turned(m, "dark_tape", .{}, &.{ .{ .x = lip.x + 0.012, .r = lip.r - 0.012 }, .{ .x = lip.x + 0.0025, .r = lip.r + 0.0045 }, cap.arc(0, out, cap.shoulder, cap.seam + 0.014, 0.5 * std.math.pi + cap.slope), top }, .{ .sides = 384, .tile = .{ 2, 2 } });
    const side: Skin = .{ .round = .{ .from = top, .to = end } };
    try turned(m, "dark_tiles", .{}, &.{ top, .{ .x = end.x, .r = end.r, .round = 0.06 }, .{ .x = end.x, .r = 0.6, .round = 0.02 }, .{ .x = end.x - 0.3, .r = 0.55 }, .{ .x = end.x - 0.3, .r = 0 } }, .{ .sides = 256, .tile = .{ 1.2, 1.2 } });

    // The pads through which it was held: flat faces on the curved base, each with a hole and what is left of a bolt. The curve falls away 8 mm under one.
    for ([_]f32{ -0.01, 0.88, -0.89, -1.78, 1.77 }) |a| {
        const lean = std.math.asin(@as(f32, 2.16 / cap.ball));
        const n = V{ -@cos(lean), @sin(lean) * @sin(a), @sin(lean) * @cos(a) };
        const place: Place = .along(V{ middle, 0, 0 } + n * space.splat(cap.ball - 0.004), n, .{ 1, 0, 0 });
        try turned(m, "turned_metal", place, &.{ .{ .x = -0.02, .r = 0.31 }, .{ .x = 0.0085, .r = 0.31, .round = 0.0015 }, .{ .x = 0.0085, .r = 0.1 } }, .{ .sides = 96, .tile = .{ 0.7, 0.7 }, .face = true });
        try turned(m, "soot", place, &.{ .{ .x = 0.0085, .r = 0.1 }, .{ .x = 0.0075, .r = 0.03 }, .{ .x = 0.03, .r = 0.028, .round = 0.004 }, .{ .x = 0.03, .r = 0 } }, .{ .sides = 64 });
    }

    // Small squares round the shoulder and a row of studs where the cone begins.
    for (0..150) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 150;
        const p = cap.on(0, out, cap.shoulder, 1.28);
        const facing = Skin{ .round = .{ .from = .{ .x = p.x - @sin(1.28), .r = p.r - @cos(1.28) }, .to = p } };
        try plate(m, if (i % 7 < 5) "grey_panel" else "dark_metal", facing, .{ 1, a }, .{ .size = .{ 0.045, 0.03 }, .thick = 0.0012, .corner = 0.003, .bevel = 0.0005 });
    }
    // Joints between its panels: along it, and two hoops.
    for (0..6) |i| {
        const a = -0.015 + std.math.tau / 6.0 * @as(f32, @floatFromInt(i));
        try plate(m, "soot", side, .{ 1.5, a }, .{ .size = .{ 2.9, 0.007 }, .thick = 0.0012, .corner = 0.001, .bevel = 0.0004 });
        for ([_]f32{ 0.03, -0.03 }) |off| try bolts(m, "bare_metal", side, .{ 0.1, a + off }, .{ 2.7, a + off * 1.6 }, 44, .{ .radius = 0.0052, .high = 0.002, .sides = 8 });
    }
    for ([_]f32{ 0.78, 1.9 }) |x| for (0..180) |i| try machine.bolt(m, "bare_metal", side, .{ x, std.math.tau * @as(f32, @floatFromInt(i)) / 180 }, .{ .radius = 0.0052, .high = 0.002, .sides = 8 });

    // The hatch, its bright frame, and what is on it.
    const hatch = [2]f32{ 1.62, 0.47 };
    try plate(m, "bare_metal", side, hatch, .{ .size = .{ 1.12, 0.95 }, .thick = 0.004, .corner = 0.13, .cell = 0.05 });
    try plate(m, "dark_metal", side, hatch, .{ .size = .{ 1.08, 0.91 }, .thick = 0.007, .corner = 0.12, .bevel = 0.002, .cell = 0.05 });
    for (0..70) |i| {
        const p = [2]f32{ hatch[0] + scatter(i, 11, -0.45, 0.4), hatch[1] + scatter(i, 12, -0.2, 0.2) };
        if (i % 4 == 0) try plate(m, "bare_metal", side, p, .{ .size = .{ scatter(i, 13, 0.02, 0.09), 0.014 }, .thick = 0.012, .corner = 0.004, .turn = scatter(i, 14, -0.6, 0.6) }) else try machine.bolt(m, "bare_metal", side, p, .{ .radius = scatter(i, 13, 0.006, 0.013), .high = 0.012 });
    }
    try machine.bolt(m, "soot", side, .{ hatch[0] - 0.06, hatch[1] + 0.02 }, .{ .radius = 0.09, .high = 0.01 });
    try plate(m, "yellow_tape", side, .{ 1.29, 0.68 }, .{ .size = .{ 0.16, 0.035 }, .thick = 0.009, .turn = 0.25 });
    try plate(m, "yellow_tape", side, .{ 1.16, 0.5 }, .{ .size = .{ 0.05, 0.17 }, .thick = 0.009 });

    // Two small jets in a dark plate, square ports, and the wide one at the front.
    const jets = [2]f32{ 0.6, 0.465 };
    try plate(m, "dark_metal", side, jets, .{ .size = .{ 0.17, 0.37 }, .thick = 0.012, .corner = 0.08, .bevel = 0.004 });
    for ([_]f32{ 0.036, -0.036 }) |off| try dish(m, side.stand(.{ jets[0], jets[1] + off }, 0.012), 0.062);
    for ([_][2]f32{ .{ 0.24, 0.14 }, .{ 0.56, 0.18 }, .{ 0.4, -0.25 }, .{ 1.1, -0.5 } }) |p| {
        try plate(m, "bare_metal", side, p, .{ .size = .{ 0.085, 0.085 }, .thick = 0.004, .corner = 0.02 });
        try plate(m, "soot", side, p, .{ .size = .{ 0.068, 0.068 }, .thick = 0.006, .corner = 0.015 });
        try machine.bolt(m, "bare_metal", side, p, .{ .radius = 0.014, .high = 0.012 });
    }
    try dish(m, side.stand(.{ 2.48, -0.02 }, 0.004), 0.12);
    // Thin bright strips over the gaps, as if laid out by hand.
    for (0..46) |i| {
        const along = i % 2 == 0;
        try plate(m, "bare_metal", side, .{ scatter(i / 2 * 2, 21, 1.45, 2.05) + if (along) @as(f32, 0) else 0.04, scatter(i / 3 * 3, 22, -0.4, -0.04) }, .{ .size = if (along) .{ scatter(i, 23, 0.05, 0.2), 0.0055 } else .{ 0.0055, scatter(i, 23, 0.03, 0.1) }, .thick = 0.0015, .corner = 0.001, .bevel = 0.0005 });
    }
}

/// A shallow round hollow of bare metal, `r` wide, open towards x.
fn dish(m: *Mesh, place: Place, r: f32) !void {
    try turned(m, "bare_metal", place, &.{ .{ .x = 0, .r = 1.12 * r }, .{ .x = 0.006, .r = 1.12 * r, .round = 0.002 }, .{ .x = 0.006, .r = r, .round = 0.002 }, .{ .x = 0.002, .r = 0.6 * r, .round = 0.3 * r }, .{ .x = 0.0012, .r = 0.3 * r } }, .{ .sides = 48, .tile = .{ 0.4, 0.4 } });
    try turned(m, "soot", place, &.{ .{ .x = 0.0012, .r = 0.3 * r }, .{ .x = 0.001, .r = 0 } }, .{ .sides = 48 });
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

/// Long soft wrinkles round the craft, as in cloth drawn tight that way.
fn folds(p: [2]f32) f32 {
    const x = p[0] + 0.02 * space.noise(.{ p[1] * 3, 3, 0 }, 1);
    return 0.022 * space.layers(.{ x * 13, p[1] * 1.7, 0 }, 3, 2) + 0.005 * space.layers(.{ x * 34, p[1] * 13, 4 }, 5, 2);
}

fn folded(p: V) f32 {
    return 0.007 * space.layers(p * V{ 9, 5, 5 }, 6, 2);
}

fn lining(p: V) f32 {
    return 0.02 * space.layers(p * space.splat(9), 7, 3);
}

fn sleeve(p: V) f32 {
    return 0.003 * space.layers(p * V{ 45, 14, 14 }, 8, 2);
}

fn lump(p: [2]f32) f32 {
    return 0.03 * space.layers(.{ p[0] * 8, p[1] * 8, 0 }, 9, 4);
}
