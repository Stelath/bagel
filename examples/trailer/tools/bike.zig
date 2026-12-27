//! `bike <output folder>`: what turns with the bars of a motocross bike, as glTF, from the material tool's machine parts: fork,
//! clamps, bars and what the hands work, a gauge, plate and mudguard. An invented bike. 0 is the top of its steering, y up and -z
//! ahead; the fork leans back 27 degrees and its wheel turns about `axle`.

const std = @import("std");
const material = @import("material");
const machine = material.machine;
const V = material.space.V;
const splat = material.space.splat;
const Mesh = material.Mesh;
const Place = machine.Place;
const Skin = machine.Skin;
const turned = machine.turned;
const plate = machine.plate;
const bolt = machine.bolt;
const lever = machine.lever;

const black = "moto_plastic";
const rubber = "moto_rubber";
const dark = "dark_metal";
const bare = "bare_metal";

const axle: V = .{ 0, -0.661, -0.387 };
/// Down the fork, and square to that ahead.
const down: V = .{ 0, -0.891, -0.454 };
const ahead: V = .{ 0, 0.454, -0.891 };
const right: V = .{ 1, 0, 0 };

/// Half the bar's way across at `x` metres from its middle, as the riders' hands have it (`moto_bar` in assets/gear.py).
fn bar(x: f32) V {
    const far = @abs(x);
    return .{ x, 0.105 + 0.085 * material.smooth(0.06, 0.20, far), 0.055 * @max(far - 0.17, 0) / 0.235 };
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    var m: Mesh = .{ .gpa = arena };
    try fork(&m);
    try cockpit(&m);
    for ([_]f32{ -1, 1 }) |side| try controls(&m, side);
    try hoses(&m);
    try front(&m);
    try m.write(init.io, dir, "bars", &.{});
}

/// A flat place, its x across the bike, facing `out`.
fn facing(at: V, out: V) Skin {
    return .{ .flat = .{ .at = at, .x = right, .y = material.space.cross(material.space.unit(out), right), .z = material.space.unit(out) } };
}

/// The same place, `high` above it.
fn over(on: Skin, high: f32) Skin {
    var p = on.flat;
    p.at += p.z * splat(high);
    return .{ .flat = p };
}

/// A block standing `high` on a flat place.
fn block(m: *Mesh, name: []const u8, on: Skin, at: [2]f32, size: [2]f32, high: f32, round: f32) !void {
    try plate(m, name, on, at, .{ .size = size, .thick = high, .corner = 1.4 * round, .bevel = round, .tile = .{ 0.4, 0.4 } });
}

fn hose(m: *Mesh, name: []const u8, comptime points: []const V, r: f32) !void {
    var line: [64]V = undefined;
    machine.curve(points, &line);
    const radii: [line.len]f32 = @splat(r);
    try m.tube(name, &line, &radii, 14, 2.5);
}

