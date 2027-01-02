const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const kit = @import("kit.zig");
const shots = @import("shots.zig");
const stage = @import("stage.zig");
const snow = @import("snow.zig");
const Stage = stage.Stage;
const V = stage.V;
const Colour = stage.Colour;
const smooth = stage.smooth;
const turned = stage.turned;
const splat = stage.splat;
const place = stage.place;
const rad = std.math.rad_per_deg;

pub fn airless(s: *Stage) void {
    const a = &s.environment.atmosphere;
    a.rayleigh_scattering = splat(0);
    a.ozone_absorption = splat(0);
    a.mie_scattering = 0;
    a.mie_absorption = 0;
    s.environment.ground_albedo = splat(0);
}

const Bay = struct {
    var filled: u32 = 0;

    fn near(x: f32, z: f32, a: [2]f32, b: [2]f32) [2]f32 {
        const way = [2]f32{ b[0] - a[0], b[1] - a[1] };
        const along = std.math.clamp(((x - a[0]) * way[0] + (z - a[1]) * way[1]) / (way[0] * way[0] + way[1] * way[1]), 0, 1);
        return .{ std.math.hypot(x - a[0] - along * way[0], z - a[1] - along * way[1]), along };
    }

    fn ridge(x: f32, z: f32, a: [2]f32, b: [2]f32, tall: [2]f32, wide: f32) f32 {
        const at = near(x, z, a, b);
        return std.math.lerp(tall[0], tall[1], at[1]) * @exp(-std.math.pow(f32, at[0] / wide, 1.6));
    }

    fn land(x: f32, z: f32) f32 {
        const rough = stage.hills(x / 16 + 3, z / 16);
        const left = @max(ridge(x, z, .{ -95, -46 }, .{ -30, -62 }, .{ 13.5, 11.5 }, 13), ridge(x, z, .{ -26, -57 }, .{ -12, -55 }, .{ 12.5, 10 }, 6.5));
        const right = @max(ridge(x, z, .{ 8, -66 }, .{ 90, -62 }, .{ 5, 17 }, 15), ridge(x, z, .{ 48, -122 }, .{ 130, -118 }, .{ 25, 35 }, 24));
        const isles = 2.4 * smooth(0.55, 0.9, stage.noise(x / 11, z / 5)) * smooth(-150, -190, z);
        const tall = @max(@max(left, right), isles);
        return -1.5 + tall * (0.92 + 0.22 * rough) + 0.2 * stage.hills(x / 3, z / 3) * smooth(0, 4, tall);
    }

    fn move(s: *Stage, _: f32) !void {
        if (s.app.extras().plume.cloud == null) {
            try s.app.extras().plume.draw(s.app, .{ .cells = .{ 256, 40, 256 }, .cell = 0.4, .from = .{ -51.2, 0, -92 }, .ground = 0, .torn = 0.9, .thins = 0, .sinks = 0, .colour = .{ 0.99999, 0.99999, 0.99999 } });
            filled = 0;
        }
        if (filled < 20) for (0..16) |n| {
            const k: i32 = @intCast(filled * 16 + n);
            const x = 46 * stage.hash(k, 3);
            const z = -18 + 24 * stage.hash(k, 5);
            const edge = -30 - 7 * stage.noise(x / 8, 3) - 0.10 * x;
            if (z < edge and stage.hash(k, 13) > -0.6) continue;
            const big = 0.5 + 0.5 * stage.hash(k, 7);
            const round = 1.6 + 3.4 * big * big;
            const top = 5.2 + 7.5 * smooth(-4, -34, x) + 1.8 * stage.noise(x / 9, z / 9);
            s.app.extras().plume.throw(.{ .at = .{ x, @max(round * 0.6, top - round - 3.0 * (0.5 + 0.5 * stage.hash(k, 15))), z }, .along = .{ round * 0.9, 0.3 * stage.hash(k, 17), 0.5 * stage.hash(k, 19) }, .round = round, .velocity = .{ 1.6 * stage.hash(k, 9), 0.7, 1.2 * stage.hash(k, 11) }, .turmoil = 3.5, .thick = (0.5 + 1.1 * (0.5 + 0.5 * stage.hash(k, 21))) * @as(f32, if (z < edge) 0.35 else 1), .uneven = 0.7 });
        };
        filled += 1;
    }
};

pub fn gildedClouds(s: *Stage) !void {
    s.sun(-0.5, 5.4, .{ .cloud_cover = 0.62, .cloud_depth = 5, .cloud_height = 1500, .cirrus = 0.7, .fog_density = 0.0016, .fog_base = 0, .fog_falloff = 14, .fog_tint = .{ 1.5, 1, 0.6 } });
    s.environment.grade.white = .{ 1.3, 0.93, 0.42 };
    s.environment.grade.power = @splat(1.5);
    s.environment.grade.saturation = 1.2;
    s.environment.lens.glare = 0.3;
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ 0, 15, 0 }, .pitch = -18.5 }, .{ .frame = 62, .at = .{ 1.6, 15, -2.6 }, .pitch = -18.5, .yaw = 4 } };
    s.sea = .{ .level = 0, .wind_speed = 1.2, .swell = 0 };
    var land = s.shape();
    try land.ground(0, -110, 300, 620, Bay.land);
    _ = try s.add(.{ 0.028, 0.026, 0.018 }, land);
    s.move = Bay.move;
}

const earth_radius = 6371;
pub fn earth(s: *Stage, limb: [2]f32, over: V) !void {
    const to_limb = s.seen(0, limb[0], limb[1], 1) - s.eye(0).at;
    const way = bagel.math.rotate(s.eye(0).turn, over);
    const across = bagel.math.normalize(way - to_limb * splat(bagel.math.dot(way, to_limb)));
    const far: f32 = earth_radius + 400;
    const dip = std.math.asin(earth_radius / far);
    const centre = (to_limb * splat(@cos(dip)) + across * splat(@sin(dip))) * splat(far);
    const Shell = struct {
        fn at(c: [3]V, u: f32, v: f32) V {
            const a = std.math.tau * u;
            const b = 0.36 * v * (0.3 + 0.7 * v);
            const up = bagel.math.normalize(-c[0]);
            const x = bagel.math.normalize(bagel.math.cross(up, V{ 0.3, 0.9, 0.2 }));
            const y = bagel.math.cross(x, up);
            const n = up * splat(@cos(b)) + (x * splat(@cos(a)) + y * splat(@sin(a))) * splat(@sin(b));
            const p = n * splat(20);
            const cloud = stage.hills(14 * p[0] + 5 * p[2] + 2 * stage.noise(3 * p[0], 3 * p[1]), 14 * p[1] - 5 * p[2]) + 0.6 * stage.noise(p[0], p[1]) - 0.1;
            return c[0] + n * splat(earth_radius + c[1][0] * 25 * cloud);
        }
    };
    var sea = s.shape();
    try sea.sheet(260, 220, [3]V{ centre, splat(0), splat(0) }, Shell.at);
    _ = try s.add(.{ 0.16, 0.27, 0.42 }, sea);
    var white = s.shape();
    try white.sheet(260, 220, [3]V{ centre, splat(1), splat(0) }, Shell.at);
    _ = try s.add(.{ 0.75, 0.76, 0.78 }, white);
}

