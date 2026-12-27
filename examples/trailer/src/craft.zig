//! A capsule that parts from its service module above the Earth, seen from the module. Both are made by tools/craft.zig;
//! camera, sun and drift are as measured in the reel.
const bagel = @import("bagel");
const stage = @import("stage.zig");
const air = @import("air.zig");
const Stage = stage.Stage;
const V = stage.V;
const splat = stage.splat;
const turned = stage.turned;

/// The module where it stands, the capsule `parted` frames after the first of the parting shot, and what lies below.
fn craft(s: *Stage, parted: f32) !void {
    air.airless(s);
    s.sun(142.6, 47.7, .clear);
    s.environment.exposure -= 1.9;
    // Its whites burn out early.
    s.environment.grade.slope = @splat(1.07);
    s.environment.grade.power = @splat(1.15);
    // No air, so every bolt throws a shadow with a hard edge: by rays, which must know the bolts.
    s.app.renderer.shadows.contact = true;
    s.app.renderer.gi.ray_detail = 0.001;
    _ = try s.use("module", .ground, stage.place.still);
    _ = try s.use("globe", .ground, stage.place.still);
    s.movers[0] = try s.addAt((try s.model("capsule")).?, adrift(parted));
}

/// Nothing holds it any more: it goes straight on and keeps turning.
fn adrift(t: f32) bagel.Instance {
    return .{
        .position = V{ 0.907, -0.098, 0.397 } + V{ 0.01527, -0.00192, 0.00438 } * splat(t),
        .scale = 1,
        .rotation = turned(4.55 + 0.0615 * t, 0, 1 + 0.018 * t),
    };
}

pub fn capsuleJoint(s: *Stage) !void {
    s.keys = &.{.{ .at = .{ 0.9, 0.4, 7.0 }, .yaw = 4, .roll = 38, .pitch = -2 }};
    try craft(s, -50);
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
    try craft(s, 0);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            try st.put(st.movers[0], adrift(t));
        }
    }.move;
}
