//! Hillaire 2020, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique".

const std = @import("std");
const math = @import("math");
const Vec3 = math.Vec3;

pub const Atmosphere = struct {
    ground_radius: f32 = 6_360_000,
    top_radius: f32 = 6_460_000,
    rayleigh_scattering: Vec3 = .{ 5.802e-6, 13.558e-6, 33.1e-6 },
    rayleigh_scale_height: f32 = 8_000,
    rayleigh_falloff: f32 = 1,
    mie_scattering: f32 = 3.996e-6,
    mie_absorption: f32 = 4.4e-6,
    mie_scale_height: f32 = 1_200,
    /// Cornette-Shanks g of the haze particles, as in Hillaire 2020.
    mie_anisotropy: f32 = 0.8,
    ozone_absorption: Vec3 = .{ 0.650e-6, 1.881e-6, 0.085e-6 },
    ozone_center: f32 = 25_000,
    ozone_half_width: f32 = 15_000,
    high_haze: f32 = 0,
    high_haze_height: f32 = 20_000,
    eclipse: Vec3 = .{ 0, 0, 0 },

    const high_haze_depth = 4_000;

    pub const measured: Atmosphere = .{
        .rayleigh_scattering = .{ 5.83e-6, 12.08e-6, 27.82e-6 },
        .rayleigh_scale_height = 8_983,
        .rayleigh_falloff = 1.1636,
        .ozone_absorption = .{ 2.62e-6, 1.63e-6, 0 },
    };

    pub fn extinction(a: Atmosphere, height: f32) Vec3 {
        const rayleigh = @exp(-std.math.pow(f32, @max(height, 0) / a.rayleigh_scale_height, a.rayleigh_falloff));
        const mie = @exp(-height / a.mie_scale_height);
        const ozone = @max(0, 1 - @abs(height - a.ozone_center) / a.ozone_half_width);
        const high = (height - a.high_haze_height) / high_haze_depth;
        return a.rayleigh_scattering * splat(rayleigh) +
            splat((a.mie_scattering + a.mie_absorption) * mie + a.high_haze * @exp(-0.5 * high * high)) +
            a.ozone_absorption * splat(ozone);
    }

    pub fn transmittance(a: Atmosphere, height: f32, cos_zenith: f32) Vec3 {
        const r = a.ground_radius + height;
        const side = r * r * (cos_zenith * cos_zenith - 1);
        if (cos_zenith < 0 and side + a.ground_radius * a.ground_radius >= 0) return splat(0);
        if (r > a.top_radius) {
            if (cos_zenith >= 0) return splat(1);
            const half = a.transmittance(r * @sqrt(1 - cos_zenith * cos_zenith) - a.ground_radius, 0);
            return half * half;
        }
        const distance = -r * cos_zenith + @sqrt(@max(0, side + a.top_radius * a.top_radius));

        const steps = 64;
        var depth = splat(0);
        for (0..steps) |i| {
            const x = @as(f32, @floatFromInt(i)) / steps;
            const dt = distance / steps * (2 * x + 1.0 / @as(f32, steps));
            const t = distance * x * x + 0.5 * dt;
            const at = @sqrt(r * r + t * t + 2 * r * t * cos_zenith) - a.ground_radius;
            depth += a.extinction(at) * splat(dt);
        }
        return @exp(-depth);
    }
};

test "the air takes as much light from any height up to 400 km as a fine sum of it says" {
    const a: Atmosphere = .{};
    for ([_][2]f64{ .{ 0, 0 }, .{ 12_000, 12_000 }, .{ 99_000, 20_000 }, .{ 165_000, 20_000 }, .{ 400_000, 8_000 }, .{ 400_000, 60_000 } }) |h| {
        const ground: f64 = a.ground_radius;
        const top: f64 = a.top_radius;
        const low = ground + h[1];
        const from = -@sqrt(@max(0, @min(ground + h[0], top) * @min(ground + h[0], top) - low * low));
        const to = @sqrt(top * top - low * low);
        const steps = 20_000;
        var depth = splat(0);
        for (0..steps) |i| {
            const t = from + (to - from) * (@as(f64, @floatFromInt(i)) + 0.5) / steps;
            depth += a.extinction(@floatCast(@sqrt(low * low + t * t) - ground)) * splat(@floatCast((to - from) / steps));
        }
        const cos = -@sqrt(@max(0, 1 - low * low / ((ground + h[0]) * (ground + h[0]))));
        const got = a.transmittance(@floatCast(h[0]), @floatCast(cos));
        inline for (0..3) |i| try std.testing.expectApproxEqAbs(@exp(-depth[i]), got[i], 0.01);
    }
    try std.testing.expectEqual(splat(1), a.transmittance(2_700_000, 0.7));
}