fn about(spin: V, t: f32) math.Quat {
    return math.axisAngle(math.normalize(spin), math.length(spin) * t / shots.rate);
}

fn below(s: *const Stage, t: f32, turn: math.Quat, x: f32, y: f32) V {
    const ground = s.environment.atmosphere.ground_radius / 1000;
    const from = V{ 0, ground + @as(f32, @floatCast(s.environment.planet.?.altitude / 1000)), 0 };
    const way = s.seen(t, x / 1920, y / 1080, 1) - s.eye(t).at;
    const rise = math.dot(way, from);
    return math.rotate(turn, from - way * splat(rise + @sqrt(rise * rise - math.dot(from, from) + ground * ground)));
}

const Stroke = struct { [4]f32, f32, f32, f32, f32, f32 };

fn laid(s: *const Stage, t: f32, turn: math.Quat, strokes: []const Stroke) ![]const bagel.Planet.Front {
    const fronts = try s.a.alloc(bagel.Planet.Front, strokes.len);
    for (fronts, strokes) |*front, stroke| {
        const brings, const x0, const y0, const x1, const y1, const wide = stroke;
        const long = std.math.hypot(x1 - x0, y1 - y0);
        const x = (x0 + x1) / 2;
        const y = (y0 + y1) / 2;
        const side = below(s, t, turn, x + wide * (y1 - y0) / long, y - wide * (x1 - x0) / long);
        front.* = .{ .over = below(s, t, turn, x0, y0), .to = below(s, t, turn, x1, y1), .reach = math.length(side - below(s, t, turn, x, y)), .cover = brings[0], .stillness = brings[1], .wind = brings[2], .ice = brings[3] };
    }
    return fronts;
}

const overcast = clouds: {
    const sheet = [4]f32{ 8, 16, 0, 0 };
    const rolls = [4]f32{ 2, 12, 6, 0 };
    const grains = [4]f32{ 2.2, 0, 0, 0 };
    const heaps = [4]f32{ 1.5, 0, 0, 0 };
    const few = [4]f32{ 0.6, 0, 0, 0 };
    const clear = [4]f32{ -12, 0, 0, 0 };
    const ice = [4]f32{ 0, 0, 0, 1.6 };
    break :clouds [_]Stroke{
        .{ sheet, 745, 130, 900, 110, 45 },
        .{ sheet, 735, 200, 890, 190, 50 },
        .{ sheet, 745, 280, 830, 280, 50 },
        .{ sheet, 890, 60, 925, 90, 28 },
        .{ sheet, 720, 330, 810, 360, 28 },
        .{ sheet, 850, 365, 915, 385, 12 },
        .{ clear, 745, 112, 790, 128, 6 },
        .{ grains, 965, 90, 965, 230, 25 },
        .{ heaps, 900, 270, 1000, 250, 20 },

        .{ sheet, 420, 5, 530, 15, 20 },
        .{ sheet, 340, 5, 450, 75, 12 },
        .{ sheet, 465, 60, 515, 130, 24 },
        .{ sheet, 520, 130, 560, 215, 26 },
        .{ sheet, 365, 115, 400, 155, 26 },
        .{ sheet, 410, 125, 450, 142, 16 },
        .{ sheet, 440, 155, 545, 205, 11 },
        .{ sheet, 318, 80, 345, 115, 10 },
        .{ sheet, 615, 18, 640, 32, 10 },
        .{ grains, 605, 175, 635, 200, 16 },
        .{ sheet, 480, 225, 500, 250, 8 },
        .{ sheet, 515, 230, 545, 245, 12 },
        .{ grains, 670, 20, 750, 45, 22 },

        .{ rolls, 70, 20, 380, 320, 85 },
        .{ rolls, 250, 110, 430, 250, 55 },
        .{ rolls, 400, 200, 640, 330, 55 },
        .{ sheet, 90, 40, 330, 260, 24 },
        .{ sheet, 110, 140, 260, 245, 14 },
        .{ sheet, 260, 245, 420, 370, 14 },
        .{ sheet, 190, 250, 330, 340, 30 },
        .{ clear, 240, 60, 290, 90, 11 },
        .{ clear, 335, 155, 395, 205, 6 },
        .{ clear, 105, 155, 200, 205, 5 },
        .{ clear, 350, 300, 430, 375, 6 },
        .{ clear, 430, 375, 560, 455, 11 },

        .{ rolls, 420, 310, 560, 395, 24 },
        .{ rolls, 560, 395, 760, 450, 28 },
        .{ rolls, 560, 340, 700, 390, 25 },
        .{ rolls, 600, 260, 700, 310, 40 },
        .{ sheet, 430, 300, 480, 350, 10 },
        .{ sheet, 560, 395, 740, 440, 9 },
        .{ sheet, 805, 468, 860, 492, 11 },
        .{ sheet, 880, 440, 905, 500, 7 },

        .{ sheet, 210, 390, 480, 490, 60 },
        .{ sheet, 480, 490, 780, 585, 42 },
        .{ sheet, 690, 510, 860, 590, 25 },
        .{ sheet, 870, 590, 1030, 640, 16 },
        .{ grains, 680, 610, 1000, 730, 50 },
        .{ grains, 1000, 680, 1300, 780, 40 },
        .{ rolls, 900, 690, 1250, 800, 22 },

        .{ heaps, 930, 500, 1020, 545, 30 },
        .{ sheet, 975, 405, 985, 435, 5 },
        .{ sheet, 985, 435, 1040, 452, 5 },
        .{ heaps, 1060, 405, 1160, 440, 22 },
        .{ grains, 1160, 445, 1240, 485, 20 },
        .{ heaps, 1230, 395, 1290, 365, 12 },
        .{ heaps, 1065, 440, 1150, 560, 12 },
        .{ heaps, 1190, 490, 1220, 570, 12 },
        .{ heaps, 1300, 500, 1430, 585, 18 },
        .{ heaps, 960, 560, 1040, 600, 18 },
        .{ heaps, 1160, 620, 1300, 670, 25 },

        .{ grains, 1075, 0, 1110, 30, 12 },
        .{ heaps, 1120, 40, 1360, 45, 34 },
        .{ heaps, 1240, 60, 1290, 120, 9 },
        .{ heaps, 1045, 195, 1080, 165, 9 },
        .{ heaps, 1580, 480, 1900, 480, 50 },
        .{ heaps, 1550, 560, 1910, 620, 60 },
        .{ grains, 1520, 690, 1575, 700, 12 },
        .{ grains, 1710, 705, 1760, 700, 12 },
        .{ heaps, 1780, 700, 1900, 790, 35 },
        .{ few, 1480, 250, 1700, 260, 45 },
        .{ few, 1650, 90, 1760, 190, 50 },
        .{ heaps, 1795, 300, 1860, 305, 14 },

        .{ sheet, 1305, 722, 1400, 775, 4 },
        .{ sheet, 1400, 775, 1490, 795, 3 },
        .{ heaps, 1430, 750, 1660, 810, 25 },
        .{ grains, 1560, 860, 1720, 865, 14 },
        .{ grains, 1690, 825, 1800, 852, 8 },
        .{ few, 1750, 890, 1900, 930, 20 },

        .{ clear, 1180, 290, 1380, 290, 45 },
        .{ clear, 1440, 120, 1500, 380, 35 },
        .{ clear, 570, 55, 600, 90, 20 },
        .{ clear, 600, 210, 640, 235, 12 },
        .{ clear, 640, 690, 1000, 805, 9 },
        .{ clear, 1000, 805, 1400, 880, 13 },

        .{ sheet, 1450, 930, 1900, 1010, 50 },
        .{ sheet, 1100, 930, 1500, 1060, 40 },
        .{ sheet, 210, 540, 700, 770, 45 },
        .{ sheet, 700, 770, 1100, 920, 30 },
        .{ ice, 300, 600, 750, 780, 60 },
        .{ ice, 750, 780, 1250, 970, 60 },
    };
};

