//! The sky and the haze, for the seam in shaders/sky.slang: the tables of Hillaire 2020 (shaders/air.slang), each
//! drawn by a full-screen fragment pass into an `rgba16_float` texture and rebuilt only when what it depends on
//! changes. Sizes and parameterisations are the paper's reference implementation's.
//!
//! | Table | Texels | Across, down | Rebuilt when |
//! |---|---|---|---|
//! | Transmittance | 256 x 64 | Bruneton's distance to the top, height | the air or the ground's albedo changes |
//! | Multiple scattering | 32 x 32 | sun's cosine, height | as transmittance |
//! | Sky view | 192 x 108 | azimuth from the sun (square root), angle from the horizon (squared, sky above, ground below) | also the sun moves, or the camera's height by more than 10 m or a tenth, or a planet below (shaders/planetview.slang) |
//! | Irradiance | 32 x 32, below the sky view | normal's azimuth from the sun 0 to pi, angle from straight up | with the sky view |
//! | Haze | 32 layers of 32 x 32, 8 across, below the irradiance | the view's pixels, distance 32 km ((k + 1) / 32)^2 | also the camera moves |
//!
//! The last three share one 256 x 536 texture, so that a shading pass samples one texture for the sky, with the cloud
//! map (src/render/clouds.zig) below them, written once.
//!
//! Values are per unit of the sun's illuminance outside the atmosphere, so the sun's strength alone changes nothing.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const environment = @import("environment.zig");
const render = @import("renderer.zig");
const shadow = @import("shadow.zig");
const gi = @import("gi.zig");
const clouds = @import("clouds.zig");
const planets = @import("planet.zig");

/// The seam's bindings, which come last in every pipeline that imports shaders/sky.slang: the `shared.Sky`
/// uniform, the sky texture and its sampler, then the sun's shadows, then the indirect light. A pipeline that does
/// not shade, so reads neither, binds only `own_bindings`. A game with `bagel.planet` has that package's after them.
pub const own_bindings = [_]gpu.Binding{ .uniform, .texture, .sampler };
pub const bindings = own_bindings ++ shadow.bindings ++ gi.Light.bindings ++ (if (round) planets.bindings else [0]gpu.Binding{});
const round = @import("build_options").planet;

/// As in shaders/air.slang.
const transmittance_size = .{ 256, 64 };
const multiscattering_size = 32;
const sky_view_size = .{ 192, 108 };
const irradiance_size = 32;
const dome_size = 32;
/// The haze's layers side by side, not a texture array: one pass draws them all, where a pass per layer took
/// 1.2 ms on Metal in pass overheads alone and ran the layers one after another.
const haze_atlas = .{ 256, 128 };
/// air.slang's CLOUD_ROW: the cloud map below the tables. Twice their height, so that their coordinates halve exactly.
const cloud_row = sky_view_size[1] + irradiance_size + haze_atlas[1];
const tables_size = .{ haze_atlas[0], 2 * cloud_row };

/// Seconds the clouds' cover and depth, which the irradiance table depends on, are held between changes.
pub const cloud_step = 0.5;

/// The sky-view table is rebuilt when the camera's height moves further than this from the height it was built
/// for, in km, or than `height_share` of that height.
const height_step = 0.01;
const height_share = 0.1;

