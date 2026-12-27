//! A capsule that parts from its service module above the Earth, seen from the module. Both are made by tools/craft.zig;
//! camera, sun and drift are as measured in the reel.
const std = @import("std");
const bagel = @import("bagel");
const stage = @import("stage.zig");
const air = @import("air.zig");
const snow = @import("snow.zig");
const sea = @import("sea.zig");
const Stage = stage.Stage;
const V = stage.V;
const splat = stage.splat;
const turned = stage.turned;

/// Chips of ice and paint that the bolts throw off as they let go. They hang in the sun, and it shines through them.
pub const flecks = [_]bagel.GrainKind{
    .{ .count = 3_000_000, .colour = .{ 0.79, 0.84, 0.88 }, .density = 917, .forward = 0.5, .glint = 1, .flies = 8, .lies = 0, .adrift = true },
};

/// The craft's own axes, in which it was measured (x along it, towards the capsule), as they lie over the Earth, whose middle is
/// straight down.
const level: bagel.math.Quat = .{ -0.324415, 0, -0.160867, 0.932136 };

fn over(p: V) V {
    return bagel.math.rotate(level, p);
}

fn laid(i: bagel.Instance) bagel.Instance {
    return .{ .position = over(i.position), .scale = i.scale, .rotation = stage.times(level, i.rotation) };
}

/// The two where they are given, and what lies below.
fn craft(s: *Stage, module: bagel.Instance, capsule: bagel.Instance) !void {
    air.airless(s);
    s.sun(91.56, 48.27, .clear);
    s.environment.exposure -= 1.9;
    // The reel's edges take three pixels of 2560, and its whites burn out early.
    s.environment.lens.softness = 0.45;
    // Space is not black here but a very dark green, and so is every shade.
    s.environment.grade.slope = .{ 1.07, 1.02, 1.028 };
    s.environment.grade.offset = .{ 0, 0.05, 0.042 };
    s.environment.grade.power = @splat(1.15);
    // No air, so every bolt throws a shadow with a hard edge: by rays, which must know the bolts.
    s.app.renderer.shadows.contact = true;
    s.app.renderer.gi.ray_detail = 0.001;
    _ = try s.use("module", .ground, laid(module));
    // shortcut: the ball stands in for the Earth where the package `planet` is not there; it goes once that is merged.
    if (@hasField(bagel.Environment, "planet")) {
        s.environment.atmosphere = .measured;
        s.environment.ground_albedo = .{ 0.2, 0.24, 0.3 };
        s.environment.planet = .{ .altitude = 2_719_000, .weather = .{ .cloud_cover = 0.5, .cloud_height = 700, .cloud_thickness = 2600, .cloud_depth = 60, .cirrus = 0.3, .cirrus_cover = 0.4, .wind_speed = 7 } };
    } else _ = try s.use("globe", .ground, laid(stage.place.still));
    s.movers[0] = try s.addAt((try s.model("capsule")).?, laid(capsule));
}

/// Nothing holds it any more: it goes straight on and keeps turning.
fn adrift(t: f32) bagel.Instance {
    return .{
        .position = V{ 0.907, -0.098, 0.397 } + V{ 0.01527, -0.00192, 0.00438 } * splat(t),
        .scale = 1,
        .rotation = turned(4.55 + 0.0615 * t, 0, 1 + 0.018 * t),
    };
}