pub fn meterRate(dt: f32) f32 {
    return 1 - @exp(-@max(0, dt));
}

test "exposure after one second is independent of refresh rate" {
    for ([_]f32{ 15, 60, 120 }) |hz| {
        const residual = std.math.pow(f32, 1 - meterRate(1 / hz), hz);
        try std.testing.expectApproxEqAbs(@as(f32, @exp(-1.0)), residual, 0.00001);
    }
}

pub const ToneCurve = enum(u32) {
    agx,
    /// The ACES reference and output transforms for sRGB, as fitted by Hill.
    aces,
    agx_contrast,
    agx_detail,
    cones,
    plain,
};

pub const Aim = struct {
    middle: f32,
    darker: f32 = 0,

    pub fn of(curve: ToneCurve) Aim {
        return if (curve == .agx_detail) .{ .middle = -3.35, .darker = 0.8 } else .{ .middle = -4.5 };
    }
};

pub const Lens = struct {
    glare: f32 = 0,
    aperture: f32 = 0,
    focus: f32 = 10,
    softness: f32 = 0,
    corner_softness: f32 = 0,
    distortion: f32 = 0,
    wide: f32 = 0,
    droplets: f32 = 0,
    droplet_blur: f32 = 0,
    droplet_odd: f32 = 0,
    vignette: f32 = 0,
    shutter: f32 = 0,
    sharpen: f32 = 0,
    grain: f32 = 0,

    pub fn on(l: Lens) bool {
        return l.glare > 0 or l.aperture > 0 or l.softness > 0 or l.corner_softness > 0 or l.distortion != 0 or l.droplets > 0 or l.vignette > 0 or l.shutter > 0 or l.sharpen > 0 or l.grain > 0;
    }

    pub fn open(l: Lens, seconds: f32) f32 {
        return if (seconds > 0) @min(l.shutter / seconds, 1) else 0;
    }
};

test "the shutter is open for a share of the frame, at most all of it" {
    const film: Lens = .{ .shutter = 1.0 / 48.0 };
    try std.testing.expectApproxEqAbs(@as(f32, 0.625), film.open(1.0 / 30.0), 1e-6);
    try std.testing.expectEqual(@as(f32, 1), film.open(1.0 / 60.0));
    try std.testing.expectEqual(@as(f32, 0), film.open(0));
}

pub const Eyes = struct {
    bright: f32 = 0.6,
    dark: f32 = 0.6,
    white: f32 = 0.6,
};

pub const Grade = struct {
    white: [3]f32 = @splat(1),
    mix: [3][3]f32 = .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } },
    slope: [3]f32 = @splat(1),
    offset: [3]f32 = @splat(0),
    power: [3]f32 = @splat(1),
    saturation: f32 = 1,
};

