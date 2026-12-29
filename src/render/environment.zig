//! The environment state a game owns and the renderer reads: where the sun is and what the air
//! is made of. Directions: +X east, +Y up, -Z north.
//!
//! The atmosphere is the one in Hillaire 2020, "A Scalable and Production Ready Sky and
//! Atmosphere Rendering Technique". `transmittance` here is the CPU reference the GPU tables are
//! checked against, and gives the sun its colour.

const std = @import("std");
const math = @import("../math/math.zig");
const Vec3 = math.Vec3;

/// Lengths in metres, coefficients per metre for red, green and blue.
pub const Atmosphere = struct {
    ground_radius: f32 = 6_360_000,
    top_radius: f32 = 6_460_000,
    rayleigh_scattering: Vec3 = .{ 5.802e-6, 13.558e-6, 33.1e-6 },
    rayleigh_scale_height: f32 = 8_000,
    mie_scattering: f32 = 3.996e-6,
    mie_absorption: f32 = 4.4e-6,
    mie_scale_height: f32 = 1_200,
    /// Cornette-Shanks g of the haze particles, as in Hillaire 2020.
    mie_anisotropy: f32 = 0.8,
    ozone_absorption: Vec3 = .{ 0.650e-6, 1.881e-6, 0.085e-6 },
    /// Ozone density is a tent: 1 at this height, 0 at `ozone_half_width` above and below.
    ozone_center: f32 = 25_000,
    ozone_half_width: f32 = 15_000,

    /// What the air removes from a ray per metre at `height` above the ground.
    pub fn extinction(a: Atmosphere, height: f32) Vec3 {
        const rayleigh = @exp(-height / a.rayleigh_scale_height);
        const mie = @exp(-height / a.mie_scale_height);
        const ozone = @max(0, 1 - @abs(height - a.ozone_center) / a.ozone_half_width);
        return a.rayleigh_scattering * splat(rayleigh) +
            splat((a.mie_scattering + a.mie_absorption) * mie) +
            a.ozone_absorption * splat(ozone);
    }

    /// The share of light that survives from outside the atmosphere to a point `height` above the
    /// ground, along a direction whose cosine with straight up is `cos_zenith`. Zero when the
    /// ground is in the way.
    pub fn transmittance(a: Atmosphere, height: f32, cos_zenith: f32) Vec3 {
        const r = a.ground_radius + height;
        const side = r * r * (cos_zenith * cos_zenith - 1);
        if (cos_zenith < 0 and side + a.ground_radius * a.ground_radius >= 0) return splat(0);
        const distance = -r * cos_zenith + @sqrt(@max(0, side + a.top_radius * a.top_radius));

        const steps = 64;
        const dt = distance / steps;
        var depth = splat(0);
        for (0..steps) |i| {
            const t = (@as(f32, @floatFromInt(i)) + 0.5) * dt;
            const at = @sqrt(r * r + t * t + 2 * r * t * cos_zenith) - a.ground_radius;
            depth += a.extinction(at) * splat(dt);
        }
        return @exp(-depth);
    }
};

pub const ToneCurve = enum(u32) {
    /// Sobotka's AgX, the common minimal fit: keeps the hue of bright saturated colours.
    agx,
    /// The ACES reference and output transforms for sRGB, as fitted by Hill.
    aces,
};