const orbiting = V{ 0.00098275, 0.00000802, 0.00070095 };

fn heldBefore(s: *const Stage) f32 {
    return if (s.shot.from == 194) 132 else 0;
}

pub fn orbit(s: *Stage) !void {
    s.turns = &.{};
    s.keys = &.{.{ .pitch = -24.33, .roll = 156.5 }};
    s.sun(19.2, 0.3, .clear);
    s.environment.exposure = 13.61;
    const air = &s.environment.atmosphere;
    air.* = .measured;
    air.mie_scattering = 7e-5;
    air.mie_absorption = 1.4e-6;
    air.mie_scale_height = 1_000;
    air.mie_anisotropy = 0.75;
    air.high_haze = 6e-7;
    s.environment.tone_curve = .aces;
    s.environment.grade = .{ .white = .{ 0.959, 1, 1.166 }, .mix = .{ .{ 1.3, -0.2, -0.1 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } }, .slope = splat(1.084), .offset = .{ 0.002, 0.010, -0.012 }, .power = splat(0.666), .saturation = 0.8 };
    s.environment.lens.glare = 0;
    s.environment.lens.vignette = 0.55;
    s.environment.lens.softness = 3;
    s.environment.lens.corner_softness = 3;
    s.environment.ground_albedo = .{ 0.2, 0.24, 0.3 };
    s.environment.planet = .{
        .altitude = 165_000,
        .turn = .{ 0.51307, -0.03559, -0.37396, -0.77178 },
        .weather = .{ .cloud_cover = 0.25, .cloud_height = 2000, .cloud_thickness = 4000, .cloud_depth = 92, .cirrus = 0.004, .cirrus_cover = 0.3, .wind_speed = 7.5 },
        .stillness = 0.5,
        .wander = 0.2,
    };
    const planet = &s.environment.planet.?;
    const held = heldBefore(s);
    const seen = try s.a.alloc([4]f32, 300);
    for (seen, 0..) |*turn, i| turn.* = about(.{ 0.000492, 0.002729, 0.000969 }, held + @as(f32, @floatFromInt(i)));
    s.turns = seen;
    planet.turn = math.product(planet.turn, about(orbiting, held));
    planet.blows = math.rotate(planet.turn, math.rotate(turned(-70, 0, 0), .{ 0, 0, -1 }));
    planet.fronts = try laid(s, 150 - held, math.product(planet.turn, about(orbiting, 150 - held)), &overcast);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const now = &st.app.environment.planet.?;
            now.turn = math.product(st.environment.planet.?.turn, about(orbiting, t));
            now.pane.towards = st.seen(t, 40.0 / 960.0, 420.0 / 540.0, 1) - st.eye(t).at;
            const keys = [_][4]f32{ .{ 0, 3590, 4820, 6010 }, .{ 4, 2380, 3170, 4440 }, .{ 10, 1000, 1350, 1920 }, .{ 20, 1140, 1450, 1990 }, .{ 30, 580, 730, 960 }, .{ 50, 180, 270, 290 }, .{ 70, 140, 210, 210 }, .{ 80, 330, 400, 380 }, .{ 90, 720, 710, 540 }, .{ 100, 970, 870, 590 }, .{ 110, 1630, 1480, 1010 }, .{ 130, 1680, 1550, 1110 }, .{ 140, 2220, 2020, 1400 }, .{ 150, 2460, 2190, 1590 }, .{ 160, 3480, 3170, 2320 }, .{ 170, 4480, 4000, 3050 }, .{ 240, 5080, 4500, 3500 }, .{ 270, 5260, 4740, 3580 }, .{ 299, 4270, 3880, 2870 } };
            const at = t + heldBefore(st);
            Porthole.drift(st, at);
            var i: usize = 0;
            while (i + 2 < keys.len and at > keys[i + 1][0]) i += 1;
            const share = std.math.clamp((at - keys[i][0]) / (keys[i + 1][0] - keys[i][0]), 0, 1);
            now.pane.wide = 0.147;
            now.pane.light = std.math.lerp(@as(V, keys[i][1..4].*), @as(V, keys[i + 1][1..4].*), splat(share));
        }
    }.move;
    try Porthole.build(s);
}