fn fork(m: *Mesh) !void {
    const round: machine.Turned = .{ .sides = 48, .tile = .{ 0.2, 0.4 } };
    for ([_]f32{ -1, 1 }) |side| {
        const top = V{ 0.097 * side, 0, 0 } + ahead * splat(0.045) - down * splat(0.055);
        const leg: Place = .along(top, down, right);
        try turned(m, dark, leg, &.{ .{ .x = 0, .r = 0 }, .{ .x = 0, .r = 0.0275, .round = 0.002 }, .{ .x = 0.50, .r = 0.0275 }, .{ .x = 0.50, .r = 0.031, .round = 0.002 }, .{ .x = 0.53, .r = 0.031, .round = 0.002 }, .{ .x = 0.53, .r = 0.0235 } }, round);
        try turned(m, bare, leg, &.{ .{ .x = 0.53, .r = 0.0235 }, .{ .x = 0.73, .r = 0.0235 }, .{ .x = 0.73, .r = 0.033, .round = 0.004 }, .{ .x = 0.835, .r = 0.030, .round = 0.006 }, .{ .x = 0.835, .r = 0 } }, round);
        // Its cap: a hexagon about a small adjuster.
        const cap: Skin = .{ .flat = .{ .at = top, .x = right, .y = ahead, .z = -down } };
        try bolt(m, "old_brass", cap, .{ 0, 0 }, .{ .radius = 0.021, .high = 0.003, .sides = 40 });
        try bolt(m, "old_brass", cap, .{ 0, 0 }, .{ .radius = 0.0155, .high = 0.009, .kind = .hex });
        try bolt(m, bare, cap, .{ 0, 0 }, .{ .radius = 0.0045, .high = 0.012 });
        const guard: Skin = .{ .flat = .{ .at = top + ahead * splat(0.031) + down * splat(0.66), .x = right, .y = down, .z = ahead } };
        try block(m, black, guard, .{ 0, 0 }, .{ 0.066, 0.36 }, 0.010, 0.006);
    }
    try turned(m, bare, .along(axle - V{ 0.115, 0, 0 }, right, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 0 }, .{ .x = 0, .r = 0.013, .round = 0.002 }, .{ .x = 0.23, .r = 0.013, .round = 0.002 }, .{ .x = 0.23, .r = 0 } }, round);
    // Both clamps, each with bolts that close it round the legs from behind.
    for ([_]f32{ 0.015, 0.185 }) |at| {
        const top: Skin = .{ .flat = .{ .at = ahead * splat(0.020) + down * splat(at), .x = right, .y = ahead, .z = -down } };
        try plate(m, black, top, .{ 0, 0 }, .{ .size = .{ 0.265, 0.092 }, .thick = 0.032, .corner = 0.040, .bevel = 0.004, .tile = .{ 0.4, 0.4 } });
        for ([_]f32{ -0.066, 0.066 }) |x| try bolt(m, bare, .{ .flat = .{ .at = ahead * splat(-0.026) + down * splat(at - 0.016) + V{ x, 0, 0 }, .x = right, .y = -down, .z = -ahead } }, .{ 0, 0 }, .{ .radius = 0.0055, .high = 0.005, .kind = .hex });
    }
    const nut: Skin = .{ .flat = .{ .at = -down * splat(0.017), .x = right, .y = ahead, .z = -down } };
    try bolt(m, bare, nut, .{ 0, 0 }, .{ .radius = 0.021, .high = 0.004, .sides = 40 });
    try bolt(m, bare, nut, .{ 0, 0 }, .{ .radius = 0.017, .high = 0.012, .kind = .hex });
}

/// The bar in its clamps under a pad, and the gauge before that.
fn cockpit(m: *Mesh) !void {
    var line: [121]V = undefined;
    var radii: [line.len]f32 = undefined;
    for (&line, &radii, 0..) |*p, *r, i| {
        p.* = bar(0.41 * (@as(f32, @floatFromInt(i)) / 60 - 1));
        r.* = 0.0143 - 0.0032 * material.smooth(0.11, 0.20, @abs(p[0]));
    }
    try m.tube(black, &line, &radii, 28, 2.5);
    const level = facing(.{ 0, 0.028, 0 }, .{ 0, 1, 0.1 });
    for ([_]f32{ -0.045, 0.045 }) |x| {
        try block(m, black, level, .{ x, 0 }, .{ 0.036, 0.050 }, 0.096, 0.004);
        for ([_]f32{ -0.011, 0.011 }) |a| for ([_]f32{ -0.019, 0.019 }) |b| try bolt(m, bare, facing(.{ 0, 0.124, 0.009 }, .{ 0, 1, 0.1 }), .{ x + a, b }, .{ .radius = 0.0048, .high = 0.005, .kind = .hex });
    }
    try block(m, rubber, facing(.{ 0, 0.128, 0.006 }, .{ 0, 1, 0.28 }), .{ 0, 0 }, .{ 0.250, 0.078 }, 0.046, 0.017);

    const gauge = facing(.{ 0, 0.132, -0.078 }, .{ 0, 1, 0.42 });
    try block(m, black, gauge, .{ 0, 0 }, .{ 0.128, 0.076 }, 0.022, 0.006);
    const pane = facing(.{ 0, 0.132 + 0.0203, -0.078 + 0.0085 }, .{ 0, 1, 0.42 });
    try plate(m, "moto_lcd", pane, .{ 0, 0.004 }, .{ .size = .{ 0.092, 0.048 }, .thick = 0.0012, .corner = 0.003, .bevel = 0.0004, .tile = .{ 0.1, 0.1 } });
    // How far the day went: 11.2, and the clock small beside it.
    try number(m, pane, .{ -0.026, 0.004 }, 0.026, "112");
    try number(m, pane, .{ 0.024, 0.013 }, 0.010, "1748");
    try number(m, pane, .{ 0.024, -0.004 }, 0.010, "061");
    for ([_]f32{ -0.040, 0.040 }) |x| try turned(m, rubber, gauge.stand(.{ x, -0.031 }, 0.021), &.{ .{ .x = 0, .r = 0.0055 }, .{ .x = 0.003, .r = 0.0050, .round = 0.0015 }, .{ .x = 0.003, .r = 0 } }, .{ .sides = 20, .tile = .{ 0.4, 0.4 } });
}