/// Trial: the weather a game sets; all zero is today's clear, still, dry air.
pub const Weather = struct {
    /// Share of the sky the cloud layer covers, 0 to 1.
    cloud_cover: f32 = 0,
    /// Optical depth straight through the thickest cloud.
    cloud_depth: f32 = 20,
    /// The layer's height above the world's zero, metres.
    cloud_height: f32 = 1500,
    /// Fog: density per metre at `fog_base` (metres), falling by e every `fog_falloff` metres up.
    fog_density: f32 = 0,
    fog_base: f32 = 0,
    fog_falloff: f32 = 60,
    /// Ground mist: a second, thinner layer, as the fog.
    mist_density: f32 = 0,
    mist_base: f32 = 0,
    mist_falloff: f32 = 8,
    /// How wet surfaces are, 0 to 1; past a third, puddles gather on level ground.
    wetness: f32 = 0,
    /// Metres a second, and the direction it blows towards in radians from +x towards +z.
    wind_speed: f32 = 0,
    wind_direction: f32 = 0,

    pub fn on(w: Weather) bool {
        return w.cloud_cover > 0 or w.fog_density > 0 or w.mist_density > 0 or w.wetness > 0;
    }

    /// What the clouds do on average over the map (shaders/sky.slang's `cloudDepth` on a shape of mean 0.5 and spread
    /// `shape_sigma`): the share of the sky they cover, their mean optical depth there, and the sun's mean share through
    /// them at height `mu`.
    pub fn clouds(w: Weather, mu: f32) struct { cover: f32, depth: f32, sun: f32 } {
        if (w.cloud_cover <= 0) return .{ .cover = 0, .depth = 0, .sun = 1 };
        const steps = 64;
        var cover: f32 = 0;
        var depth: f32 = 0;
        var sun: f32 = 0;
        var weights: f32 = 0;
        for (0..steps) |i| {
            const z = -3 + 6 * (@as(f32, @floatFromInt(i)) + 0.5) / steps;
            const g = @exp(-0.5 * z * z);
            const n = 0.5 + shape_sigma * z;
            const d = std.math.clamp((n + w.cloud_cover - 1) * 3, 0, 1);
            weights += g;
            if (d > 0) cover += g;
            depth += g * d * d * w.cloud_depth;
            sun += g * @exp(-d * d * w.cloud_depth / @max(mu, 0.05));
        }
        return .{ .cover = cover / weights, .depth = if (cover > 0) depth / cover else 0, .sun = sun / weights };
    }
};

/// Trial: the spread of the cloud map's shape about its mean, 0.5 (shaders/skylight.slang's `cloudTexel`).
pub const shape_sigma = 0.11;

/// Trial: the share of the sun's light a cloud of optical depth `tau` passes on diffusely: two-stream, conservative,
/// asymmetry 0.85 (1 / (1 + 3/4 (1 - g) tau)).
pub fn cloudThrough(tau: f32) f32 {
    return 1 / (1 + 0.75 * 0.15 * tau);
}

pub const Environment = struct {
    /// Trial: the weather, and the seconds its wind has blown for.
    weather: Weather = .{},
    seconds: f64 = 0,
    /// Hours of local solar time, 0 to 24; the sun is highest at 12.
    time_of_day: f32 = 12,
    /// 1 to 365. 172 is the June solstice.
    day_of_year: f32 = 172,
    /// Degrees north of the equator.
    latitude: f32 = 45,
    atmosphere: Atmosphere = .{},
    /// What the ground far below reflects back into the sky.
    ground_albedo: Vec3 = .{ 0.3, 0.3, 0.3 },
    /// The sun's illuminance outside the atmosphere, in lux.
    sun_illuminance: f32 = 128_000,
    /// Exposure value at ISO 100: 15 suits full sun, lower values brighten the picture.
    exposure: f32 = 15,
    /// The curve from exposed scene values to the display.
    tone_curve: ToneCurve = .agx,

    /// Unit vector from the ground towards the sun.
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

    /// The sun's illuminance at `height` above the ground, in lux for red, green and blue: it
    /// dims and reddens towards the horizon and is zero below it.
    pub fn sunLight(e: Environment, height: f32) Vec3 {
        return splat(e.sun_illuminance) * e.atmosphere.transmittance(height, e.sunDirection()[1]);
    }

    /// Trial: the light of the cloud base's even glow per unit of the sun outside the air, rgb, per steradian.
    pub fn cloudBase(e: Environment) Vec3 {
        const mu = @max(e.sunDirection()[1], 0);
        const c = e.weather.clouds(mu);
        return e.atmosphere.transmittance(e.weather.cloud_height, mu) * splat(mu * cloudThrough(c.depth) / std.math.pi);
    }

    /// What scene values in lux-derived units are multiplied by before the tone curve.
    pub fn exposureScale(e: Environment) f32 {
        return 1 / (1.2 * @exp2(e.exposure));
    }

    /// An exposure value for `exposure` that follows the light: an incident meter's for the sun and sky on level
    /// ground (log2 of lux over 2.5), taken a quarter of the way back to full sun's 15 so that dusk and night look
    /// darker than day, as eyes see them, and kept from 5 (night stays dark) to 16.
    pub fn meteredExposure(e: Environment) f32 {
        const sun = e.sunDirection()[1];
        const c = e.weather.clouds(sun);
        const lux = luminance(e.sunLight(0)) * @max(sun, 0) * c.sun + e.sun_illuminance * skyIlluminance(sun) * (1 - c.cover) +
            std.math.pi * luminance(e.cloudBase()) * e.sun_illuminance * c.cover;
        const metered = @log2(lux / 2.5);
        return std.math.clamp(15 + 0.75 * (metered - 15), 5, 16);
    }
};