const Porthole = struct {
    const far = 2;
    const bulge = 1;
    const panel = 2;
    const flecks = 5;
    const steady = 26;
    const shed = 44;
    const dark = 14;

    fn at(st: *const Stage, x: f32, y: f32, deep: f32) V {
        const t = @tan(st.shot.fov * rad / 2);
        return V{ (2 * x - 16.0 / 9.0) * t, (1 - 2 * y) * t, -1 } * splat(far + deep);
    }
    fn open(y: f32) f32 {
        const off = (y - 0.505) / 0.077;
        return @max(0, 1 - off * off);
    }
    fn frame(y: f32) f32 {
        const jagged = 0.135 + 0.0022 * @min(1, open(y) * 8) * @abs(@sin(y * 480));
        return @min(@min(0.0435 + 0.28 * y, 0.0898 + 0.19 * (y - 0.167)), @min(@min(0.0945 + 0.17 * (0.805 - y), 0.0945 - 0.246 * (y - 0.805)), jagged));
    }
    fn rounded(st: *const Stage, from: f32, to: f32, u: f32, y: f32) V {
        const round = std.math.clamp((u - 0.9) * 10, 0, 1);
        return at(st, std.math.lerp(from, to, 1 - (1 - u) * (1 - u)), y, 0.02 * (1 - @sqrt(1 - round * round)));
    }
    fn wall(st: *const Stage, u: f32, v: f32) V {
        const y = 1.1 - 1.2 * v;
        return rounded(st, -0.1, frame(y), u, y);
    }
    fn swell(st: *const Stage, u: f32, v: f32) V {
        const y = 0.82 - 0.664 * v;
        const off = (y - 0.488) / 0.319;
        const edge = 0.195 - 0.103 * off * off;
        return rounded(st, if (open(y) > 0) 0.135 + 0.0195 * open(y) else frame(y) - 0.01, edge, u, y) + V{ 0, 0, 0.001 };
    }

    fn build(s: *Stage) !void {
        var hull = s.shape();
        try hull.sheet(24, 1200, @as(*const Stage, s), wall);
        try s.hold(.{ 0.01, 0.012, 0.01 }, hull);
        var slides = s.shape();
        try slides.sheet(24, 800, @as(*const Stage, s), swell);
        try s.hold(.{ 0.01, 0.012, 0.01 }, slides);
        _ = try s.glowing(.box, 1, .{ 1250, 1050, 1080 }, 2);
        _ = try s.glowing(.box, 2, .{ 40, 52, 52 }, 1);
        for ([_][5]f32{ .{ 0.13, 0.467, 0.1, 0.1, 0 }, .{ 0.13, 0.543, 0.1, 0.1, 0 }, .{ 0, 0.501, -0.1, 0.066, -27 } }, panel..) |on, part| {
            s.parts.items[part].with = .camera;
            s.parts.items[part].from = .{ .position = at(s, on[0], on[1], on[2]), .scale = on[3], .rotation = turned(on[4], 0, 0) };
        }
        _ = try s.glowing(.box, 0, splat(4000), steady + shed);
        _ = try s.glowing(.box, 3, splat(20), dark);
        for (s.parts.items[flecks..]) |*part| part.with = .camera;
    }

    fn drift(s: *Stage, t: f32) void {
        const gone = 0.56 * @max(0, t - 217) / 1080.0;
        const slid = at(s, -gone, 0, 0) - at(s, 0, 0, 0);
        s.parts.items[bulge].from.position = slid;
        for ([_]f32{ 0.467, 0.543 }, s.parts.items[panel..][0..2]) |y, *part| part.from.position = at(s, 0.13, y, 0.1) + slid;
        for (s.parts.items[flecks..], 0..) |*part, i| {
            const n: f32 = @floatFromInt(i);
            const a = @mod(n * 0.618, 1);
            const b = @mod(n * 0.7549 + 0.31, 1);
            const size = @mod(n * 0.317, 1);
            const late = @exp(0.017 * (t - 299));
            const away, const turn = if (i < steady) .{ 170 * @exp(1.77 * @mod(t / 236 + a, 1)), std.math.lerp(28.0, 78.0, b) } else if (i < steady + shed) .{ std.math.lerp(250.0, 1000.0, a) * late, std.math.lerp(36.0, 74.0, b) } else .{ std.math.lerp(190.0, 430.0, a) * late, std.math.lerp(-45.0, 62.0, b) };
            part.from = .{
                .position = at(s, (20 + away * @cos(turn * rad)) / 1080, (680 + away * @sin(turn * rad)) / 1080, 1),
                .scale = 0.0012 + 0.004 * size * size,
                .rotation = turned(n * 40 + 3 * t, n * 70 + 5 * t * (a - 0.5), 0),
            };
        }
    }
};

fn country(s: *Stage, comptime level: f32, reach: f32) !void {
    const Fields = struct {
        fn at(x: f32, z: f32) f32 {
            return level + 60 * stage.hills(x / 2600, z / 2600);
        }
        fn green(x: f32, z: f32) f32 {
            const i: i32 = @intFromFloat(@floor((x + 0.4 * z) / 330));
            const k: i32 = @intFromFloat(@floor((z - 0.3 * x) / 240));
            return at(x, z) + 9 * stage.hash(i, k);
        }
        fn woods(x: f32, z: f32) f32 {
            return at(x, z) + 60 * (stage.hills(x / 700, z / 700) - 0.35);
        }
    };
    for ([_]Colour{ .{ 0.15, 0.13, 0.05 }, .{ 0.09, 0.14, 0.04 }, .{ 0.025, 0.05, 0.02 } }, 0..) |colour, i| {
        var land = s.shape();
        switch (i) {
            0 => try land.ground(0, 0, reach, 200, Fields.at),
            1 => try land.ground(0, 0, reach, 420, Fields.green),
            else => try land.ground(0, 0, reach, 300, Fields.woods),
        }
        _ = try s.add(colour, land);
    }
}

pub fn palmIsland(s: *Stage) !void {
    s.sun(150, 58, .{ .fog_density = 0.00012, .fog_falloff = 700, .fog_base = -3000 });
    s.turns = &.{};
    s.keys = &.{ .{ .pitch = -20 }, .{ .frame = 57, .at = .{ 0, 0, 0 }, .pitch = -21 } };
    const level = -2300.0;
    s.sea = .{ .level = level, .wind_speed = 5, .swell = 0, .medium = .{ .absorption = .{ 0.44, 0.11, 0.035 }, .scattering = .{ 0.012, 0.025, 0.05 } } };
    var sand = s.shape();
    const m = V{ -1900, level + 6, -3300 };
    try sand.box(m + V{ 300, 0, 700 }, .{ 260, 12, 3400 }, turned(-14, 0, 0));
    for (0..8) |i| for ([_]f32{ -1, 1 }) |side| {
        const a = @as(f32, @floatFromInt(i));
        const root = m + V{ 0.24 * (900 - 330 * a), 0, 900 - 330 * a - 500 };
        const long = 1500 - 60 * a;
        const turn = side * (62 - 5 * a) - 14;
        try sand.box(root + bagel.math.rotate(turned(turn, 0, 0), V{ 0, 0, -long / 2 }), .{ 95, 12, long }, turned(turn, 0, 0));
    };
    for (0..40) |i| {
        if (i % 13 == 6) continue;
        const a = (-125 + 250 * @as(f32, @floatFromInt(i)) / 39 - 14) * rad;
        try sand.box(m + V{ 2150 * @sin(a), 0, -200 - 2150 * @cos(a) }, .{ 250, 12, 150 }, turned(a / rad, 0, 0));
    }
    try sand.box(.{ 6500, level + 4, -3000 }, .{ 5200, 14, 40000 }, turned(-8, 0, 0));
    _ = try s.add(.{ 0.4, 0.34, 0.25 }, sand);
    const man = try kit.person(s, .{ .top = kit.black, .legs = .{ 0.3, 0.3, 0.3 }, .head = .{ 0.45, 0.02, 0.04 }, .bare = true }, .folded);
    @memcpy(s.movers[0..4], &man.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const at = st.seen(t, 0.55, 0.66, 3.6) - V{ 0, 0.4, 0 };
            for (st.movers[0..4]) |part| try st.put(part, .{ .position = at, .scale = 1, .rotation = turned(-4, 0, 3 * @sin(t / 12)) });
        }
    }.move;
}