pub const Weather = struct {
    cloud_cover: f32 = 0,
    cloud_depth: f32 = 0,
    cloud_height: f32 = 1500,
    cloud_thickness: f32 = 0,
    cloud_size: f32 = 1,
    cloud_stretch: f32 = 1,
    cirrus: f32 = 0,
    cirrus_cover: f32 = 1,
    cirrus_speed: f32 = 0,
    fog_density: f32 = 0,
    fog_shadow_range: f32 = 0,
    fog_base: f32 = 0,
    fog_falloff: f32 = 60,
    fog_tint: Vec3 = @splat(1),
    fog_sun: f32 = 1,
    mist_density: f32 = 0,
    mist_base: f32 = 0,
    mist_falloff: f32 = 8,
    wetness: f32 = 0,
    snow: f32 = 0,
    wind_speed: f32 = 0,
    wind_direction: f32 = 0,

    pub const clear: Weather = .{};
    pub const partly: Weather = .{ .cloud_cover = 0.45, .cloud_depth = 40, .wind_speed = 8, .wind_direction = 0.6 };
    pub const overcast: Weather = .{ .cloud_cover = 1, .cloud_depth = 60, .cloud_height = 1200, .fog_density = 0.00008, .fog_falloff = 400, .wind_speed = 5, .wind_direction = 0.6 };
    pub const foggy_morning: Weather = .{ .cloud_cover = 0.2, .cloud_depth = 6, .fog_density = 0.004, .fog_base = 10, .fog_falloff = 60, .mist_density = 0.05, .mist_base = 0, .mist_falloff = 8, .wetness = 0.3, .wind_speed = 1 };
    pub const after_rain: Weather = .{ .cloud_cover = 0.7, .cloud_depth = 18, .cloud_height = 1300, .fog_density = 0.0003, .fog_falloff = 150, .wetness = 1, .wind_speed = 6, .wind_direction = 2.2 };

    pub fn blend(a: Weather, b: Weather, t: f32) Weather {
        var w: Weather = undefined;
        inline for (@typeInfo(Weather).@"struct".field_names) |name| {
            const x = @field(a, name);
            @field(w, name) = std.math.lerp(x, @field(b, name), if (@TypeOf(x) == Vec3) @as(Vec3, @splat(t)) else t);
        }
        const turn = std.math.atan2(@sin(b.wind_direction - a.wind_direction), @cos(b.wind_direction - a.wind_direction));
        w.wind_direction = a.wind_direction + turn * t;
        return w;
    }

    pub fn on(w: Weather) bool {
        return w.cirrus > 0 or w.cloud_cover > 0 and w.cloud_depth > 0 or w.fog_density > 0 or w.mist_density > 0 or w.wetness > 0 or w.snow > 0;
    }

    pub const cloud_edge = 0.3;

    pub const sky_hue: Vec3 = .{ 0.62, 1, 1.95 };

    pub fn skylit(w: Weather) f32 {
        const x = std.math.clamp(2 * w.cloud_cover - 1, 0, 1);
        return x * x * (3 - 2 * x);
    }

    pub fn cloudScale(w: Weather) [2]f32 {
        const across = 1 / @max(w.cloud_size, 0.01);
        return .{ across / @max(w.cloud_stretch, 0.01), across };
    }

    pub fn cloudFrame(w: Weather) [4]f32 {
        const along, const across = w.cloudScale();
        const c = @cos(w.wind_direction);
        const s = @sin(w.wind_direction);
        const turn = (along - across) * c * s;
        return .{ across + (along - across) * c * c, turn, turn, across + (along - across) * s * s };
    }

    pub fn cloudAt(w: Weather, v: f32) struct { cover: f32, depth: f32 } {
        const th = (1 - w.cloud_cover) * (1 + cloud_edge) - cloud_edge;
        const x = std.math.clamp((v - th) / cloud_edge, 0, 1);
        const body = std.math.clamp((v - th) / @max(1 - th, 1e-3), 0, 1);
        return .{ .cover = x * x * (3 - 2 * x), .depth = w.cloud_depth * (0.05 + 0.95 * body) };
    }

    pub fn diffuseThrough(tau: f32) f32 {
        return 1 / (1 + 0.75 * 0.15 * tau);
    }

    pub fn cloudMean(w: Weather, sun_y: f32) struct { cover: f32, depth: f32, share: f32, diffuse: f32 } {
        if (!(w.cloud_cover > 0 and w.cloud_depth > 0)) return .{ .cover = 0, .depth = 0, .share = 1, .diffuse = 0 };
        const mu = @max(sun_y, 0.05);
        const steps = 256;
        var cover: f32 = 0;
        var depth: f32 = 0;
        var share: f32 = 0;
        var diffuse: f32 = 0;
        for (0..steps) |i| {
            const c = w.cloudAt((@as(f32, @floatFromInt(i)) + 0.5) / steps);
            const direct = @exp(-c.depth / mu);
            cover += c.cover;
            depth += c.cover * c.depth;
            share += 1 - c.cover + c.cover * direct;
            diffuse += c.cover * @max(diffuseThrough(c.depth) - direct, 0);
        }
        return .{ .cover = cover / steps, .depth = depth / @max(cover, 1e-6), .share = share / steps, .diffuse = diffuse / steps };
    }
};

pub const Lamp = struct {
    position: Vec3,
    light: Vec3 = .{ 80, 63, 44 },
    radius: f32 = 0.03,
    reach: f32 = 10,
    facing: ?Vec3 = null,
    spread: f32 = std.math.pi / 2.0,
    highlight: f32 = 1,

    fn away(l: Lamp, eye: Vec3) f32 {
        return @max(0, math.length(l.position - eye) - l.reach);
    }
};