/// Digits of seven strokes, `high` metres, from the left edge at `at` on.
fn number(m: *Mesh, on: Skin, at: [2]f32, high: f32, digits: []const u8) !void {
    // A bit a stroke: top, upper left, upper right, middle, lower left, lower right, bottom.
    const strokes = [10]u7{ 0b1110111, 0b0100100, 0b1011101, 0b1101101, 0b0101110, 0b1101011, 0b1111011, 0b0100101, 0b1111111, 0b1101111 };
    const places = [7][3]f32{ .{ 0, 0.5, 0 }, .{ -0.25, 0.25, 1 }, .{ 0.25, 0.25, 1 }, .{ 0, 0, 0 }, .{ -0.25, -0.25, 1 }, .{ 0.25, -0.25, 1 }, .{ 0, -0.5, 0 } };
    for (digits, 0..) |d, i| for (places, 0..) |p, k| if (strokes[d - '0'] >> @intCast(k) & 1 == 1) {
        const long = 0.40 * high;
        const wide = 0.10 * high;
        const x = at[0] + high * (0.72 * @as(f32, @floatFromInt(i)) - 0.36 * @as(f32, @floatFromInt(digits.len - 1)) + p[0]);
        try plate(m, rubber, on, .{ x, at[1] + high * p[1] }, .{ .size = if (p[2] == 1) .{ wide, long } else .{ long, wide }, .thick = 0.0016, .corner = 0.4 * wide, .bevel = 0.0002, .tile = .{ 0.4, 0.4 } });
    };
}