pub fn paraglider(s: *Stage) !void {
    s.sun(-40, 14, .{ .cloud_cover = 0.2, .cloud_depth = 5, .cloud_height = 7000 });
    s.keys = &.{.{ .roll = 84, .pitch = 8, .at = .{ 0, 40, 0 } }};
    try snow.clouds(s, -160, 5000);
    const man = try kit.person(s, .{ .top = kit.black, .legs = .{ 0.4, 0.27, 0.13 } }, .seated);
    var wing = s.shape();
    try wing.sheet(60, 10, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const a = 150 * (u - 0.5) * rad;
            const chord = 2.0 * @cos(0.8 * a);
            const w = std.math.tau * v;
            return .{ 4.4 * @sin(a), 3.4 + 2.6 * @cos(a) + 0.14 * @sin(w), chord * 0.5 * @cos(w) };
        }
    }.at);
    var lines = s.shape();
    for (0..11) |i| {
        const a = 140 * (@as(f32, @floatFromInt(i)) / 10 - 0.5) * rad;
        const side: f32 = if (i < 5) -0.25 else 0.25;
        try lines.tube(&.{ .{ side, 1.3, 0 }, .{ 4.4 * @sin(a), 3.3 + 2.6 * @cos(a), 0 } }, &.{0.006});
    }
    @memcpy(s.movers[0..4], &man.parts);
    s.movers[4] = try s.add(.{ 0.75, 0.6, 0.5 }, wing);
    s.movers[5] = try s.add(kit.steel, lines);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[0..6]) |part| try st.put(part, .{ .position = e.at + bagel.math.rotate(e.turn, V{ 0.25, -0.75, -2.3 }), .scale = 1, .rotation = stage.times(e.turn, turned(20, 6, 8)) });
        }
    }.move;
}

pub fn rockSpire(s: *Stage) !void {
    s.sun(-70, 45, .{ .cirrus = 0.6 });
    s.keys = &.{ .{ .pitch = -34 }, .{ .frame = 68, .at = .{ 0, 0.25, -0.5 }, .pitch = -34 } };
    var blade = s.shape();
    try blade.sheet(60, 80, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const z = 1.5 - 7.5 * v;
            const half = 0.95 * smooth(1.05, 0.2, v) + 0.03;
            const a = std.math.pi * u;
            const wide = half * (1 + 7 * (1 - @sin(a)) * (1 - @sin(a)));
            return .{ -wide * @cos(a) + 0.05 * stage.hills(4 * u, 9 * v), -1.45 - 11 * (1 - @sin(a)) + 0.35 * @sin(3 * v) + 0.12 * stage.hills(9 * u, 12 * v), z };
        }
    }.at);
    _ = try s.add(.{ 0.36, 0.28, 0.17 }, blade);
    var white = s.shape();
    try white.ball(.{ 1.0, -2.0, -1.6 }, .{ 0.42, 0.9, 2.6 });
    _ = try s.add(kit.snow, white);
    var spires = s.shape();
    for ([_]V{ .{ 60, -70, -80 }, .{ 95, -110, -60 }, .{ 48, -100, -120 } }) |p| try spires.sheet(24, 24, p, struct {
        fn at(c: V, u: f32, v: f32) V {
            const r = 24 * v * (1 + 0.4 * stage.hills(6 * u + c[0], 4 * v));
            return c + V{ r * @cos(std.math.tau * u), 30 - 90 * v, -r * @sin(std.math.tau * u) };
        }
    }.at);
    _ = try s.add(.{ 0.3, 0.23, 0.15 }, spires);
    var ice = s.shape();
    try ice.ground(0, 0, 1500, 200, struct {
        fn at(x: f32, z: f32) f32 {
            return -420 + 120 * smooth(420, 60, @sqrt(x * x + z * z)) + 90 * stage.hills(x / 160, z / 160);
        }
    }.at);
    _ = try s.add(kit.snow, ice);
    var land = s.shape();
    try land.ground(0, 0, 30000, 260, struct {
        fn at(x: f32, z: f32) f32 {
            return -760 + 700 * smooth(600, 0, @sqrt(x * x + z * z)) * (0.7 + 0.3 * stage.hills(x / 80, z / 80)) + 260 * stage.ridges(x / 1500, z / 1500) - 250;
        }
    }.at);
    _ = try s.add(.{ 0.1, 0.09, 0.075 }, land);
    try kit.arms(s, .{ 0.12, 0.03, 0.3 }, .{ 0.42, 0.12, 0.07 }, .{ .{ -0.12, -0.55, -0.55 }, .{ 0.14, -0.5, -0.62 } });
}

fn cockpit(s: *Stage, suit: Colour) !void {
    var hoop = s.shape();
    try hoop.ring(.{ 0, 0.28, -0.75 }, .{ 0, 0.1, 1 }, 0.72, 0.075);
    try hoop.ring(.{ 0, 0.22, -1.75 }, .{ 0, 0.1, 1 }, 0.42, 0.06);
    try hoop.tube(&.{ .{ 0, 1.0, -0.6 }, .{ 0, 0.68, -1.75 } }, &.{0.04});
    for ([_]f32{ -1, 1 }) |side| {
        try hoop.box(.{ side * 0.72, -0.42, -0.9 }, .{ 0.5, 0.3, 1.8 }, turned(0, 0, side * 14));
        try hoop.box(.{ side * 0.6, 0.38, -0.62 }, .{ 0.07, 0.22, 0.05 }, turned(side * -20, 0, 0));
    }
    try hoop.box(.{ 0, -0.75, -1.1 }, .{ 1.4, 0.2, 1.6 }, stage.no_turn);
    try hoop.box(.{ 0, 0.1, -1.82 }, .{ 0.42, 0.75, 0.16 }, stage.no_turn);
    try hoop.tube(&.{ .{ 0.05, -0.65, -0.75 }, .{ 0.02, -0.38, -0.85 } }, &.{0.03});
    var i: i32 = 0;
    while (i < 60) : (i += 1) try hoop.box(.{ (if (@mod(i, 2) == 0) @as(f32, 1) else -1) * (0.62 + 0.18 * stage.hash(i, 1)), -0.26 + 0.05 * stage.hash(i, 2), -0.9 + 0.75 * stage.hash(i, 3) }, .{ 0.05, 0.04, 0.05 }, stage.no_turn);
    _ = try s.add(kit.black, hoop);
    const man = try kit.person(s, .{ .top = suit, .legs = suit, .head = .{ 0.06, 0.06, 0.065 } }, .seated);
    try man.put(s, .{ .position = .{ 0, -1.05, -1.5 }, .scale = 1, .rotation = turned(0, 0, 0) });
}

pub fn greyCockpit(s: *Stage) !void {
    s.sun(30, 40, .{ .cloud_cover = 1, .cloud_depth = 24, .cloud_height = 500, .fog_density = 0.003, .fog_falloff = 300 });
    s.turns = &.{};
    s.keys = &.{.{ .at = .{ 0, 0.18, 0 }, .pitch = -8 }};
    try cockpit(s, .{ 0.09, 0.12, 0.08 });
    var land = s.shape();
    try land.ground(0, 0, 5000, 160, struct {
        fn at(x: f32, z: f32) f32 {
            return -60 + 70 * smooth(150, 900, @sqrt(x * x + z * z)) * (0.5 + 0.3 * stage.noise(x / 250, z / 250));
        }
    }.at);
    _ = try s.add(.{ 0.05, 0.055, 0.05 }, land);
}