pub const Dust = struct {
    centre: Vec3,
    half: Vec3,
    density: f32 = 0.05,
    puff: bool = false,
    motes: f32 = 0,
    mote_radius: f32 = 0.002,

    fn away(d: Dust, eye: Vec3) f32 {
        return math.length(@max(@abs(eye - d.centre) - d.half, splat(0)));
    }
};

pub const Planet = struct {
    altitude: f64 = 0,
    turn: math.Quat = .{ 0, 0, 0, 1 },
    weather: Weather = .{ .cloud_cover = 0.5, .cloud_height = 700, .cloud_thickness = 2600, .cloud_depth = 60, .cirrus = 0.5, .cirrus_cover = 0.4, .wind_speed = 7 },
    cirrus_height: f32 = 10_000,
    stillness: f32 = 0.5,
    sea: Vec3 = .{ 0.003, 0.018, 0.05 },
    fronts: []const Front = &.{},
    pane: struct { towards: Vec3 = .{ 0, 0, -1 }, wide: f32 = 0.06, light: Vec3 = @splat(0) } = .{},

    pub const Front = struct { over: Vec3, reach: f32, cover: f32 = 0, stillness: f32 = 0, ice: f32 = 0 };

    pub fn under(p: Planet, eye: Vec3, radius: f32) math.Quat {
        const turn = p.turn / @as(math.Quat, @splat(@sqrt(@reduce(.Add, p.turn * p.turn))));
        const away = @sqrt(eye[0] * eye[0] + eye[2] * eye[2]);
        if (away == 0) return turn;
        return math.product(turn, math.axisAngle(.{ eye[2] / away, 0, -eye[0] / away }, away / radius));
    }
};

test "what lies under the camera follows it across the planet" {
    const p: Planet = .{ .turn = math.axisAngle(math.normalize(.{ 1, 2, 3 }), 0.7) * @as(math.Quat, @splat(1.001)) };
    const at = math.rotate(p.under(.{ 3000, 0, -4000 }, 1_000_000), .{ 0, 1, 0 });
    const want = math.rotate(math.axisAngle(math.normalize(.{ 1, 2, 3 }), 0.7), math.normalize(.{ 0.003, 1, -0.004 }));
    inline for (0..3) |i| try std.testing.expectApproxEqAbs(want[i], at[i], 1e-6);
}

pub fn nearest(comptime T: type, all: []const T, eye: Vec3, out: []T) []T {
    var count: usize = 0;
    for (all) |x| {
        var i = count;
        while (i > 0 and out[i - 1].away(eye) > x.away(eye)) i -= 1;
        if (i == out.len) continue;
        count = @min(count + 1, out.len);
        std.mem.copyBackwards(T, out[i + 1 .. count], out[i .. count - 1]);
        out[i] = x;
    }
    return out[0..count];
}

test "the lamps kept are those whose light is nearest, however far they stand" {
    const lamps = [_]Lamp{ .{ .position = .{ 9, 0, 0 }, .reach = 1 }, .{ .position = .{ 3, 0, 0 }, .reach = 1 }, .{ .position = .{ 30, 0, 0 }, .reach = 29 }, .{ .position = .{ 5, 0, 0 }, .reach = 1 } };
    var room: [2]Lamp = undefined;
    const kept = nearest(Lamp, &lamps, splat(0), &room);
    try std.testing.expectEqual(@as(usize, 2), kept.len);
    try std.testing.expectEqual(@as(f32, 30), kept[0].position[0]);
    try std.testing.expectEqual(@as(f32, 3), kept[1].position[0]);
    var all: [8]Lamp = undefined;
    try std.testing.expectEqual(@as(f32, 9), nearest(Lamp, &lamps, splat(0), &all)[3].position[0]);
    try std.testing.expectEqual(@as(usize, 0), nearest(Lamp, &.{}, splat(0), &all).len);
    try std.testing.expectApproxEqAbs(@as(f32, 2), (Dust{ .centre = splat(0), .half = splat(1) }).away(.{ 0.5, 3, 0 }), 1e-6);
}

