//! Forest scene setup. The engine owns rendering, streaming and the frame loop.
const std = @import("std");
const bagel = @import("bagel");
const reserve = @import("reference.zig");
const camera = @import("camera.zig");
const sound = @import("sound.zig");

pub const update = camera.update;

/// Called by the entry point once a frame of a run with sound, after the camera has moved.
pub fn listen(app: *bagel.App, dt: f32) void {
    sound.update(app, camera.walking, dt);
}

/// Trees and shrubs draw from their instances nearer than this, past about 440 m as voxels, and over the engine's
/// 100 m band after it, which the regions kept loaded reach to and no further; past it trees draw from the world's
/// canopy maps (tools/world/canopy.zig).
const handover = 1000;
const world_radius = handover + 100;
/// With `--without canopy`: every region loaded, so instances draw to the horizon.
const horizon_radius = 12_000;

pub fn init(app: *bagel.App) !void {
    const world = try app.openWorld(if (app.canopy) world_radius else horizon_radius);
    const reference = world.populated("pasture_oak");
    // Set by films of trees in a storm: at 20 m/s a crown goes some 20 cm as a whole and its boughs as far again against it.
    const broad: @FieldType(bagel.WorldKind, "wind") = .{ .wood = .{ .bend = 1, .branch = 3.5 }, .foliage = .{ .bend = 1, .branch = 3.5, .flutter = 1 } };
    // These have 128 voxels along their longest side (build.zig): they turn where one is one and a quarter pixels, 88 m off at 1080 lines.
    // At twice that size crowns are soft and a little redder than their leaves; at half of it a gale in the closed wood costs 2 ms more.
    const fine = 160;
    const kinds = [_]bagel.WorldKind{
        .{ .kind = "broadleaf", .mesh = "tree", .switch_px = fine, .wind = broad },
        // Needles flutter less than leaves, and the trunk is stiffer.
        .{ .kind = "conifer", .mesh = "conifer", .wind = .{ .wood = .{ .bend = 0.8, .branch = 0.7 }, .foliage = .{ .bend = 0.8, .branch = 0.7, .flutter = 0.5 } } },
        // The bend grows with height squared, so a bush a metre or two tall needs more of it to be seen to move.
        .{ .kind = "shrub", .mesh = "shrub", .wind = .{ .wood = .{ .bend = 6, .branch = 3 }, .foliage = .{ .bend = 6, .branch = 3, .flutter = 1.5 } } },
        .{ .kind = "fern", .mesh = "fern", .minimum_px = 4, .wind = .{ .wood = .{ .bend = 6, .branch = 3 }, .foliage = .{ .bend = 6, .branch = 3, .flutter = 1.5 } } },
        .{ .kind = "stump", .mesh = "stump", .minimum_px = 4 },
        // Rocks stay clusters at every distance: as voxels their outline blocks against the sky, and their
        // clusters cover very few pixels out at the horizon.
        .{ .kind = "rock", .mesh = "rock", .switch_px = 1e-6, .minimum_px = 3.5 },
        .{ .kind = "beech", .mesh = "beech", .wind = broad },
        .{ .kind = "birch", .mesh = "birch", .wind = broad },
        .{ .kind = "pasture_oak", .mesh = "pasture_oak", .wind = broad },
        .{ .kind = "field_beech", .mesh = "field_beech", .wind = broad },
        .{ .kind = "alder", .mesh = "alder", .wind = broad },
        .{ .kind = "dome_tree", .mesh = "dome_tree", .wind = broad },
        .{ .kind = "layered_tree", .mesh = "layered_tree", .wind = broad },
        .{ .kind = "airy_tree", .mesh = "airy_tree", .wind = broad },
        .{ .kind = "bush_tree", .mesh = "bush_tree", .wind = broad },
        .{ .kind = "tall_tree", .mesh = "tall_tree", .switch_px = fine, .wind = broad },
        .{ .kind = "tall_tree_light", .mesh = "tall_tree_light", .switch_px = fine, .wind = broad },
        .{ .kind = "tall_tree_dark", .mesh = "tall_tree_dark", .switch_px = fine, .wind = broad },
        .{ .kind = "broadleaf_2", .mesh = "tree_2", .switch_px = fine, .wind = broad },
        .{ .kind = "broadleaf_3", .mesh = "tree_3", .switch_px = fine, .wind = broad },
        .{ .kind = "broadleaf_4", .mesh = "tree_4", .switch_px = fine, .wind = broad },
    };
    var used: [kinds.len]bagel.WorldKind = undefined;
    var count: usize = 0;
    for (kinds) |k| if (world.populated(k.kind)) {
        used[count] = k;
        count += 1;
    };
    try app.drawWorld(.{
        .kinds = used[0..count],
        // The ground sets build.zig bakes, each over the weight map the world tool writes for it (tools/world/cover.zig).
        .ground = &.{
            .{ .set = "litter", .map = "ground_litter", .relief = 0.026, .varied = !reference, .blades = if (reference) .{ .rosettes = true, .density = 14, .height = 0.185, .colour = .{ 0.056, 0.138, 0.026 } } else null },
            .{ .set = "meadow", .map = "ground_meadow", .flowers = "density_flowers", .blades = if (reference) .{ .mixed = true, .density = 640, .height = 0.45, .colour = .{ 0.064, 0.138, 0.0120 } } else .{ .density = 1200, .height = 0.35, .colour = .{ 0.120, 0.163, 0.027 } } },
            .{ .set = "moss", .map = "ground_moss" },
            .{ .set = "rock", .map = "ground_rock", .excludes_grass = true, .relief = 0.036 },
            .{ .set = "pebbles", .map = "ground_pebbles", .excludes_grass = true, .relief = 0.054 },
        },
        .canopy = if (app.canopy) .{ .shape = "canopy_shape", .look = "canopy_look", .handover = handover } else null,
        // A clear stream stained a little by the forest: the water's trial's values (docs/plan.md, milestone 13).
        .water = .{ .absorption = .{ 0.9, 0.35, 0.25 }, .scattering = .{ 0.04, 0.05, 0.05 } },
    });
    app.environment.exposure_compensation = 0.72;
    app.environment.tone_curve = .agx_contrast;
    // Place the weather layers relative to the lowest terrain.
    app.environment.weather.fog_base += world.index.low;
    // Summer visibility. Preserve the cloudless path and the dense fog presets.
    const sky = &app.environment.weather;
    if (sky.fog_density == 0 and sky.cloud_cover > 0) {
        sky.fog_density = 0.000035;
        sky.fog_falloff = 750;
        sky.cloud_cover *= 0.72;
        sky.cloud_depth *= 0.55;
    }
    app.environment.weather.mist_base += world.index.low;
    app.environment.foliage_variation = 0.80;
    if (reference) {
        try reserve.dress(app, world);
        app.setQuality(.native);
        app.environment.tone_curve = .agx_detail;
        app.error_px = 0.74;
        app.setEffects(.{ .screen_bounce = true, .irradiance_volume = true, .fine_casters = true, .voxel_switch_px = 28, .grass_range = 2.4 });
        app.environment.tree_height = 15;
        app.environment.far_ridges = 1050;
        // A clearer noon blue than the standard air's, which AgX turns towards violet.
        app.environment.atmosphere.rayleigh_scattering[1] = 15.4e-6;
        app.environment.atmosphere.rayleigh_scattering[2] = 37e-6;
        app.environment.ground_albedo = .{ 0.155, 0.185, 0.096 };
        if (sky.cloud_cover == 0 and sky.fog_density == 0 and sky.wetness == 0) {
            sky.cloud_height = 1160;
            sky.cloud_cover = 0.27;
            sky.cloud_depth = 9;
            sky.wind_speed = 2.6;
            sky.wind_direction = 0.65;
            sky.fog_density = 0.00011;
            sky.fog_shadow_range = 58;
            sky.fog_falloff = 700;
            // Here in their drift the clouds leave the meadow, the cliff and the bank in the sun.
            app.environment.seconds = 337560;
        }
        sky.cloud_thickness = 320;
        sky.cirrus = 0.36;
        app.environment.exposure_compensation = 1.17;
        app.environment.exposure = app.environment.meteredExposure();
    }
    // Fallen leaves and sticks on the ground set that shows them, as far off as one leaf can be told from the next.
    for (bagel.mesh_names) |name| if (std.mem.eql(u8, name, "litter")) {
        const mask = try world.readMap(app.allocator, "ground_litter");
        defer app.allocator.free(mask);
        try app.addGroundCover(mask, &.{
            .{ .mesh = try app.addDetailMesh(name, .{ .minimum_px = 40 }), .rule = .{ .groups = 90, .scale = 1.1, .align_normal = true, .seed = 21 } },
            .{ .mesh = try app.addDetailMesh("sticks", .{ .minimum_px = 24 }), .rule = .{ .groups = 26, .align_normal = true, .seed = 22 } },
        });
    };
    camera.init(app, world, reference);
    try sound.init(app, world, reference);
}