pub fn highCockpit(s: *Stage) !void {
    high(s);
    s.turns = &.{};
    s.keys = &.{.{ .at = .{ 0, 0.18, 0 }, .pitch = -8, .roll = -6 }};
    try cockpit(s, .{ 0.02, 0.1, 0.04 });
    var bird = s.shape();
    try bird.ball(.{ -0.36, 0.28, -0.85 }, .{ 0.05, 0.09, 0.04 });
    _ = try s.add(.{ 0.7, 0.7, 0.68 }, bird);
}

fn high(s: *Stage) void {
    s.sun(-150, 12, .clear);
    s.environment.atmosphere.rayleigh_scattering = .{ 0.8e-6, 1.9e-6, 4.6e-6 };
    s.environment.exposure = 14.2;
}

pub fn overShoulder(s: *Stage) !void {
    s.sun(42.5, 45.5, .clear);
    s.environment.atmosphere = .{ .rayleigh_scattering = .{ 1.29e-6, 3.02e-6, 7.38e-6 }, .mie_scattering = 0.15e-6, .mie_absorption = 0.05e-6, .mie_scale_height = 4000, .ozone_center = 13_000, .eclipse = .{ 90_000, 58_000, 21_000 } };
    s.environment.ground_albedo = @splat(0.6);
    s.environment.exposure = 7;
    s.environment.grade.white = .{ 1.06, 0.9, 0.66 };
    s.environment.grade.offset = .{ 0.03, 0.028, 0.02 };
    s.turns = &.{};
    s.keys = &.{.{ .pitch = 29.73, .roll = -9.87 }};
    s.environment.sky_light = 0.4;
    s.lamps = try s.a.dupe(bagel.Lamp, &.{.{ .position = bagel.math.rotate(s.eye(0).turn, .{ -0.6, -0.2, 0.35 }), .light = .{ 72, 77, 92 }, .radius = 0.15, .reach = 3, .highlight = 0.4 }});
    if (!try s.use("cockpit", .camera, place.still)) return;
    _ = try s.use("cockpit_deck", .ground, place.still);
    const lights = try s.model("cockpit_lights") orelse return;
    const shine = [_]V{ splat(1.5e5), .{ 500, 560, 640 }, .{ 0, 12, 170 }, .{ 70, 75, 85 }, .{ 2, 6, 70 }, .{ 12, 180, 60 }, .{ 260, 12, 9 }, .{ 3, 40, 18 }, .{ 5, 12, 64 } };
    for (shine, 0..) |light, i| try s.app.setFinish(lights, @intCast(i), .{ .glow = light });
    const part = try s.addAt(lights, place.still);
    s.parts.items[part].with = .camera;
    s.parts.items[part].from = place.still;
}

pub fn yellowPlane(s: *Stage) !void {
    s.sun(110, 12, .{ .cloud_cover = 0.15, .cloud_depth = 3, .cloud_height = 2500, .cirrus = 0.6 });
    s.keys = &.{ .{ .at = .{ 0, 2.2, 0 }, .pitch = 4 }, .{ .frame = 50, .at = .{ 0, 2.6, 60 }, .pitch = 3 } };
    s.turns = &.{};
    try plane(s, .{ 0.62, 0.4, 0.005 });
    var man = s.shape();
    try man.ball(.{ 0, -0.12, -1.65 }, .{ 0.13, 0.155, 0.15 });
    try s.hold(.{ 0.03, 0.05, 0.2 }, man);
    var chest = s.shape();
    try chest.ball(.{ 0, -0.55, -1.7 }, .{ 0.26, 0.3, 0.16 });
    try s.hold(kit.black, chest);
    var fields = s.shape();
    try fields.ground(0, -100, 6000, 240, struct {
        fn at(x: f32, z: f32) f32 {
            return 0.05 * stage.hills(x / 9, z / 9) + 60 * smooth(900, 2600, @sqrt(x * x + z * z)) * (0.5 + 0.5 * stage.noise(x / 500, z / 500));
        }
    }.at);
    _ = try s.add(.{ 0.16, 0.15, 0.03 }, fields);
    var strip = s.shape();
    try strip.box(.{ 0, 0.05, -300 }, .{ 9, 0.3, 900 }, stage.no_turn);
    _ = try s.add(.{ 0.14, 0.14, 0.14 }, strip);
}

fn plane(s: *Stage, paint: Colour) !void {
    var skin = s.shape();
    try skin.sheet(40, 30, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const z = -3.6 + 4.2 * v;
            const a = std.math.pi * (1 - u);
            const half = 0.62 + 0.3 * smooth(-3.2, -0.6, z);
            return .{ half * @cos(a), -0.95 + 0.42 * @sin(a) * (1 + 0.2 * smooth(-2.6, -1.0, z)), z };
        }
    }.at);
    for ([_]f32{ -1, 1 }) |side| try skin.box(.{ side * 2.7, -0.92, -1.4 }, .{ 4.2, 0.08, 1.3 }, turned(0, 0, side * -3));
    try s.hold(paint, skin);
    var tips = s.shape();
    for ([_]f32{ -1, 1 }) |side| try tips.box(.{ side * 1.7, -0.86, -1.25 }, .{ 0.9, 0.08, 0.9 }, turned(0, 0, side * -3));
    try s.hold(.{ 0.55, 0.05, 0.05 }, tips);
    var rim = s.shape();
    try rim.ring(.{ 0, -0.5, -1.75 }, .{ 0, 1, 0.12 }, 0.52, 0.025);
    try s.hold(paint, rim);
}

pub fn planeOverPier(s: *Stage) !void {
    s.sun(60, 50, .{ .cirrus = 0.3 });
    s.keys = &.{.{ .pitch = -34, .roll = 62, .at = .{ 0, 330, 0 } }};
    s.sea = .{ .wind_speed = 3.2, .fetch = 800, .swell = 0, .medium = .{ .absorption = .{ 0.48, 0.064, 0.12 }, .scattering = .{ 0.025, 0.15, 0.105 } } };
    var sand = s.shape();
    try sand.box(.{ 330, 0.5, 0 }, .{ 260, 2, 9000 }, turned(3, 0, 0));
    _ = try s.add(.{ 0.55, 0.45, 0.32 }, sand);
    var town = s.shape();
    var i: i32 = 0;
    while (i < 2600) : (i += 1) try town.box(.{ 800 + 380 * stage.hash(i, 1), 5, 3000 * stage.hash(i, 2) }, .{ 16, 12 + 6 * stage.hash(i, 3), 14 }, turned(6 * stage.hash(i, 4), 0, 0));
    _ = try s.add(.{ 0.4, 0.33, 0.27 }, town);
    var pier = s.shape();
    try pier.box(.{ 0, 6, -120 }, .{ 560, 3, 9 }, turned(8, 0, 0));
    try pier.box(.{ -270, 8, -84 }, .{ 40, 7, 26 }, turned(8, 0, 0));
    _ = try s.add(.{ 0.3, 0.27, 0.23 }, pier);
    var skin = s.shape();
    try skin.ball(.{ 0.75, 0.15, -0.55 }, .{ 0.3, 0.55, 0.9 });
    try skin.box(.{ 0.75, 0.55, -1.2 }, .{ 0.14, 1.9, 0.9 }, turned(0, 0, -30));
    try s.hold(.{ 0.6, 0.38, 0.005 }, skin);
    var cabin = s.shape();
    try cabin.ball(.{ 0.4, 0.0, -0.75 }, .{ 0.19, 0.26, 0.4 });
    try s.hold(.{ 0.02, 0.04, 0.09 }, cabin);
}