pub const Environment = struct {
    time_of_day: f32 = 12,
    weather: Weather = .clear,
    seconds: f64 = 0,
    day_of_year: f32 = 172,
    latitude: f32 = 45,
    atmosphere: Atmosphere = .{},
    ground_albedo: Vec3 = .{ 0.3, 0.3, 0.3 },
    foliage_variation: f32 = 0,
    tree_height: f32 = 0,
    far_ridges: f32 = 0,
    sun_illuminance: f32 = 128_000,
    sky_light: f32 = 1,
    sky_tint: Vec3 = .{ 1, 1, 1 },
    exposure: f32 = 15,
    exposure_compensation: f32 = 0,
    follow_scene: f32 = 0,
    follow_most: f32 = 3,
    follow_aim: ?Aim = null,
    tone_curve: ToneCurve = .agx,
    lens: Lens = .{},
    grade: Grade = .{},
    eyes: ?Eyes = null,
    lamps: []const Lamp = &.{},
    dust: []const Dust = &.{},
    planet: ?Planet = null,

    pub fn sunDirection(e: Environment) Vec3 {
        const rad = std.math.rad_per_deg;
        const declination = -23.44 * rad * @cos(std.math.tau * (e.day_of_year + 10) / 365);
        const hour = (e.time_of_day - 12) * 15 * rad;
        const lat = e.latitude * rad;
        const east = -@cos(declination) * @sin(hour);
        const north = @cos(lat) * @sin(declination) - @sin(lat) * @cos(declination) * @cos(hour);
        const up = @sin(lat) * @sin(declination) + @cos(lat) * @cos(declination) * @cos(hour);
        return .{ east, up, -north };
    }

    pub fn sunLight(e: Environment, height: f32) Vec3 {
        if (e.atmosphere.eclipse[0] > 0) return splat(0);
        return splat(e.sun_illuminance) * e.atmosphere.transmittance(height, e.sunDirection()[1]);
    }

    pub fn exposureScale(e: Environment) f32 {
        return 1 / (1.2 * @exp2(e.exposure - e.exposure_compensation));
    }

    pub fn meteredExposure(e: Environment) f32 {
        const sun = e.sunDirection()[1];
        const m = e.weather.cloudMean(sun);
        const base = if (m.cover > 0) luminance(e.cloudBase()) * std.math.pi else 0;
        const lux = luminance(e.sunLight(0)) * @max(sun, 0) * m.share + e.sun_illuminance * (skyIlluminance(sun) * (1 - m.cover) + base * m.cover) * e.overhead();
        const metered = @log2(lux / 2.5);
        return std.math.clamp(15 + 0.75 * (metered - 15), 5, 16);
    }

    pub fn overhead(e: Environment) f32 {
        return 0.5 + 0.5 * e.sky_light * luminance(e.sky_tint);
    }

    pub fn evenField(e: Environment) Vec3 {
        const sun = e.sunDirection()[1];
        const m = e.weather.cloudMean(sun);
        const base = if (m.cover > 0) luminance(e.cloudBase()) * std.math.pi else 0;
        const sky = e.sun_illuminance * (skyIlluminance(sun) * (1 - m.cover) + base * m.cover);
        const ground = luminance(e.sunLight(0)) * @max(sun, 0) * m.share + sky;
        return e.weather.fog_tint * (splat(sky) + e.ground_albedo * splat(ground)) / splat(2 * std.math.pi);
    }

    pub fn cloudBase(e: Environment) Vec3 {
        const w = e.weather;
        const sun = e.sunDirection()[1];
        const m = w.cloudMean(sun);
        if (m.cover <= 0 or sun <= 0) return splat(0);
        const through = e.atmosphere.transmittance(w.cloud_height, sun) * splat(sun * m.diffuse / m.cover) +
            Weather.sky_hue * splat(w.skylit() * skyIlluminance(sun) * Weather.diffuseThrough(m.depth));
        const ground = e.atmosphere.transmittance(0, sun) * splat(sun * m.share) + through * splat(m.cover) + splat(skyIlluminance(sun) * (1 - m.cover));
        const back = 1 - Weather.diffuseThrough(m.depth);
        return (through + e.ground_albedo * ground * splat(back)) / splat(std.math.pi);
    }

    pub fn cloudOffset(e: Environment, tile: f64) [2]f32 {
        const w = e.weather;
        return wrapped(@as(f64, w.wind_speed) * e.seconds, w.wind_direction, tile);
    }

    pub fn cloudDrift(e: Environment, tile: f64) [2]f32 {
        return wrapped(@as(f64, e.weather.wind_speed) * e.weather.cloudScale()[0] * e.seconds, e.weather.wind_direction, tile);
    }

    pub fn cirrusDrift(e: Environment) [2]f32 {
        return wrapped(@as(f64, e.weather.cirrus_speed) * e.seconds, e.weather.wind_direction - 0.5351, 1_200_000);
    }

    fn wrapped(metres: f64, direction: f64, tile: f64) [2]f32 {
        return .{ @floatCast(@mod(metres * @cos(direction), tile)), @floatCast(@mod(metres * @sin(direction), tile)) };
    }
};

