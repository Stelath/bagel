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

/// The two where they are given, and what lies below.
fn craft(s: *Stage, module: bagel.Instance, capsule: bagel.Instance) !void {
    air.airless(s);
    s.sun(142.6, 47.7, .clear);
    s.environment.exposure -= 1.9;
    // The reel's edges take three pixels of 2560, and its whites burn out early.
    s.environment.lens.softness = 0.45;
    // Space is not black here but a very dark green, and so is every shade.
    s.environment.grade.slope = .{ 1.07, 1.016, 1.037 };
    s.environment.grade.offset = .{ 0, 0.054, 0.033 };
    s.environment.grade.power = @splat(1.15);
    // No air, so every bolt throws a shadow with a hard edge: by rays, which must know the bolts.
    s.app.renderer.shadows.contact = true;
    s.app.renderer.gi.ray_detail = 0.001;
    _ = try s.use("module", .ground, module);
    _ = try s.use("globe", .ground, stage.place.still);
    s.movers[0] = try s.addAt((try s.model("capsule")).?, capsule);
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
        .{ .at = .{ -0.321, -0.240, -6.520 }, .yaw = 175.39, .pitch = 12.14, .roll = -157.62 },
        .{ .frame = 6, .at = .{ -0.341, -0.212, -6.544 }, .yaw = 175.03, .pitch = 11.72, .roll = -157.69 },
        .{ .frame = 12, .at = .{ -0.238, -0.222, -6.529 }, .yaw = 176.14, .pitch = 11.88, .roll = -157.57 },
        .{ .frame = 18, .at = .{ -0.211, -0.220, -6.558 }, .yaw = 176.30, .pitch = 11.91, .roll = -157.26 },
        .{ .frame = 24, .at = .{ -0.251, -0.189, -6.613 }, .yaw = 175.64, .pitch = 11.46, .roll = -157.28 },
        .{ .frame = 30, .at = .{ -0.293, -0.206, -6.652 }, .yaw = 174.82, .pitch = 11.54, .roll = -157.77 },
        .{ .frame = 36, .at = .{ -0.283, -0.266, -6.663 }, .yaw = 174.81, .pitch = 12.20, .roll = -157.83 },
        .{ .frame = 42, .at = .{ -0.314, -0.294, -6.698 }, .yaw = 174.31, .pitch = 12.54, .roll = -157.80 },
        .{ .frame = 48, .at = .{ -0.352, -0.271, -6.745 }, .yaw = 173.67, .pitch = 12.17, .roll = -157.86 },
        .{ .frame = 54, .at = .{ -0.333, -0.269, -6.764 }, .yaw = 173.67, .pitch = 12.16, .roll = -157.94 },
        .{ .frame = 58, .at = .{ -0.282, -0.269, -6.770 }, .yaw = 174.21, .pitch = 12.19, .roll = -157.76 },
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
            try st.put(st.movers[0], capsule(t));
            try st.put(st.movers[1], arm(t));
            // What the bolts burnt off: thick over the joint, where the sun reaches it, and thin all round it, more and more.
            const S = struct {
                var gas: [3]bagel.Dust = undefined;
            };
            S.gas = .{
                .{ .centre = .{ 0.58 + 0.006 * t, 1.4, -2.1 }, .half = @splat(0.65), .density = 0.035 + 0.03 * stage.smooth(0, 8, t), .puff = true },
                .{ .centre = .{ 0.7 + 0.006 * t, 1.6, -2 }, .half = @splat(1.7), .density = 0.002 + 0.007 * stage.smooth(0, 10, t), .puff = true },
                .{ .centre = .{ 2.3, 1.7, -1.4 }, .half = @splat(2.9), .density = 0.0003 + 0.0021 * stage.smooth(4, 40, t), .puff = true },
            };
            st.environment.dust = &S.gas;
            if (t < 3) return;
            // From the joint's sunlit side, and away with the capsule: the module and the arm stay clean. The most come as it
            // opens; as they thin out others follow, to the end, most of them too fine to be seen one by one.
            // The first are thrown the hardest: within a third of a second they are everywhere.
            const burst: f32 = if (t < 8) 4 else 1;
            const rate: f32 = if (t < 9) 1_900_000 else 1_300_000;
            for (0..18) |i| {
                const a = std.math.degreesToRadians(-25 + 190.0 / 17.0 * @as(f32, @floatFromInt(i)));
                const out = V{ 0, @sin(a), @cos(a) };
                st.app.throwGrains(.{ .kind = snow.grains.len + sea.spray.len + 1, .count = @intFromFloat(rate / 18 * @min(st.app.frame_seconds, 0.05)), .at = V{ 0.05, 0, 0 } + out * splat(2.5), .along = V{ 0, @cos(a), -@sin(a) } * splat(0.24), .round = 0.04, .velocity = (V{ 3.6, 0, 0 } + out * splat(2.6)) * splat(burst), .scatter = 2.8 * burst, .size = .{ 0.0002, 0.0021 }, .uneven = 0.5 });
            }
        }
    };
    try craft(s, far.side(stage.place.still), far.capsule(0));
    _ = try s.use("socket", .ground, far.side(stage.place.still));
    s.movers[1] = try s.addAt((try s.model("arm")).?, far.arm(0));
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
        .{ .at = .{ -2.005, -0.136, 7.039 }, .yaw = 26.11, .pitch = 1.01, .roll = -0.4 },
        .{ .frame = 12, .at = .{ -2.048, -0.151, 7.012 }, .yaw = 26.67, .pitch = 0.99, .roll = 0.01 },
        .{ .frame = 24, .at = .{ -2.056, -0.139, 7.012 }, .yaw = 26.86, .pitch = 0.92, .roll = -0.04 },
        .{ .frame = 36, .at = .{ -2.035, -0.154, 7.07 }, .yaw = 26.71, .pitch = 1.11, .roll = -0.06 },
        .{ .frame = 48, .at = .{ -2.001, -0.14, 7.108 }, .yaw = 26.37, .pitch = 1.12, .roll = -0.46 },
        .{ .frame = 60, .at = .{ -2.014, -0.149, 7.127 }, .yaw = 26.58, .pitch = 1.19, .roll = -0.38 },
    };
    try craft(s, stage.place.still, adrift(0));
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            try st.put(st.movers[0], adrift(t));
        }
    }.move;
}