fn balloon(it: *stage.Shape, centre: V, r: f32) !void {
    try it.sheet(48, 30, .{ centre, r }, struct {
        fn at(c: struct { V, f32 }, u: f32, v: f32) V {
            const b = std.math.pi * std.math.clamp(v, 0, 1);
            const a = -std.math.tau * u;
            const wide = @sin(b) * (0.75 + 0.25 * smooth(0, 0.6, v)) * (1 + 0.02 * @abs(@sin(12 * a)));
            return c[0] + V{ wide * @cos(a), -@cos(b) * 1.08, wide * @sin(a) } * splat(c[1]);
        }
    }.at);
}

pub fn balloonLeap(s: *Stage) !void {
    s.sun(-20, 16, .{ .cirrus = 0.9 });
    s.keys = &.{.{ .at = .{ 0, 1200, 0 }, .pitch = 28, .roll = -10 }};
    try country(s, -200, 26000);
    var red = s.shape();
    try balloon(&red, .{ 0, 0, 0 }, 9);
    s.movers[0] = try s.add(.{ 0.4, 0.02, 0.03 }, red);
    var arm = s.shape();
    try arm.tube(&.{ .{ 0.5, -0.55, -0.1 }, .{ 0.38, -0.15, -0.35 }, .{ 0.0, 0.3, -0.75 } }, &.{ 0.17, 0.12, 0.045 });
    try arm.tube(&.{ .{ -0.75, -0.3, -0.1 }, .{ -0.5, 0.05, -0.5 }, .{ 0.05, 0.15, -0.9 } }, &.{ 0.15, 0.1, 0.045 });
    s.movers[1] = try s.add(.{ 0.05, 0.07, 0.065 }, arm);
    const man = try kit.person(s, .{ .top = .{ 0.03, 0.045, 0.04 }, .legs = kit.black, .head = kit.black }, .spread);
    @memcpy(s.movers[2..6], &man.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            try st.put(st.movers[0], .{ .position = V{ 6, 1232 + 0.25 * t, -46 }, .scale = 1, .rotation = stage.no_turn });
            const later = t > 48;
            try st.put(st.movers[1], .{ .position = e.at, .scale = if (later) 0 else 1, .rotation = e.turn });
            for (st.movers[2..6]) |part| try st.put(part, .{ .position = e.at + bagel.math.rotate(e.turn, V{ 0.1, -1.55, -0.95 }), .scale = if (later) 1 else 0, .rotation = stage.times(e.turn, turned(0, 10, 0)) });
        }
    }.move;
}

pub fn skyDisc(s: *Stage) !void {
    s.sun(120, 40, .{ .cloud_cover = 0.4, .cloud_depth = 10, .cloud_height = 2600, .cloud_thickness = 700, .cloud_size = 0.8 });
    s.keys = &.{.{ .at = .{ 0, 1200, 0 }, .pitch = 52, .roll = 78 }};
    try country(s, -200, 26000);
    const man = try kit.person(s, .{ .top = .{ 0.42, 0.015, 0.02 }, .legs = .{ 0.35, 0.02, 0.02 }, .head = .{ 0.06, 0.03, 0.03 } }, .spread);
    @memcpy(s.movers[0..4], &man.parts);
    var disc = s.shape();
    try disc.ball(.{ 0, 0, 0 }, .{ 5.5, 6.5, 5.5 });
    s.movers[4] = try s.add(.{ 0.4, 0.015, 0.03 }, disc);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[0..4]) |part| try st.put(part, .{ .position = st.seen(t, 0.44, 0.60, 2.1), .scale = 0.9, .rotation = stage.times(e.turn, turned(0, 40, 0)) });
            try st.put(st.movers[4], .{ .position = st.seen(t, 0.63, 0.6 + 0.0006 * t, 28 + 0.5 * t), .scale = 1, .rotation = e.turn });
        }
    }.move;
}

fn dome(s: *Stage, centre: V, r: f32, colours: []const Colour) !void {
    for (colours, 0..) |colour, k| {
        var gores = s.shape();
        for (0..36) |i| if (i * 7 % colours.len == k) try gores.sheet(4, 24, .{ centre, r, @as(f32, @floatFromInt(i)) }, struct {
            fn at(c: struct { V, f32, f32 }, u: f32, v: f32) V {
                const a = -std.math.tau * (c[2] + u) / 36;
                const b = 0.02 + 1.5 * v;
                const swell = 1 + 0.018 * @sin(std.math.pi * u) * (0.6 + 0.4 * @abs(@sin(24 * v)));
                return c[0] + V{ @sin(b) * @cos(a), @cos(b), @sin(b) * @sin(a) } * splat(c[1] * swell);
            }
        }.at);
        _ = try s.add(colour, gores);
    }
}

const dark_cloth = [_]Colour{ .{ 0.03, 0.028, 0.03 }, .{ 0.045, 0.04, 0.042 } };

fn goal(s: *Stage, at: V, yaw: f32) !void {
    var turf = s.shape();
    try turf.box(.{ 0, 0.05, 3.2 }, .{ 8, 0.12, 9 }, stage.no_turn);
    try s.put(try s.add(.{ 0.05, 0.16, 0.025 }, turf), .{ .position = at, .scale = 1, .rotation = turned(yaw, 0, 0) });
    var posts = s.shape();
    try posts.tube(&.{ .{ -2.5, 0.1, 0 }, .{ -2.5, 2.1, 0 }, .{ 2.5, 2.1, 0 }, .{ 2.5, 0.1, 0 } }, &.{0.05});
    for ([_]f32{ -2.5, 2.5 }) |x| try posts.tube(&.{ .{ x, 2.1, 0 }, .{ x, 0.1, -1.2 }, .{ x, 0.1, 0 } }, &.{0.03});
    for (0..26) |i| {
        const x = -2.5 + 0.2 * @as(f32, @floatFromInt(i));
        try posts.tube(&.{ .{ x, 2.1, 0 }, .{ x, 0.1, -1.2 } }, &.{0.006});
    }
    for (0..12) |i| {
        const y = 0.1 + 0.18 * @as(f32, @floatFromInt(i));
        try posts.tube(&.{ .{ -2.5, y, -1.2 * (2.1 - y) / 2 }, .{ 2.5, y, -1.2 * (2.1 - y) / 2 } }, &.{0.006});
    }
    try posts.box(.{ 0, 0.115, 2.6 }, .{ 5.5, 0.01, 0.07 }, stage.no_turn);
    for ([_]f32{ -2.75, 2.75 }) |x| try posts.box(.{ x, 0.115, 1.3 }, .{ 0.07, 0.01, 2.6 }, stage.no_turn);
    try s.put(try s.add(.{ 0.7, 0.7, 0.7 }, posts), .{ .position = at, .scale = 1, .rotation = turned(yaw, 0, 0) });
}

