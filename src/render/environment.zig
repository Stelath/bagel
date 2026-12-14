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
    /// Henyey-Greenstein g of the haze particles.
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

pub const Environment = struct {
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

    /// What scene values in lux-derived units are multiplied by before the tone curve.
    pub fn exposureScale(e: Environment) f32 {
        return 1 / (1.2 * @exp2(e.exposure));
    }
};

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