/// From a CPU port of Hillaire's reference model.
pub fn skyIlluminance(sun_y: f32) f32 {
    const table = [_][2]f32{
        .{ -10, 9.06e-7 }, .{ -8, 1.016e-5 }, .{ -6, 5.72e-5 },  .{ -4, 5.84e-4 },  .{ -3, 1.296e-3 }, .{ -2, 2.580e-3 }, .{ -1, 4.94e-3 },
        .{ 0, 8.06e-3 },   .{ 1, 1.151e-2 },  .{ 2, 1.498e-2 },  .{ 3, 1.841e-2 },  .{ 5, 2.451e-2 },  .{ 7, 2.950e-2 },  .{ 10, 3.543e-2 },
        .{ 15, 4.258e-2 }, .{ 20, 4.786e-2 }, .{ 30, 5.568e-2 }, .{ 45, 6.403e-2 }, .{ 60, 6.985e-2 }, .{ 75, 7.344e-2 }, .{ 90, 7.401e-2 },
    };
    const elevation = std.math.clamp(std.math.asin(std.math.clamp(sun_y, -1, 1)) * std.math.deg_per_rad, table[0][0], 90);
    var k: usize = 1;
    while (table[k][0] < elevation) k += 1;
    const a = table[k - 1];
    const b = table[k];
    const t = (elevation - a[0]) / (b[0] - a[0]);
    return a[1] * std.math.pow(f32, b[1] / a[1], t);
}

fn luminance(c: Vec3) f32 {
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

fn splat(x: f32) Vec3 {
    return @splat(x);
}

fn expectNear(expected: Vec3, actual: Vec3, tolerance: f32) !void {
    inline for (0..3) |i| try std.testing.expectApproxEqAbs(expected[i], actual[i], tolerance);
}

test "the sun at noon, sunrise and midnight" {
    const equinox: Environment = .{ .day_of_year = 81, .latitude = 45 };
    try expectNear(.{ 0, @sqrt(0.5), @sqrt(0.5) }, equinox.sunDirection(), 0.01);
    var e = equinox;
    e.time_of_day = 6;
    try expectNear(.{ 1, 0, 0 }, e.sunDirection(), 0.01);
    e.time_of_day = 18;
    try expectNear(.{ -1, 0, 0 }, e.sunDirection(), 0.01);
    e.time_of_day = 0;
    try std.testing.expect(e.sunDirection()[1] < -0.7);

    const solstice: Environment = .{ .day_of_year = 172, .latitude = 45 };
    const elevation = std.math.asin(solstice.sunDirection()[1]) * std.math.deg_per_rad;
    try std.testing.expectApproxEqAbs(@as(f32, 68.44), elevation, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 1), math.length(solstice.sunDirection()), 1e-5);
}

test "transmittance straight up matches the closed form" {
    for ([_]Atmosphere{ .{}, .measured }) |air| {
        var a = air;
        a.high_haze = 1e-6;
        const depth = a.rayleigh_scattering * splat(a.rayleigh_scale_height * std.math.gamma(f32, 1 + 1 / a.rayleigh_falloff)) +
            splat((a.mie_scattering + a.mie_absorption) * a.mie_scale_height + a.high_haze * Atmosphere.high_haze_depth * @sqrt(2 * std.math.pi)) +
            a.ozone_absorption * splat(a.ozone_half_width);
        try expectNear(@exp(-depth), a.transmittance(0, 1), 0.003);
    }
    try expectNear(.{ 0.936, 0.863, 0.759 }, (Atmosphere{}).transmittance(0, 1), 0.005);
}

