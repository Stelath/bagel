//! The film's shots in order: where each starts, in frames of `rate`, and the lens it is seen through.
const std = @import("std");
const Stage = @import("stage.zig").Stage;
const snow = @import("snow.zig");
const sea = @import("sea.zig");
const dirt = @import("dirt.zig");
const fjord = @import("fjord.zig");
const land = @import("land.zig");
const air = @import("air.zig");
const craft = @import("craft.zig");
const dark = @import("dark.zig");

pub const rate = 30000.0 / 1001.0;
pub const frames = 5979;

pub const Shot = struct {
    name: []const u8,
    from: u32,
    /// Degrees from the bottom of the picture to its top before the glass bends it, and how far it does (`Lens.distortion`).
    /// 97 and 0.5 come out as an action camera's wide view, 130 and 0.65 as its widest.
    fov: f32 = 97,
    bend: f32 = 0.5,
    /// Or drawn through a true wide lens (`Lens.wide`), for which `fov` is what the picture shows from bottom to top.
    wide: f32 = 0,
    build: *const fn (*Stage) anyerror!void,
};

pub const all = [_]Shot{
    .{ .name = "title", .from = 0, .fov = 40, .bend = 0, .build = dark.title },
    .{ .name = "dusk_barrel", .from = 75, .fov = 97, .bend = 0.4, .build = sea.duskBarrel },
    .{ .name = "gilded_clouds", .from = 131, .fov = 75, .bend = 0.2, .build = air.gildedClouds },
    .{ .name = "orbit", .from = 194, .fov = 32, .bend = 0, .build = air.orbit },
    .{ .name = "house_fire", .from = 250, .fov = 110, .bend = 0.55, .build = dark.houseFire },
    .{ .name = "summit_ridge", .from = 317, .fov = 100, .bend = 0.45, .build = snow.summitRidge },
    .{ .name = "start_hut", .from = 440, .fov = 135, .bend = 0.68, .build = dark.startHut },
    .{ .name = "dirt_edge", .from = 487, .fov = 110, .bend = 0.5, .build = dirt.dirtEdge },
    .{ .name = "snow_vehicle", .from = 559, .fov = 110, .bend = 0.5, .build = snow.snowVehicle },
    .{ .name = "grey_cockpit", .from = 618, .fov = 125, .bend = 0.6, .build = air.greyCockpit },
    .{ .name = "rope_swing", .from = 676, .fov = 100, .bend = 0.45, .build = land.ropeSwing },
    .{ .name = "peak_selfie", .from = 735, .fov = 140, .bend = 0.72, .build = snow.peakSelfie },
    .{ .name = "eagle", .from = 802, .fov = 85, .bend = 0.3, .build = land.eagle },
    .{ .name = "shark_school", .from = 863, .fov = 90, .bend = 0.35, .build = sea.sharkSchool },
    .{ .name = "yellow_plane", .from = 925, .fov = 105, .bend = 0.5, .build = air.yellowPlane },
    .{ .name = "rock_spire", .from = 976, .fov = 142, .bend = 0.74, .build = air.rockSpire },
    .{ .name = "palm_island", .from = 1045, .fov = 105, .bend = 0.5, .build = air.palmIsland },
    .{ .name = "great_falls", .from = 1103, .fov = 95, .bend = 0.4, .build = sea.greatFalls },
    .{ .name = "flower_trail", .from = 1167, .fov = 110, .bend = 0.5, .build = land.flowerTrail },
    .{ .name = "dolphin_surf", .from = 1284, .fov = 97, .bend = 0.45, .build = sea.dolphinSurf },
    .{ .name = "dog_trail", .from = 1412, .fov = 114, .bend = 0, .build = land.dogTrail },
    .{ .name = "steep_face", .from = 1479, .fov = 138, .bend = 0.7, .build = snow.steepFace },
    .{ .name = "tower", .from = 1714, .fov = 115, .bend = 0.5, .build = land.tower },
    .{ .name = "ochre_ridge", .from = 1818, .fov = 115, .bend = 0.5, .build = dirt.ochreRidge },
    .{ .name = "couloir", .from = 1898, .fov = 140, .bend = 0.72, .build = snow.couloir },
    .{ .name = "hill_jump", .from = 1977, .fov = 75, .bend = 0.2, .build = dirt.hillJump },
    .{ .name = "spark_tunnel", .from = 2078, .fov = 90, .bend = 0.35, .build = dark.sparkTunnel },
    .{ .name = "paraglider", .from = 2141, .fov = 140, .bend = 0.72, .build = air.paraglider },
    .{ .name = "garden_train", .from = 2203, .fov = 85, .bend = 0.3, .build = land.gardenTrain },
    .{ .name = "bike_ridge", .from = 2248, .fov = 115, .bend = 0.5, .build = dirt.bikeRidge },
    .{ .name = "green_slope", .from = 2324, .fov = 140, .bend = 0.72, .build = land.greenSlope },
    .{ .name = "snow_tow", .from = 2446, .fov = 163, .bend = 0, .wide = 0.35, .build = snow.snowTow },
    .{ .name = "kayak", .from = 2477, .fov = 105, .bend = 0.45, .build = sea.kayak },
    .{ .name = "night_run", .from = 2526, .fov = 115, .bend = 0.5, .build = dark.nightRun },
    .{ .name = "orca", .from = 2569, .fov = 85, .bend = 0.3, .build = sea.orca },
    .{ .name = "cornice", .from = 2689, .fov = 100, .bend = 0.45, .build = snow.cornice },
    .{ .name = "inside_fire", .from = 2761, .fov = 110, .bend = 0.55, .build = dark.insideFire },
    .{ .name = "moor_horses", .from = 2901, .fov = 100, .bend = 0.45, .build = land.moorHorses },
    .{ .name = "pillow_fall", .from = 2990, .fov = 97, .bend = 0.45, .build = snow.pillowFall },
    .{ .name = "rock_gully", .from = 3217, .fov = 74.6, .bend = 0.04, .build = snow.rockGully },
    .{ .name = "ramp_rider", .from = 3361, .fov = 54, .bend = 0.2, .build = dirt.rampRider },
    .{ .name = "ramp_foot", .from = 3400, .fov = 118.9, .bend = 0.494, .build = dirt.rampFoot },
    .{ .name = "ramp_wide", .from = 3434, .fov = 92.8, .bend = 0.226, .build = dirt.rampWide },
    .{ .name = "road_rider", .from = 3487, .fov = 97, .bend = 0.45, .build = fjord.roadRider },
    .{ .name = "smoke_summit", .from = 3514, .fov = 115, .bend = 0.5, .build = fjord.smokeSummit },
    .{ .name = "town_alley", .from = 3614, .fov = 125, .bend = 0.6, .build = land.townAlley },
    .{ .name = "gorge_drop", .from = 3705, .fov = 135, .bend = 0.68, .build = fjord.gorgeDrop },
    .{ .name = "whale_below", .from = 3846, .fov = 90, .bend = 0.35, .build = sea.whaleBelow },
    .{ .name = "whale_breach", .from = 3895, .fov = 90, .bend = 0.35, .build = sea.whaleBreach },
    .{ .name = "wingsuit_road", .from = 4089, .fov = 117.5, .bend = 0, .wide = 0.49, .build = fjord.wingsuitRoad },
    .{ .name = "road_pass", .from = 4165, .fov = 125, .bend = 0, .wide = 0.49, .build = fjord.roadPass },
    .{ .name = "balloon_goal", .from = 4216, .fov = 100, .bend = 0.45, .build = air.balloonGoal },
    .{ .name = "balloon_pitch", .from = 4284, .fov = 97, .bend = 0.45, .build = air.balloonPitch },
    .{ .name = "forest_pool", .from = 4329, .fov = 125, .bend = 0.6, .build = sea.forestPool },
    .{ .name = "plane_over_pier", .from = 4391, .fov = 130, .bend = 0.65, .build = air.planeOverPier },
    .{ .name = "balloon_leap", .from = 4439, .fov = 145, .bend = 0.77, .build = air.balloonLeap },
    .{ .name = "dry_trail", .from = 4519, .fov = 115, .bend = 0.5, .build = dirt.dryTrail },
    .{ .name = "powder_forest", .from = 4576, .fov = 140, .bend = 0.72, .build = snow.powderForest },
    .{ .name = "dolphin_pod", .from = 4701, .fov = 135, .bend = 0.68, .build = sea.dolphinPod },
    .{ .name = "ramp_leap", .from = 4825, .fov = 110.2, .bend = 0.226, .build = dirt.rampLeap },
    .{ .name = "ramp_side", .from = 4906, .fov = 113.7, .bend = 0.665, .build = dirt.rampSide },
    .{ .name = "ramp_flip", .from = 4945, .fov = 145, .bend = 0.77, .build = dirt.rampFlip },
    .{ .name = "bright_barrel", .from = 5003, .fov = 104, .bend = 0, .wide = 1, .build = sea.brightBarrel },
    .{ .name = "high_cockpit", .from = 5071, .fov = 125, .bend = 0.6, .build = air.highCockpit },
    .{ .name = "over_shoulder", .from = 5130, .fov = 115, .bend = 0.5, .build = air.overShoulder },
    .{ .name = "capsule_joint", .from = 5191, .fov = 41.75, .bend = 0.084, .build = craft.capsuleJoint },
    .{ .name = "capsule_parting", .from = 5250, .fov = 41.75, .bend = 0.084, .build = craft.capsuleParting },
    .{ .name = "wide_road", .from = 5311, .fov = 110, .bend = 0.5, .build = land.wideRoad },
    .{ .name = "seabed", .from = 5373, .fov = 95, .bend = 0.4, .build = sea.seabed },
    .{ .name = "sky_disc", .from = 5430, .fov = 145, .bend = 0.77, .build = air.skyDisc },
    .{ .name = "surf_laugh", .from = 5464, .fov = 125, .bend = 0.6, .build = sea.surfLaugh },
    .{ .name = "biplane", .from = 5489, .fov = 110, .bend = 0.5, .build = air.biplane },
    .{ .name = "neon_alley", .from = 5515, .fov = 115, .bend = 0.5, .build = dark.neonAlley },
    .{ .name = "end_title", .from = 5556, .fov = 40, .bend = 0, .build = dark.title },
    .{ .name = "orbit_hold", .from = 5679, .fov = 32, .bend = 0, .build = air.orbit },
};

/// The shot frame `frame` belongs to.
pub fn at(frame: f32) usize {
    var i: usize = 0;
    while (i + 1 < all.len and frame >= @as(f32, @floatFromInt(all[i + 1].from))) i += 1;
    return i;
}

/// The frame after shot `i`'s last.
pub fn end(i: usize) u32 {
    return if (i + 1 < all.len) all[i + 1].from else frames;
}

comptime {
    @setEvalBranchQuota(10_000);
    for (0..all.len) |i| std.debug.assert(all[i].from < end(i));
}
