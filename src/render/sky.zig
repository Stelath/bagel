//! The sky and the haze, for the seam in shaders/sky.slang: the tables of Hillaire 2020 (shaders/air.slang), each
//! drawn by a full-screen fragment pass into an `rgba16_float` texture and rebuilt only when what it depends on
//! changes. Sizes and parameterisations are the paper's reference implementation's.
//!
//! | Table | Texels | Across, down | Rebuilt when |
//! |---|---|---|---|
//! | Transmittance | 256 x 64 | Bruneton's distance to the top, height | the air or the ground's albedo changes |
//! | Multiple scattering | 32 x 32 | sun's cosine, height | as transmittance |
//! | Sky view | 192 x 108 | azimuth from the sun (square root), angle from the horizon (squared, sky above, ground below) | also the sun moves, or the camera's height by more than 10 m or a tenth |
//! | Irradiance | 32 x 32, below the sky view in one 192 x 140 texture | normal's azimuth from the sun 0 to pi, angle from straight up | with the sky view |
//! | Haze | 32 layers of 32 x 32, 8 across in one 256 x 128 texture | the view's pixels, distance 32 km ((k + 1) / 32)^2 | also the camera moves |
//!
//! Values are per unit of the sun's illuminance outside the atmosphere, so the sun's strength alone changes nothing.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const environment = @import("environment.zig");
const render = @import("renderer.zig");
const shadow = @import("shadow.zig");

/// The seam's bindings, which come last in every pipeline that imports shaders/sky.slang: the `shared.Sky`
/// uniform, the sky texture, the haze volume and their sampler, then the sun's shadows. A pipeline that does not
/// shade, so reads no shadow, binds only `own_bindings`.
pub const own_bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .sampler };
pub const bindings = own_bindings ++ shadow.bindings;