test "the sun reddens and dims towards the horizon and is gone below it" {
    const a: Atmosphere = .{};
    var last = a.transmittance(0, 1);
    for ([_]f32{ 0.5, 0.2, 0.1, 0.05, 0.02, 0 }) |cos_zenith| {
        const t = a.transmittance(0, cos_zenith);
        inline for (0..3) |i| try std.testing.expect(t[i] < last[i]);
        try std.testing.expect(t[0] > t[1] and t[1] > t[2]);
        last = t;
    }
    try std.testing.expect(last[0] > 0.03 and last[0] < 0.15);
    try std.testing.expect(last[1] < 0.02);
    try std.testing.expect(last[2] < 0.001);
    try expectNear(.{ 0, 0, 0 }, a.transmittance(0, -0.01), 0);
    try std.testing.expect(a.transmittance(5_000, -0.01)[0] > 0.01);

    const noon: Environment = .{};
    var dusk = noon;
    dusk.time_of_day = 19.6;
    const high = noon.sunLight(0);
    const low = dusk.sunLight(0);
    try std.testing.expect(dusk.sunDirection()[1] > 0 and dusk.sunDirection()[1] < 0.05);
    try std.testing.expect(high[2] / high[0] > 0.75);
    try std.testing.expect(low[2] / low[0] < 0.05);
}

test "the meter follows the sun from night to noon" {
    var e: Environment = .{ .time_of_day = 0 };
    try std.testing.expectEqual(5, e.meteredExposure());
    var last: f32 = 5;
    while (e.time_of_day < 12) : (e.time_of_day += 0.01) {
        const ev = e.meteredExposure();
        try std.testing.expect(ev >= last and ev - last < 0.2);
        last = ev;
    }
    try std.testing.expectApproxEqAbs(15.3, last, 0.1);
}

test "weather blends field by field, and overcast hides the sun and lowers the meter" {
    const half = Weather.blend(.clear, .overcast, 0.5);
    try std.testing.expectEqual(0.5, half.cloud_cover);
    try std.testing.expectEqual(30, half.cloud_depth);
    try std.testing.expectApproxEqAbs(6.3416, Weather.blend(.{ .wind_direction = 6.2 }, .{ .wind_direction = 0.2 }, 0.5).wind_direction, 1e-3);
    try std.testing.expect(!Weather.clear.on() and Weather.partly.on());
    const clear: Environment = .{};
    const overcast: Environment = .{ .weather = .{ .cloud_cover = 1, .cloud_depth = 30 } };
    try std.testing.expect(overcast.weather.cloudMean(clear.sunDirection()[1]).share < 0.01);
    const drop = clear.meteredExposure() - overcast.meteredExposure();
    try std.testing.expect(drop >= 0.9 and drop <= 2.5);
    try std.testing.expectEqual(clear.meteredExposure(), (Environment{ .weather = .{ .cloud_cover = 0, .cloud_depth = 30 } }).meteredExposure());
}

test "the clouds ride the wind through their map, whatever their size and stretch" {
    var e: Environment = .{ .weather = .{ .wind_speed = 7, .wind_direction = 0.9, .cloud_size = 1.7, .cloud_stretch = 3 } };
    try std.testing.expectEqual([4]f32{ 1, 0, 0, 1 }, Weather.partly.cloudFrame());
    const tile = 12000;
    const f = e.weather.cloudFrame();
    for ([_]f32{ 0, 40, 9000 }) |t| {
        e.seconds = t;
        const p = [2]f32{ 300 + 7 * t * @cos(@as(f32, 0.9)), -200 + 7 * t * @sin(@as(f32, 0.9)) };
        const drift = e.cloudDrift(tile);
        const start = [2]f32{ f[0] * 300 - f[1] * 200, f[2] * 300 - f[3] * 200 };
        for ([2]f32{ f[0] * p[0] + f[1] * p[1], f[2] * p[0] + f[3] * p[1] }, drift, start) |at, d, s| {
            const off = @mod(at - d - s + tile / 2.0, tile) - tile / 2.0;
            try std.testing.expectApproxEqAbs(0, off, 0.1);
        }
    }
}

test "a closed layer passes the sky's blue on, broken cloud only the sun's light" {
    const closed: Environment = .{ .weather = .overcast };
    const grey = closed.cloudBase();
    try std.testing.expect(grey[2] / grey[0] > 0.9 and grey[2] / grey[0] < 1.1);
    try std.testing.expectEqual(0, Weather.partly.skylit());
}