pub const Sky = struct {
    device: *gpu.Device,
    /// `shared.Sky`, rewritten each frame; `shared.Air`, rewritten for the passes that draw.
    uniform: gpu.Buffer,
    air: gpu.Buffer,
    transmittance: gpu.Texture,
    multiscattering: gpu.Texture,
    sky_view: gpu.Texture,
    /// The seam's: the sky view above the irradiance table, then the haze.
    tables: gpu.Texture,
    /// Linear, clamped to the edges.
    sampler: gpu.Sampler,
    /// Drawn by the renderer's `shadow.Cascades`.
    shadows: shadow.Maps,
    /// Drawn by the renderer's `gi.Clipmap`.
    gi: gi.Light,
    /// With `bagel.planet`, and the table of the whole sky's light on level ground, which only it reads.
    planet: ?planets.Planet = null,
    dome: ?struct { texture: gpu.Texture, pipeline: gpu.RenderPipeline, group: gpu.BindGroup } = null,
    /// The sky view's pass over a planet.
    planet_view: ?struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup } = null,
    pipelines: [4]gpu.RenderPipeline,
    /// The sky pass's variant under cloud (shaders/skylight.slang built with WEATHER).
    skylight_weather: gpu.RenderPipeline,
    haze_pipeline: gpu.RenderPipeline,
    /// The clouds' cover and depth everything is drawn for: the weather's, once `cloud_step` seconds have passed since
    /// they last changed. And when they did, null before.
    clouds: [2]f32 = .{ 0, 0 },
    clouds_at: ?f64 = null,
    /// Whether the last `update` had weather, so the shaders' weather variants are to be drawn.
    weather: bool = false,
    /// The transmittance, multiple-scattering, sky-view, sky and haze passes'.
    groups: [5]gpu.BindGroup,
    /// What the tables were last built for; null before the first frame.
    built: ?struct {
        atmosphere: environment.Atmosphere,
        albedo: math.Vec3,
        sun: math.Vec3,
        /// km, of the sky view.
        camera_radius: f32,
        view_proj: math.Mat4,
        clouds: [2]f32,
    } = null,

    pub fn init(d: *gpu.Device) !Sky {
        const module = try d.createShaderModule(@embedFile("shaders/atmosphere"));
        const target: gpu.TextureUsage = .{ .render_target = true, .sampled = true };
        var self: Sky = .{
            .device = d,
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Sky), .usage = .{ .uniform = true, .copy_dst = true } }),
            .air = try d.createBuffer(.{ .size = @sizeOf(shared.Air), .usage = .{ .uniform = true, .copy_dst = true } }),
            .transmittance = try d.createTexture(.{ .width = transmittance_size[0], .height = transmittance_size[1], .format = .rgba16_float, .usage = target }),
            .multiscattering = try d.createTexture(.{ .width = multiscattering_size, .height = multiscattering_size, .format = .rgba16_float, .usage = target }),
            .sky_view = try d.createTexture(.{ .width = sky_view_size[0], .height = sky_view_size[1], .format = .rgba16_float, .usage = target }),
            .tables = try d.createTexture(.{ .width = tables_size[0], .height = tables_size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_dst = true } }),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
            .shadows = try .init(d),
            .gi = try .init(d),
            .pipelines = undefined,
            .skylight_weather = undefined,
            .haze_pipeline = undefined,
            .groups = undefined,
        };
        // Each pass's bindings are a prefix of shaders/atmosphere.slang's; the sky pass is shaders/skylight.slang.
        const all = [_]gpu.Binding{ .uniform, .texture, .sampler, .texture };
        for (&self.pipelines, [_][:0]const u8{ "fs_transmittance", "fs_multiscattering", "fs_sky_view", "fs_main" }, [_]usize{ 1, 3, 4, 3 }, 0..) |*p, entry, count, i| {
            p.* = try d.createRenderPipeline(.{
                .module = if (i == 3) try d.createShaderModule(@embedFile("shaders/skylight")) else module,
                .vertex_entry = "vs_main",
                .fragment_entry = entry,
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .bindings = if (i == 3) &.{ .uniform, .texture, .sampler } else all[0..count],
            });
        }
        self.skylight_weather = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/skylight_weather")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &.{ .uniform, .texture, .sampler } });
        self.haze_pipeline = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_main", .fragment_entry = "fs_haze", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all });
        const tables = [_]gpu.Resource{ .{ .buffer = self.air }, .{ .texture = self.transmittance }, .{ .sampler = self.sampler }, .{ .texture = self.multiscattering } };
        for (self.groups[0..4], self.pipelines, [_]usize{ 1, 3, 4, 3 }, 0..) |*g, p, count, i| {
            g.* = try d.createBindGroup(p, if (i == 3) &.{ .{ .buffer = self.air }, .{ .texture = self.sky_view }, .{ .sampler = self.sampler } } else tables[0..count]);
        }
        self.groups[4] = try d.createBindGroup(self.haze_pipeline, &tables);
        if (round) {
            const pipeline = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_main", .fragment_entry = "fs_dome", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all });
            self.dome = .{ .texture = try d.createTexture(.{ .width = dome_size, .height = dome_size, .format = .rgba16_float, .usage = target }), .pipeline = pipeline, .group = try d.createBindGroup(pipeline, &tables) };
            self.planet = try .init(d, .{ self.transmittance, self.multiscattering, self.dome.?.texture });
            const view = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/planetview")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &bindings });
            self.planet_view = .{ .pipeline = view, .group = try d.createBindGroup(view, &self.resources()) };
        }
        // The cloud map below the tables, which the passes then draw over, each keeping what it does not draw.
        // shortcut: the page allocator, since a renderer is made without one; pass the engine's when it is.
        const allocator = std.heap.page_allocator;
        const map = try clouds.map(allocator);
        defer allocator.free(map);
        const texels = try allocator.alloc(f16, tables_size[0] * tables_size[1] * 4);
        defer allocator.free(texels);
        @memset(texels, 0);
        for (0..clouds.side) |j| @memcpy(texels[((cloud_row + j) * tables_size[0]) * 4 ..][0 .. clouds.side * 4], map[j * clouds.side * 4 ..][0 .. clouds.side * 4]);
        d.writeTexture(self.tables, 0, 0, std.mem.sliceAsBytes(texels));
        return self;
    }

    /// The seam's resources, in `bindings` order.
    pub fn resources(self: *const Sky) [bindings.len]gpu.Resource {
        return [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = self.tables }, .{ .sampler = self.sampler } } ++ self.shadows.resources() ++ self.gi.resources() ++ (if (round) self.planet.?.resources() else [0]gpu.Resource{});
    }

    /// Writes the seam's uniform for `e` and `view`, and draws into `frame`, before anything that shades, the
    /// tables they have made stale.
    pub fn update(self: *Sky, frame: *gpu.Frame, e: environment.Environment, view: render.View, salt: u32) void {
        const a = e.atmosphere;
        const sun = e.sunDirection();
        // Over flat land it stays inside the air.
        const height: f32 = if (e.planet) |p| @floatCast(@max(0, (p.altitude + view.lod.eye[1]) / 1000)) else std.math.clamp(view.lod.eye[1] / 1000, 0, (a.top_radius - a.ground_radius) / 1000 - 1);
        const radius = a.ground_radius / 1000 + height;
        const last = self.built;
        const air_changed = last == null or !std.meta.eql(last.?.atmosphere, a) or !std.meta.eql(last.?.albedo, e.ground_albedo);
        const sun_changed = air_changed or !std.meta.eql(last.?.sun, sun);
        const built_height = if (last) |l| l.camera_radius - a.ground_radius / 1000 else 0;
        const planet_changed = round and self.planet.?.changed(e, view.lod.eye);
        const sky_changed = sun_changed or planet_changed or @abs(height - built_height) > @max(height_step, height_share * built_height);
        const wanted: [2]f32 = .{ e.weather.cloud_cover, e.weather.cloud_depth };
        if (!std.meta.eql(wanted, self.clouds) and (self.clouds_at == null or @abs(e.seconds - self.clouds_at.?) >= cloud_step)) {
            self.clouds = wanted;
            self.clouds_at = e.seconds;
        }
        var w = e.weather;
        w.cloud_cover, w.cloud_depth = self.clouds;
        self.weather = w.on();
        // The irradiance table is drawn under the clouds.
        const clouds_changed = sky_changed or !std.meta.eql(last.?.clouds, self.clouds);
        const haze_changed = clouds_changed or !std.meta.eql(last.?.view_proj, view.view_proj);
        const sky_radius = if (sky_changed) radius else last.?.camera_radius;
        self.built = .{ .atmosphere = a, .albedo = e.ground_albedo, .sun = sun, .camera_radius = sky_radius, .view_proj = view.view_proj, .clouds = self.clouds };
        const mean = w.cloudMean(sun[1]);
        var held = e;
        held.weather = w;

        const unit = splat(1.0 / @as(f32, render.light_unit));
        var values: shared.Sky = .{
            .view_proj = @bitCast(view.view_proj),
            .eye = .{ view.lod.eye[0], view.lod.eye[1], view.lod.eye[2], @floatFromInt(salt & 15) },
            .sun_direction = .{ sun[0], sun[1], sun[2], @max(0, e.tree_height) },
            .sun_illuminance = vec4(e.sunLight(height * 1000) * unit)[0..3].* ++ .{@max(0, e.sky_light)},
            .ground_albedo = .{ e.ground_albedo[0], e.ground_albedo[1], e.ground_albedo[2], std.math.clamp(e.foliage_variation, 0, 1) },
            .top_illuminance = e.sun_illuminance / render.light_unit,
            .ground_radius = a.ground_radius / 1000,
            .camera_radius = sky_radius,
            .fog_shadow_range = @max(0, w.fog_shadow_range),
            .cloud = .{ w.cloud_cover, w.cloud_depth, w.cloud_height, mean.share },
            .cloud_drift = e.cloudDrift(clouds.tile) ++ [2]f32{ mean.cover, mean.depth },
            .fog = .{ w.fog_density, w.fog_base, @max(w.fog_falloff, 0.01), w.wetness },
            .mist = .{ w.mist_density, w.mist_base, @max(w.mist_falloff, 0.01), @max(0, w.cloud_thickness) },
            .even = vec4(held.evenField() * unit)[0..3].* ++ .{@max(0, e.far_ridges)},
            .cloud_frame = w.cloudFrame(),
            .cirrus = [2]f32{ std.math.clamp(w.cirrus, 0, 1), std.math.clamp(w.cirrus_cover, 0, 1) } ++ e.cirrusDrift(),
            .haze = .{ a.mie_scattering + a.mie_absorption, a.mie_scale_height, w.cloudScale()[1], w.skylit() * environment.skyIlluminance(sun[1]) },
            .seconds = @floatCast(@mod(e.seconds, 3600)),
            .fog_sun = @max(0, w.fog_sun),
        };
        var lamps: [shared.max_lamps]environment.Lamp = undefined;
        for (environment.nearest(environment.Lamp, e.lamps, view.lod.eye, &lamps)) |l| {
            const facing = if (l.facing) |f| vec4(math.normalize(f))[0..3].* ++ .{@cos(l.spread)} else [4]f32{ 0, 0, 0, -2 };
            values.lamps[values.lamp_count] = .{ .at = vec4(l.position)[0..3].* ++ .{@max(l.reach, 1e-4)}, .light = vec4(l.light * unit)[0..3].* ++ .{@max(l.radius, 1e-4)}, .facing = facing, .more = .{ 1 - l.highlight, 0, 0, 0 } };
            values.lamp_count += 1;
        }
        var dust: [shared.max_dust]environment.Dust = undefined;
        for (environment.nearest(environment.Dust, e.dust, view.lod.eye, &dust)) |x| {
            const side = if (x.motes > 0) std.math.pow(f32, x.motes, -1.0 / 3.0) else 0;
            values.dust[values.dust_count] = .{ .centre = vec4(x.centre)[0..3].* ++ .{x.density}, .half = vec4(x.half)[0..3].* ++ .{side}, .mote = .{ x.mote_radius, 0.5 * e.lens.aperture, 1 / e.lens.focus, 0 } };
            values.dust_count += 1;
        }
        self.device.writeBuffer(self.uniform, 0, std.mem.asBytes(&values));
        if (!haze_changed and !round) return;

        const km = splat(1000);
        const base = held.cloudBase();
        const air: shared.Air = .{
            .rayleigh_scattering = vec4(a.rayleigh_scattering * km)[0..3].* ++ .{a.rayleigh_falloff},
            .ozone_absorption = vec4(a.ozone_absorption * km),
            .ground_albedo = vec4(e.ground_albedo),
            .sun_direction = vec4(sun),
            .ray_x = vec4(view.ray[0]),
            .ray_y = vec4(view.ray[1]),
            .ray_z = vec4(view.ray[2])[0..3].* ++ .{view.wide()},
            .mie_scattering = a.mie_scattering * 1000,
            .mie_absorption = a.mie_absorption * 1000,
            .rayleigh_scale_height = a.rayleigh_scale_height / 1000,
            .mie_scale_height = a.mie_scale_height / 1000,
            .mie_anisotropy = a.mie_anisotropy,
            .ozone_center = a.ozone_center / 1000,
            .ozone_half_width = a.ozone_half_width / 1000,
            .ground_radius = a.ground_radius / 1000,
            .top_radius = a.top_radius / 1000,
            .camera_radius = radius,
            .high_haze = a.high_haze * 1000,
            .high_haze_height = a.high_haze_height / 1000,
            .cloud_base = .{ base[0], base[1], base[2], mean.cover },
            .cloud = .{ mean.depth, mean.share, 0, 0 },
        };
        if (round) self.planet.?.update(self.device, frame, e, air, view.lod.eye, 1 / view.lod.proj_px);
        if (!haze_changed) return;
        self.device.writeBuffer(self.air, 0, std.mem.asBytes(&air));
        if (air_changed) {
            draw(frame, self.transmittance, self.pipelines[0], self.groups[0]);
            draw(frame, self.multiscattering, self.pipelines[1], self.groups[1]);
            if (self.dome) |x| draw(frame, x.texture, x.pipeline, x.group);
        }
        if (sky_changed) {
            if (round and e.planet != null) draw(frame, self.sky_view, self.planet_view.?.pipeline, self.planet_view.?.group) else draw(frame, self.sky_view, self.pipelines[2], self.groups[2]);
        }
        if (clouds_changed) draw(frame, self.tables, if (self.weather) self.skylight_weather else self.pipelines[3], self.groups[3]);
        draw(frame, self.tables, self.haze_pipeline, self.groups[4]);
    }

    /// Into `tables`, each pass keeps what it does not draw.
    fn draw(frame: *gpu.Frame, texture: gpu.Texture, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = texture, .load = .load } });
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.draw(3, 1);
        pass.end();
    }
};

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}

test "shaders repeat these constants" {
    try shared.expectMirrored("air.slang", .{ .{ "TRANSMITTANCE_SIZE", @as([2]u32, transmittance_size) }, .{ "MULTISCATTERING_SIZE", multiscattering_size }, .{ "SKY_VIEW_SIZE", @as([2]u32, sky_view_size) }, .{ "IRRADIANCE_SIZE", irradiance_size }, .{ "DOME_SIZE", dome_size }, .{ "CLOUD_TEXELS", clouds.texels } });
    try shared.expectMirrored("sky.slang", .{ .{ "CLOUD_TILE", clouds.tile }, .{ "CLOUD_EDGE", environment.Weather.cloud_edge }, .{ "BILLOWS", clouds.billow_side }, .{ "BILLOW_SLICES", clouds.billow_slices } });
}