pub fn balloonGoal(s: *Stage) !void {
    s.sun(150, 20, .{ .cirrus = 0.2, .fog_density = 0.00025, .fog_base = -900, .fog_falloff = 200 });
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ 0, 2.6, 4.6 }, .pitch = -8 }, .{ .frame = 12, .at = .{ 0, 2.7, 5 }, .pitch = -8 }, .{ .frame = 26, .at = .{ 0, 8, 21 }, .pitch = -14 }, .{ .frame = 67, .at = .{ 4, 13, 58 }, .pitch = -14 } };
    try country(s, -900, 24000);
    try dome(s, .{ 0, -16, 0 }, 16, &dark_cloth);
    try goal(s, .{ 0, 0.1, 0 }, 180);
    const keeper = try kit.person(s, .{ .top = kit.black, .legs = kit.black }, .standing);
    try keeper.put(s, .{ .position = .{ -0.5, 0.2, -0.8 }, .scale = 1, .rotation = turned(180, 0, 0) });
    try dome(s, .{ 4, -8.5, 44 }, 16, &.{ .{ 0.5, 0.22, 0.02 }, .{ 0.4, 0.06, 0.03 }, .{ 0.02, 0.04, 0.16 }, .{ 0.05, 0.05, 0.045 }, .{ 0.05, 0.07, 0.04 } });
    var far = s.shape();
    try balloon(&far, .{ 60, 90, -700 }, 9);
    _ = try s.add(kit.black, far);
}

pub fn balloonPitch(s: *Stage) !void {
    s.sun(-60, 22, .{ .cirrus = 0.2, .fog_density = 0.00025, .fog_base = -900, .fog_falloff = 200 });
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ -4, 7, 14 }, .pitch = -14, .yaw = 14 }, .{ .frame = 22, .at = .{ -8, 7.5, 14 }, .pitch = -12, .yaw = 34 }, .{ .frame = 44, .at = .{ -12, 8, 12.5 }, .pitch = -10, .yaw = 48 } };
    try country(s, -900, 24000);
    try dome(s, .{ 0, -16, 0 }, 16, &dark_cloth);
    try dome(s, .{ -34, -14, -6 }, 14, &dark_cloth);
    try goal(s, .{ 0, 0.1, -3 }, 0);
    const kicker = try kit.person(s, .{ .top = .{ 0.65, 0.65, 0.66 }, .legs = .{ 0.02, 0.02, 0.05 } }, .spread);
    try kicker.put(s, .{ .position = .{ -1.6, 0.2, 2.4 }, .scale = 1, .rotation = turned(170, 0, 0) });
    var ball = s.shape();
    try ball.ball(.{ 0, 0, 0 }, splat(0.11));
    s.movers[0] = try s.add(.{ 0.7, 0.7, 0.7 }, ball);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const u = @min(t / 26, 1);
            try st.put(st.movers[0], .{ .position = .{ -3.4 + 4.4 * u, 6.4 - 4.6 * u * u, 3.6 - 6.8 * u }, .scale = 1.6, .rotation = stage.no_turn });
        }
    }.move;
}

pub fn biplane(s: *Stage) !void {
    s.sun(28, 32, .clear);
    s.keys = &.{.{ .at = .{ 0, 1.7, 0 }, .pitch = 2 }};
    var field = s.shape();
    try field.ground(0, 0, 900, 200, struct {
        fn at(x: f32, z: f32) f32 {
            return 0.03 * stage.hills(x / 3, z / 3);
        }
    }.at);
    _ = try s.add(.{ 0.17, 0.17, 0.04 }, field);
    var strip = s.shape();
    try strip.box(.{ 30, 0.03, -14 }, .{ 170, 0.1, 9 }, turned(24, 0, 0));
    _ = try s.add(.{ 0.05, 0.05, 0.052 }, strip);
    try kit.trees(s, .broad, .{ 0.14, 0.09, 0.02 }, 460, 0, -105, 160, 12, flat, struct {
        fn far(x: f32, z: f32) bool {
            return z < -80 - 0.15 * @abs(x);
        }
    }.far);
    var sheds = s.shape();
    for ([_]V{ .{ 55, 2.5, -62 }, .{ 78, 2.5, -56 }, .{ -52, 2.5, -58 }, .{ 12, 2, -76 } }) |p| try sheds.box(p, .{ 20, 5, 10 }, turned(14, 0, 0));
    _ = try s.add(.{ 0.55, 0.57, 0.6 }, sheds);
    const man = try kit.person(s, .{ .top = .{ 0.16, 0.16, 0.16 }, .legs = kit.black, .head = .{ 0.12, 0.07, 0.05 } }, .{ .elbow = .{ .{ 0.45, 1.2, 0.25 }, .{ -0.3, 1.2, 0 } }, .hand = .{ .{ 0.5, 1.25, 0.65 }, .{ -0.3, 0.95, 0.1 } } });
    @memcpy(s.movers[1..5], &man.parts);
    var yellow = s.shape();
    try yellow.tube(&.{ .{ 0, 0, 2.6 }, .{ 0, 0, 0 }, .{ 0, 0.1, -3.6 } }, &.{ 0.5, 0.48, 0.14 });
    for ([_]f32{ 1.0, -0.45 }) |y| try yellow.box(.{ 0, y, 1.0 }, .{ 9, 0.12, 1.4 }, stage.no_turn);
    try yellow.box(.{ 0, 0.15, -3.4 }, .{ 2.8, 0.07, 0.9 }, stage.no_turn);
    try yellow.box(.{ 0, 0.7, -3.5 }, .{ 0.07, 1.2, 0.9 }, stage.no_turn);
    for ([_]f32{ -3, -1, 1, 3 }) |x| try yellow.tube(&.{ .{ x, -0.4, 1.3 }, .{ x, 1.0, 1.3 } }, &.{0.03});
    s.movers[0] = try s.add(.{ 0.62, 0.3, 0.005 }, yellow);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            const u = t / 26;
            try st.put(st.movers[0], .{ .position = .{ -15 + 11 * u, 7 + 1.5 * u, -44 + 33 * u }, .scale = 1, .rotation = turned(-20, 2, 14 * u) });
            for (st.movers[1..5]) |part| try st.put(part, .{ .position = .{ e.at[0] - 0.42, 0.12, e.at[2] - 0.95 }, .scale = 1, .rotation = turned(150 - 140 * smooth(8, 20, t), 0, 0) });
        }
    }.move;
}
fn flat(_: f32, _: f32) f32 {
    return 0;
}