/// Two seconds earlier, from the panel on the far side, which the sun does not reach: all that faces us has its light from
/// the Earth. The craft is the same all round but for what is turned with it by `far`.
pub fn capsuleJoint(s: *Stage) !void {
    s.turns = &.{};
    s.keys = &.{
        .{ .at = .{ -1.057, -4.024, -5.036 }, .yaw = 159.80, .pitch = 46.13, .roll = 172.28 },
        .{ .frame = 6, .at = .{ -1.070, -4.012, -5.074 }, .yaw = 159.67, .pitch = 45.59, .roll = 172.19 },
        .{ .frame = 12, .at = .{ -0.974, -4.041, -5.045 }, .yaw = 160.91, .pitch = 46.27, .roll = 172.97 },
        .{ .frame = 18, .at = .{ -0.951, -4.065, -5.067 }, .yaw = 161.08, .pitch = 46.37, .roll = 173.38 },
        .{ .frame = 24, .at = .{ -0.985, -4.064, -5.133 }, .yaw = 160.59, .pitch = 45.66, .roll = 173.14 },
        .{ .frame = 30, .at = .{ -1.034, -4.087, -5.158 }, .yaw = 159.54, .pitch = 45.33, .roll = 172.06 },
        .{ .frame = 36, .at = .{ -1.044, -4.141, -5.129 }, .yaw = 159.05, .pitch = 45.90, .roll = 171.65 },
        .{ .frame = 42, .at = .{ -1.085, -4.174, -5.143 }, .yaw = 158.20, .pitch = 45.94, .roll = 171.18 },
        .{ .frame = 48, .at = .{ -1.119, -4.174, -5.198 }, .yaw = 157.71, .pitch = 45.30, .roll = 170.90 },
        .{ .frame = 54, .at = .{ -1.102, -4.189, -5.212 }, .yaw = 157.71, .pitch = 45.29, .roll = 170.83 },
        .{ .frame = 58, .at = .{ -1.055, -4.208, -5.212 }, .yaw = 158.34, .pitch = 45.59, .roll = 171.34 },
    };
    const far = struct {
        /// Half round the axis and a little less: `p`, given as this camera's side has it.
        fn side(p: bagel.Instance) bagel.Instance {
            const roll = turned(0, 171.4, 0);
            return .{ .position = bagel.math.rotate(roll, p.position), .scale = 1, .rotation = stage.times(roll, p.rotation) };
        }
        /// Shut until the bolts let go. Its own far side is what this camera sees.
        fn capsule(t: f32) bagel.Instance {
            const since = @max(0, t - 5.7);
            return side(.{ .position = V{ -0.17, 0, 0 } + V{ 0.016, -0.0011, 0 } * splat(since), .scale = 1, .rotation = stage.times(turned(0.06 * since, 0, -0.061 * since), turned(0, -171.4, 0)) });
        }
        /// The arm that held the cables swings out on a spring, a little too far, and back.
        fn arm(t: f32) bagel.Instance {
            const since = @max(0, t + 0.5);
            const left = @exp(-0.24 * since) * (@cos(0.3 * since) + 0.8 * @sin(0.3 * since));
            const at = -0.86;
            const lean = turned(0, at * -std.math.deg_per_rad, 0);
            const out = V{ 0, @sin(@as(f32, at)), @cos(@as(f32, at)) };
            return side(.{ .position = V{ -0.42, 0, 0 } + out * splat(2.73), .scale = 1, .rotation = stage.times(lean, bagel.math.axisAngle(.{ 0, 1, 0 }, (32 * left - 22.4) * std.math.rad_per_deg)) });
        }
        fn move(st: *Stage, t: f32) !void {
            try st.put(st.movers[0], laid(capsule(t)));
            try st.put(st.movers[1], laid(arm(t)));
            // What the bolts burnt off: thick over the joint, where the sun reaches it, and thin all round it, more and more.
            const S = struct {
                var gas: [4]bagel.Dust = undefined;
                var glow: [1]bagel.Lamp = undefined;
            };
            S.gas = .{
                .{ .centre = over(.{ 0.52 + 0.006 * t, 1.15, -2.45 }), .half = @splat(0.34), .density = 0.2 + 0.3 * stage.smooth(0, 8, t), .puff = true },
                .{ .centre = over(.{ 0.56 + 0.006 * t, 1.1, -2.5 }), .half = @splat(0.8), .density = 0.01 + 0.03 * stage.smooth(0, 8, t), .puff = true },
                .{ .centre = over(.{ 0.7 + 0.006 * t, 1.6, -2 }), .half = @splat(1.7), .density = 0.002 + 0.007 * stage.smooth(0, 10, t), .puff = true },
                .{ .centre = over(.{ 2.3, 1.4, -1.4 }), .half = @splat(2.9), .density = 0.0001 + 0.0011 * stage.smooth(0, 9, t) + 0.0011 * stage.smooth(8, 40, t), .puff = true },
            };
            st.environment.dust = &S.gas;
            // The gas lights what stands beside it.
            S.glow = .{.{ .position = over(.{ 0.5, 1.15, -2.75 }), .light = splat(20_000 * stage.smooth(-2, 8, t)), .radius = 0.3, .reach = 4, .highlight = 0 }};
            st.lamps = &S.glow;
            if (t < 3) return;
            // From the joint's sunlit side, and away with the capsule: the module and the arm stay clean. The most come as it
            // opens; as they thin out others follow, to the end, most of them too fine to be seen one by one.
            // The first are thrown the hardest: within a third of a second they are everywhere.
            const burst: f32 = if (t < 8) 4 else 1;
            for (0..18) |i| {
                const a = std.math.degreesToRadians(-35 + 175.0 / 17.0 * @as(f32, @floatFromInt(i)));
                const out = V{ 0, @sin(a), @cos(a) };
                st.app.throwGrains(.{ .kind = snow.grains.len + sea.spray.len, .count = @intFromFloat(80_000 * (1 - 0.45 * @max(@sin(a), 0)) * @min(st.app.frame_seconds, 0.05)), .at = over(V{ 0.05, 0, 0 } + out * splat(2.5)), .along = over(V{ 0, @cos(a), -@sin(a) } * splat(0.24)), .round = 0.04, .velocity = over((V{ 3.6, 0, 0 } + out * splat(2.6)) * splat(burst)), .scatter = 2.8 * burst, .size = .{ 0.0003, 0.0007 }, .uneven = 0.5 });
            }
        }
    };
    try craft(s, far.side(stage.place.still), far.capsule(0));
    _ = try s.use("socket", .ground, laid(far.side(stage.place.still)));
    s.movers[1] = try s.addAt((try s.model("arm")).?, laid(far.arm(0)));
    s.environment.exposure -= 1.9;
    // Nothing in the reel is black here: gas and glass lift the darkest to a twentieth.
    s.environment.grade.slope = @splat(1);
    s.environment.grade.offset = .{ 0.055, 0.07, 0.078 };
    // The camera takes the Earth's light for white here, nearly. The sun stands just past the edge, and its glass is clean.
    s.environment.grade.white = .{ 1.08, 1, 0.92 };
    s.environment.lens.glare = 0.001;
    s.environment.lens.softness = 0.7;
    // As short as the flecks show: they are dots, not streaks.
    s.environment.lens.shutter = 1.0 / 1500.0;
    s.move = far.move;
}

pub fn capsuleParting(s: *Stage) !void {
    s.turns = &.{};
    s.keys = &.{
        .{ .at = .{ -1.207, 4.758, 5.430 }, .yaw = 26.02, .pitch = -41.45, .roll = -0.16 },
        .{ .frame = 12, .at = .{ -1.255, 4.744, 5.414 }, .yaw = 26.77, .pitch = -41.47, .roll = -0.26 },
        .{ .frame = 24, .at = .{ -1.259, 4.755, 5.406 }, .yaw = 27.02, .pitch = -41.54, .roll = -0.48 },
        .{ .frame = 36, .at = .{ -1.238, 4.773, 5.463 }, .yaw = 26.82, .pitch = -41.35, .roll = -0.36 },
        .{ .frame = 48, .at = .{ -1.198, 4.796, 5.488 }, .yaw = 26.37, .pitch = -41.34, .roll = -0.46 },
        .{ .frame = 60, .at = .{ -1.211, 4.804, 5.507 }, .yaw = 26.65, .pitch = -41.27, .roll = -0.56 },
    };
    try craft(s, stage.place.still, adrift(0));
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            try st.put(st.movers[0], laid(adrift(t)));
        }
    }.move;
}