/// What a hand works at one end of the bar: throttle or clutch, a lever before the grip, and the grip.
fn controls(m: *Mesh, side: f32) !void {
    const at = struct {
        fn at(s: f32, x: f32, off: V) V {
            return bar(s * x) + off;
        }
    }.at;
    const out = material.space.unit(bar(side * 0.40) - bar(side * 0.30));
    const line: Place = .along(bar(side * 0.284), out, .{ 0, 1, 0 });
    try turned(m, rubber, line, &.{ .{ .x = 0, .r = 0.0165 }, .{ .x = 0, .r = 0.0285, .round = 0.002 }, .{ .x = 0.005, .r = 0.0285, .round = 0.002 }, .{ .x = 0.007, .r = 0.0165, .round = 0.002 }, .{ .x = 0.130, .r = 0.0165 }, .{ .x = 0.130, .r = 0.0195, .round = 0.002 }, .{ .x = 0.135, .r = 0.0195, .round = 0.002 }, .{ .x = 0.135, .r = 0 } }, .{ .sides = 48, .tile = .{ 0.4, 0.4 }, .cell = 0.0009, .relief = struct {
        fn ribs(p: V) f32 {
            const off = @abs(p[0] - 0.068);
            return if (off < 0.052 and p[1] * p[1] + p[2] * p[2] < 0.00036) 0.0010 * material.smooth(-0.3, 0.3, @sin(p[0] * std.math.tau / 0.0052)) else 0;
        }
    }.ribs });
    const pot: machine.Turned = .{ .sides = 40, .tile = .{ 0.4, 0.4 } };
    if (side > 0) {
        // The throttle's drum, its two halves, and the box its cables leave by.
        try turned(m, black, .along(at(side, 0.236, @splat(0)), out, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 0 }, .{ .x = 0, .r = 0.0245, .round = 0.004 }, .{ .x = 0.021, .r = 0.0265, .round = 0.001 }, .{ .x = 0.022, .r = 0.0250, .round = 0.001 }, .{ .x = 0.023, .r = 0.0265, .round = 0.001 }, .{ .x = 0.044, .r = 0.0250, .round = 0.003 }, .{ .x = 0.044, .r = 0 } }, pot);
        try block(m, black, facing(at(side, 0.258, .{ 0, -0.016, -0.028 }), .{ 0, 1, 0 }), .{ 0, 0 }, .{ 0.032, 0.036 }, 0.024, 0.004);
        // The brake's reservoir, a lid with two screws on it.
        const cup = facing(at(side, 0.186, .{ 0, 0.004, -0.030 }), .{ 0.05, 1, 0.1 });
        try block(m, dark, cup, .{ 0, 0 }, .{ 0.062, 0.036 }, 0.022, 0.003);
        try block(m, black, over(cup, 0.022), .{ 0, 0 }, .{ 0.066, 0.040 }, 0.006, 0.0022);
        for ([_]f32{ -0.026, 0.026 }) |x| try bolt(m, bare, over(cup, 0.028), .{ x, 0 }, .{ .radius = 0.0036, .high = 0.0018, .sides = 14 });
    } else {
        // The clutch's wheel to set its cable by, and a rubber boot over it.
        try turned(m, dark, .along(at(side, 0.206, .{ 0, 0.004, -0.036 }), .{ 1, 0.05, -0.35 }, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 0 }, .{ .x = 0, .r = 0.0125, .round = 0.001 }, .{ .x = 0.009, .r = 0.0125, .round = 0.001 }, .{ .x = 0.009, .r = 0.006 }, .{ .x = 0.02, .r = 0.0095, .round = 0.002 }, .{ .x = 0.055, .r = 0.0055, .round = 0.002 }, .{ .x = 0.058, .r = 0 } }, pot);
    }
    // A ring round the bar, the arm that carries the lever, and its pivot.
    try turned(m, dark, .along(at(side, 0.200, @splat(0)), out, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 0.011 }, .{ .x = 0, .r = 0.0195, .round = 0.002 }, .{ .x = 0.020, .r = 0.0195, .round = 0.002 }, .{ .x = 0.020, .r = 0.011 } }, pot);
    const flat: V = .{ 0, 1, 0.12 };
    try lever(m, dark, &.{ at(side, 0.210, .{ 0, 0, -0.012 }), at(side, 0.216, .{ 0, 0.001, -0.032 }), at(side, 0.226, .{ 0, 0.001, -0.052 }) }, flat, .{ .root = .{ 0.014, 0.009 }, .tip = .{ 0.011, 0.0085 }, .square = 5, .tile = .{ 0.4, 0.4 } });
    try lever(m, bare, &.{ at(side, 0.222, .{ 0, 0.001, -0.046 }), at(side, 0.245, .{ 0, 0.001, -0.064 }), at(side, 0.300, .{ 0, -0.003, -0.071 }), at(side, 0.355, .{ 0, -0.007, -0.064 }), at(side, 0.402, .{ 0, -0.010, -0.058 }) }, flat, .{ .root = .{ 0.0105, 0.0055 }, .tip = .{ 0.0065, 0.0042 }, .ball = 0.0092, .rows = 90, .tile = .{ 0.4, 0.4 } });
    try bolt(m, bare, facing(at(side, 0.224, .{ 0, 0.009, -0.049 }), flat), .{ 0, 0 }, .{ .radius = 0.0060, .high = 0.005, .kind = .hex });
    // The button that stops the engine, or the one that starts it.
    try turned(m, black, .along(at(side, 0.150, @splat(0)), out, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 0.012 }, .{ .x = 0, .r = 0.0175, .round = 0.002 }, .{ .x = 0.014, .r = 0.0175, .round = 0.002 }, .{ .x = 0.014, .r = 0.012 } }, pot);
    try block(m, black, facing(at(side, 0.158, .{ 0, 0.010, 0 }), .{ 0, 1, 0.5 }), .{ 0, 0 }, .{ 0.018, 0.024 }, 0.016, 0.004);
}