/// As in shaders/air.slang.
const transmittance_size = .{ 256, 64 };
const multiscattering_size = 32;
const sky_view_size = .{ 192, 108 };
const irradiance_size = 32;
/// Trial: the cloud map's tile, below the irradiance table, as air.slang's CLOUD_TEXELS; and its size in metres.
const cloud_texels = 138;
const cloud_tile = 6000.0;
/// The haze's layers side by side, not a texture array: one pass draws them all, where a pass per layer took
/// 1.2 ms on Metal in pass overheads alone and ran the layers one after another.
const haze_atlas = .{ 256, 128 };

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
    /// The seam's: the sky view above the irradiance table.
    tables: gpu.Texture,
    haze: gpu.Texture,
    /// Linear, clamped to the edges.
    sampler: gpu.Sampler,
    /// Drawn by the renderer's `shadow.Cascades`.
    shadows: shadow.Maps,
    pipelines: [4]gpu.RenderPipeline,
    haze_pipeline: gpu.RenderPipeline,
    /// The transmittance, multiple-scattering, sky-view, sky and haze passes'.
    groups: [5]gpu.BindGroup,
    /// What the tables were last built for; null before the first frame.
    built: ?struct {
        atmosphere: environment.Atmosphere,
        albedo: math.Vec3,
        sun: math.Vec3,
        /// Trial: what the clouds' light in the tables was built for.
        clouds: [3]f32,
        /// km, of the sky view.
        camera_radius: f32,
        view_proj: math.Mat4,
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
            .tables = try d.createTexture(.{ .width = sky_view_size[0], .height = sky_view_size[1] + irradiance_size + cloud_texels + 2, .format = .rgba16_float, .usage = target }),
            .haze = try d.createTexture(.{ .width = haze_atlas[0], .height = haze_atlas[1], .format = .rgba16_float, .usage = target }),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
            .shadows = try .init(d),
            .pipelines = undefined,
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
        self.haze_pipeline = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_main", .fragment_entry = "fs_haze", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all });
        const tables = [_]gpu.Resource{ .{ .buffer = self.air }, .{ .texture = self.transmittance }, .{ .sampler = self.sampler }, .{ .texture = self.multiscattering } };
        for (self.groups[0..4], self.pipelines, [_]usize{ 1, 3, 4, 3 }, 0..) |*g, p, count, i| {
            g.* = try d.createBindGroup(p, if (i == 3) &.{ .{ .buffer = self.air }, .{ .texture = self.sky_view }, .{ .sampler = self.sampler } } else tables[0..count]);
        }
        self.groups[4] = try d.createBindGroup(self.haze_pipeline, &tables);
        return self;
    }

    /// The seam's resources, in `bindings` order.
    pub fn resources(self: *const Sky) [bindings.len]gpu.Resource {
        return [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = self.tables }, .{ .texture = self.haze }, .{ .sampler = self.sampler } } ++ self.shadows.resources();
    }

    /// Writes the seam's uniform for `e` and `view`, and draws into `frame`, before anything that shades, the
    /// tables they have made stale.
    pub fn update(self: *Sky, frame: *gpu.Frame, e: environment.Environment, view: render.View) void {
        const a = e.atmosphere;
        const sun = e.sunDirection();
        const height = std.math.clamp(view.lod.eye[1] / 1000, 0, (a.top_radius - a.ground_radius) / 1000 - 1);
        const radius = a.ground_radius / 1000 + height;
        const last = self.built;
        const air_changed = last == null or !std.meta.eql(last.?.atmosphere, a) or !std.meta.eql(last.?.albedo, e.ground_albedo);
        const w = e.weather;
        const clouds: [3]f32 = .{ w.cloud_cover, w.cloud_depth, w.cloud_height };
        const sun_changed = air_changed or !std.meta.eql(last.?.sun, sun) or !std.meta.eql(last.?.clouds, clouds);
        const built_height = if (last) |l| l.camera_radius - a.ground_radius / 1000 else 0;
        const sky_changed = sun_changed or @abs(height - built_height) > @max(height_step, height_share * built_height);
        const haze_changed = sun_changed or !std.meta.eql(last.?.view_proj, view.view_proj);
        const sky_radius = if (sky_changed) radius else last.?.camera_radius;
        self.built = .{ .atmosphere = a, .albedo = e.ground_albedo, .sun = sun, .clouds = clouds, .camera_radius = sky_radius, .view_proj = view.view_proj };

        const unit = splat(1.0 / @as(f32, render.light_unit));
        const mean = w.clouds(@max(sun[1], 0));
        // Trial: the clouds drift with the wind.
        const drift: [2]f64 = .{ @as(f64, @cos(w.wind_direction) * w.wind_speed) * e.seconds, @as(f64, @sin(w.wind_direction) * w.wind_speed) * e.seconds };
        self.device.writeBuffer(self.uniform, 0, std.mem.asBytes(&shared.Sky{
            .view_proj = @bitCast(view.view_proj),
            .eye = vec4(view.lod.eye),
            .sun_direction = vec4(sun),
            .sun_illuminance = vec4(e.sunLight(height * 1000) * unit),
            .ground_albedo = vec4(e.ground_albedo),
            .top_illuminance = e.sun_illuminance / render.light_unit,
            .ground_radius = a.ground_radius / 1000,
            .camera_radius = sky_radius,
            .weather = @intFromBool(w.on()),
            .fog = .{ w.fog_density, w.fog_base, w.fog_falloff, mean.sun },
            .mist = .{ w.mist_density, w.mist_base, w.mist_falloff, 0 },
            .cloud = .{ w.cloud_cover, w.cloud_depth, w.cloud_height, w.wetness },
            .cloud_offset = .{ @floatCast(@mod(drift[0], cloud_tile)), @floatCast(@mod(drift[1], cloud_tile)), cloud_tile, 0 },
        }));
        if (!haze_changed) return;

        const km = splat(1000);
        const base = e.cloudBase();
        self.device.writeBuffer(self.air, 0, std.mem.asBytes(&shared.Air{
            .rayleigh_scattering = vec4(a.rayleigh_scattering * km),
            .ozone_absorption = vec4(a.ozone_absorption * km),
            .ground_albedo = vec4(e.ground_albedo),
            .sun_direction = vec4(sun),
            .ray_x = vec4(view.ray[0]),
            .ray_y = vec4(view.ray[1]),
            .ray_z = vec4(view.ray[2]),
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
            .cloud_cover = mean.cover,
            .cloud = .{ base[0], base[1], base[2], mean.depth },
        }));
        if (air_changed) {
            draw(frame, self.transmittance, self.pipelines[0], self.groups[0]);
            draw(frame, self.multiscattering, self.pipelines[1], self.groups[1]);
        }
        if (sky_changed) {
            draw(frame, self.sky_view, self.pipelines[2], self.groups[2]);
            draw(frame, self.tables, self.pipelines[3], self.groups[3]);
        }
        draw(frame, self.haze, self.haze_pipeline, self.groups[4]);
    }

    fn draw(frame: *gpu.Frame, texture: gpu.Texture, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = texture } });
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