/// The sky's illuminance on level ground per unit of the sun's outside the air, in luminance, for the sun's
/// direction's height `sun_y`: from a CPU port of Hillaire's reference model with `Atmosphere`'s defaults, by sun
/// elevation in degrees.
/// shortcut: fixed to the default atmosphere and ground albedo, so a changed one meters a little off; read back the
/// sky's irradiance table when games change the air.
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
    // Day 81 is the March equinox: the sun is over the equator.
    const equinox: Environment = .{ .day_of_year = 81, .latitude = 45 };
    try expectNear(.{ 0, @sqrt(0.5), @sqrt(0.5) }, equinox.sunDirection(), 0.01);
    var e = equinox;
    e.time_of_day = 6;
    try expectNear(.{ 1, 0, 0 }, e.sunDirection(), 0.01);
    e.time_of_day = 18;
    try expectNear(.{ -1, 0, 0 }, e.sunDirection(), 0.01);
    e.time_of_day = 0;
    try std.testing.expect(e.sunDirection()[1] < -0.7);

    // At the June solstice the noon sun stands 23.44 degrees higher.
    const solstice: Environment = .{ .day_of_year = 172, .latitude = 45 };
    const elevation = std.math.asin(solstice.sunDirection()[1]) * std.math.deg_per_rad;
    try std.testing.expectApproxEqAbs(@as(f32, 68.44), elevation, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 1), math.length(solstice.sunDirection()), 1e-5);
}

test "transmittance straight up matches the closed form" {
    const a: Atmosphere = .{};
    // Each density integrates in closed form over height: scale height, or the tent's area.
    const depth = a.rayleigh_scattering * splat(a.rayleigh_scale_height) +
        splat((a.mie_scattering + a.mie_absorption) * a.mie_scale_height) +
        a.ozone_absorption * splat(a.ozone_half_width);
    try expectNear(@exp(-depth), a.transmittance(0, 1), 0.003);
    // Near white, slightly warm.
    try expectNear(.{ 0.936, 0.863, 0.759 }, a.transmittance(0, 1), 0.005);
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
    // At the horizon: red, a little green, no blue.
    try std.testing.expect(last[0] > 0.03 and last[0] < 0.15);
    try std.testing.expect(last[1] < 0.02);
    try std.testing.expect(last[2] < 0.001);
    try expectNear(.{ 0, 0, 0 }, a.transmittance(0, -0.01), 0);
    // From high up the ground falls away and the sun is seen below the level horizon.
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

test "trial: overcast at noon meters by the cloud's diffuse share" {
    const clear: Environment = .{};
    var overcast = clear;
    overcast.weather.cloud_cover = 1;
    overcast.weather.cloud_depth = 30;
    const c = overcast.weather.clouds(clear.sunDirection()[1]);
    try std.testing.expect(c.cover > 0.99 and c.sun < 0.01);
    const drop = clear.meteredExposure() - overcast.meteredExposure();
    std.debug.print("overcast: cover {d:.3} depth {d:.2} sun {d:.4}; meter {d:.2} -> {d:.2} EV (drop {d:.2})\n", .{ c.cover, c.depth, c.sun, clear.meteredExposure(), overcast.meteredExposure(), drop });
    try std.testing.expect(drop > 1 and drop < 2.5);
}