fn hoses(m: *Mesh) !void {
    // The front brake's, in a wide loop over the plate and down the left leg.
    try hose(m, rubber, &.{ .{ 0.160, 0.200, -0.030 }, .{ 0.125, 0.232, -0.085 }, .{ 0.060, 0.262, -0.165 }, .{ -0.020, 0.262, -0.215 }, .{ -0.095, 0.215, -0.222 }, .{ -0.138, 0.120, -0.185 }, .{ -0.140, 0.010, -0.115 }, .{ -0.133, -0.120, -0.120 }, .{ -0.130, -0.420, -0.275 }, .{ -0.112, -0.610, -0.350 } }, 0.0056);
    try turned(m, bare, .along(.{ 0.172, 0.199, -0.022 }, .{ -0.75, 0.10, -0.55 }, .{ 0, 1, 0 }), &.{ .{ .x = 0, .r = 0 }, .{ .x = 0, .r = 0.0075, .round = 0.001 }, .{ .x = 0.008, .r = 0.0075, .round = 0.001 }, .{ .x = 0.009, .r = 0.0062 }, .{ .x = 0.028, .r = 0.0062, .round = 0.001 }, .{ .x = 0.028, .r = 0.004 } }, .{ .sides = 20, .tile = .{ 0.4, 0.4 } });
    // The throttle's pair, the clutch's, and the gauge's wire.
    try hose(m, rubber, &.{ .{ 0.262, 0.186, -0.040 }, .{ 0.225, 0.170, -0.085 }, .{ 0.130, 0.120, -0.118 }, .{ 0.040, 0.050, -0.090 }, .{ 0.030, -0.060, -0.020 }, .{ 0.035, -0.160, 0.090 } }, 0.0036);
    try hose(m, rubber, &.{ .{ 0.252, 0.184, -0.042 }, .{ 0.215, 0.158, -0.092 }, .{ 0.120, 0.106, -0.126 }, .{ 0.048, 0.040, -0.098 }, .{ 0.040, -0.065, -0.022 }, .{ 0.045, -0.160, 0.090 } }, 0.0036);
    try hose(m, rubber, &.{ .{ -0.156, 0.198, -0.052 }, .{ -0.110, 0.200, -0.110 }, .{ -0.030, 0.165, -0.150 }, .{ 0.035, 0.090, -0.125 }, .{ 0.020, -0.040, -0.040 }, .{ -0.040, -0.160, 0.080 } }, 0.0042);
    try hose(m, rubber, &.{ .{ -0.158, 0.186, 0.006 }, .{ -0.120, 0.150, -0.020 }, .{ -0.085, 0.100, -0.050 }, .{ -0.060, 0.020, -0.040 }, .{ -0.050, -0.150, 0.070 } }, 0.0028);
}

/// The plate for a number and the mudguard, each with its middle raised between two pressed lines.
fn front(m: *Mesh) !void {
    try plate(m, black, facing(.{ 0, 0.020, -0.128 }, .{ 0, 0.34, -1 }), .{ 0, 0 }, .{ .size = .{ 0.215, 0.250 }, .thick = 0.010, .corner = 0.045, .bevel = 0.004, .cell = 0.012, .relief = struct {
        fn at(p: [2]f32) f32 {
            return 0.020 * (1 - material.smooth(0.02, 0.10, @abs(p[0]))) + 0.003 * material.smooth(0.004, 0, @abs(@abs(p[0]) - 0.078));
        }
    }.at, .tile = .{ 0.4, 0.4 } });
    // From under the clamps on: it rises ahead, as wide as a hand is long, its end round.
    const long: V = material.space.unit(.{ 0, 0.13, -1 });
    const guard: Skin = .{ .flat = .{ .at = .{ 0, -0.165, -0.415 }, .x = right, .y = long, .z = material.space.cross(right, long) } };
    const spine = struct {
        fn at(p: [2]f32) f32 {
            const off = @abs(p[0]);
            const end = material.smooth(0.42, 0.20, p[1]);
            return 0.022 * material.smooth(0.098, 0.045, off) + end * (0.016 * material.smooth(0.052, 0.036, off) + 0.004 * material.smooth(0.004, 0, @abs(off - 0.066)));
        }
    }.at;
    try plate(m, black, guard, .{ 0, 0 }, .{ .size = .{ 0.196, 0.84 }, .thick = 0.012, .corner = 0.070, .bevel = 0.004, .cell = 0.012, .relief = spine, .tile = .{ 0.4, 0.4 } });
    // Its underside, for one who sees it from below.
    try plate(m, black, .{ .flat = .{ .at = .{ 0, -0.166, -0.415 }, .x = -right, .y = long, .z = -material.space.cross(right, long) } }, .{ 0, 0 }, .{ .size = .{ 0.190, 0.83 }, .thick = 0.001, .corner = 0.068, .bevel = 0.0005, .cell = 0.05, .tile = .{ 0.4, 0.4 } });
}
