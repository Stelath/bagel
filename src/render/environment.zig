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
    /// The air thins out as exp(-(height / scale height) ^ this): 1 for air of one temperature. Real air, colder higher up,
    /// thins faster than that, which narrows the edge seen from space.
    rayleigh_falloff: f32 = 1,
    mie_scattering: f32 = 3.996e-6,
    mie_absorption: f32 = 4.4e-6,
    mie_scale_height: f32 = 1_200,
    /// Cornette-Shanks g of the haze particles, as in Hillaire 2020.
    mie_anisotropy: f32 = 0.8,
    ozone_absorption: Vec3 = .{ 0.650e-6, 1.881e-6, 0.085e-6 },
    /// Ozone density is a tent: 1 at this height, 0 at `ozone_half_width` above and below.
    ozone_center: f32 = 25_000,
    ozone_half_width: f32 = 15_000,
    /// The haze of fine drops between the weather and the ozone, thin and as good as clear: what it scatters per metre in its
    /// middle, 4.5e-7 in the quietest years, 1e-6 in most and 1.6e-5 after a great eruption. From the ground it whitens dusk;
    /// from space it is the sharp white rim under the blue. A bell, `high_haze_depth` its standard deviation.
    high_haze: f32 = 0,
    high_haze_height: f32 = 20_000,
    /// The moon before the sun: x the radius in metres of its shadow, about 90 km, and yz how far east and south of the
    /// camera the shadow's axis goes by. 0 for none. Within it no sun shines and the sky is lit from beyond its edge.
    eclipse: Vec3 = .{ 0, 0, 0 },

    const high_haze_depth = 4_000;

    /// The air as an eye or a camera sees the whole spectrum through it. The usual numbers above are those of three single
    /// wavelengths: they let through twice the red of a low sun, and from space the air's edge is mauve where it should be blue.
    /// Fitted to 38 wavelengths and the mean density measured up to 60 km: low suns, the edge from orbit, the haze looked down
    /// through and the day's sky from the ground all come within 1% of the spectrum's, in clear and in hazy air.
    pub const measured: Atmosphere = .{
        .rayleigh_scattering = .{ 5.83e-6, 12.08e-6, 27.82e-6 },
        .rayleigh_scale_height = 8_983,
        .rayleigh_falloff = 1.1636,
        .ozone_absorption = .{ 2.62e-6, 1.63e-6, 0 },
    };

    /// What the air removes from a ray per metre at `height` above the ground.
    pub fn extinction(a: Atmosphere, height: f32) Vec3 {
        const rayleigh = @exp(-std.math.pow(f32, @max(height, 0) / a.rayleigh_scale_height, a.rayleigh_falloff));
        const mie = @exp(-height / a.mie_scale_height);
        const ozone = @max(0, 1 - @abs(height - a.ozone_center) / a.ozone_half_width);
        const high = (height - a.high_haze_height) / high_haze_depth;
        return a.rayleigh_scattering * splat(rayleigh) +
            splat((a.mie_scattering + a.mie_absorption) * mie + a.high_haze * @exp(-0.5 * high * high)) +
            a.ozone_absorption * splat(ozone);
    }

    /// The share of light that survives from outside the atmosphere to a point `height` above the
    /// ground, along a direction whose cosine with straight up is `cos_zenith`. Zero when the
    /// ground is in the way.
    pub fn transmittance(a: Atmosphere, height: f32, cos_zenith: f32) Vec3 {
        const r = a.ground_radius + height;
        const side = r * r * (cos_zenith * cos_zenith - 1);
        if (cos_zenith < 0 and side + a.ground_radius * a.ground_radius >= 0) return splat(0);
        if (r > a.top_radius) {
            // From above the air a ray has none of it before it, or twice what lies beyond its lowest point.
            if (cos_zenith >= 0) return splat(1);
            const half = a.transmittance(r * @sqrt(1 - cos_zenith * cos_zenith) - a.ground_radius, 0);
            return half * half;
        }
        const distance = -r * cos_zenith + @sqrt(@max(0, side + a.top_radius * a.top_radius));

        // Steps that grow with the square of the way, so that the first are short enough for a thin haze on the ground.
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
    // Heights, and how high the ray passes at its lowest; from 99 km up it has nearly all the air's edge before it.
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

/// One second adaptation time, independent of the number of rendered frames.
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
    /// Sobotka's AgX, the common minimal fit: keeps the hue of bright saturated colours.
    agx,
    /// The ACES reference and output transforms for sRGB, as fitted by Hill.
    aces,
    /// AgX with more contrast through the middle of the display range.
    agx_contrast,
    /// AgX with a steeper midtone response and restrained local contrast after temporal filtering.
    agx_detail,
    /// The response of the eye's cones: the steepest through the middle. Made for `Environment.eyes`.
    cones,
};

/// What the camera's lens and film do to the light that reaches them. All zero is a perfect lens, which looks and costs
/// what the renderer did without it.
pub const Lens = struct {
    /// Share of the light the glass scatters wide around where it belongs: the glare around the sun and bright sky, and
    /// a veil over the rest. A clean lens scatters 0.01 to 0.03, an old or dusty one 0.05 to 0.1.
    glare: f32 = 0,
    /// Metres the opening is across, its focal length over its f-number. Zero keeps everything sharp.
    aperture: f32 = 0,
    /// Metres along the view at which things are sharp under `aperture`.
    focus: f32 = 10,
    /// Pixels at 1080 rows that a point is blurred to, in the middle of the picture and in its corners, where its colours
    /// part as well.
    softness: f32 = 0,
    corner_softness: f32 = 0,
    /// How much smaller things are drawn in the corners than in the middle, as a share: straight lines near the edges bow
    /// out. A good wide lens has 0.01 to 0.03, an action camera 0.2.
    distortion: f32 = 0,
    /// A true wide lens, which `distortion` only hints at: 0 draws the ordinary flat picture, whose edges stretch until it
    /// ends at 180 degrees; 0.5 the stereographic one, which keeps every small shape its shape and balls round; 1 the
    /// equidistant one of most action cameras and fisheyes; 1.5 that of equal areas. The camera's angle from the bottom to
    /// the top stays what it is, the sides take in what the lens gives them, past straight abeam if need be. The scene itself
    /// is drawn that way, as sharp in the middle as at the edges.
    /// The game must ask for `.extras = .{ .wide_lens = true }` in its build.
    /// shortcut: the angle from bottom to top stays under 180 degrees, nothing is left out for being hidden or out of the
    /// picture, and water, glass and panes still draw flat; give them `projected` when a wide shot needs them.
    wide: f32 = 0,
    /// How much spray lies on the lens, from 0 (dry) to 1.
    droplets: f32 = 0,
    /// How large that spray's drops are drawn for being out of focus, as the radius of a point's disc in shares of the picture's height: 0
    /// for small lenses that bend what is behind them, 0.03 to 0.05 for the soft pale discs of a small camera behind its glass.
    droplet_blur: f32 = 0,
    /// How unlike each other those discs are: 0 for a fine spray's, all round and of about one size, 1 for what splashed or melted
    /// there, from half to twice as large, the large ones oval with a bright rim.
    droplet_odd: f32 = 0,
    /// Stops the corners are darker than the middle.
    vignette: f32 = 0,
    /// Seconds the shutter is open for each picture, and what moves smears over the way it goes meanwhile, at most from one
    /// frame to the next: 1/48 as a film's, 1/200 for a hint of it, 0 for none. Needs the anti-aliasing over time.
    shutter: f32 = 0,
    /// How much the camera sharpens its own picture: 0.5 for a film camera's hint of it, 1 for an action camera or a telephone.
    sharpen: f32 = 0,
    /// Film grain, moving each frame: its standard deviation in the mid-tones, as a share of the display's range.
    grain: f32 = 0,

    pub fn on(l: Lens) bool {
        return l.glare > 0 or l.aperture > 0 or l.softness > 0 or l.corner_softness > 0 or l.distortion != 0 or l.droplets > 0 or l.vignette > 0 or l.shutter > 0 or l.sharpen > 0 or l.grain > 0;
    }
};

/// Sees the picture as eyes do in place of a camera, region by region: dark rooms open up and the window in them comes
/// down, with no halo between, and the colour of the light where it is dim is taken for white. For games that go indoors
/// by day, with `tone_curve` `.cones`.
pub const Eyes = struct {
    /// What is kept of how far a region lies above or below the middle of the picture's range: 1 leaves it as it is.
    bright: f32 = 0.6,
    dark: f32 = 0.6,
    /// The share of the dim light's colour that is taken out: 1 makes a white wall white under any light.
    white: f32 = 0.6,
};

/// The camera's white balance, `white`, multiplies the light itself, before the tone curve. The rest is the colourist's
/// hand on the finished picture, on display values after the tone curve, red, green and blue: each
/// channel is mixed from the three by its row of `mix`, then comes out as (value * slope + offset) ^ power, and then the
/// whole is saturated. Offsets colour the shadows, slopes the highlights, powers between. The defaults change nothing.
pub const Grade = struct {
    white: [3]f32 = @splat(1),
    mix: [3][3]f32 = .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } },
    slope: [3]f32 = @splat(1),
    offset: [3]f32 = @splat(0),
    power: [3]f32 = @splat(1),
    saturation: f32 = 1,
};

/// Clouds, fog and wet ground. All zero is clear weather, which looks and costs what the renderer did without it.
/// Heights are world y in metres; the presets' fog and mist lie on y 0, so a game whose ground lies higher lifts their
/// bases by its ground's height.
pub const Weather = struct {
    /// Share of the sky the cloud layer covers, 0 to 1.
    cloud_cover: f32 = 0,
    /// Optical thickness straight through the layer's thickest parts; it thins towards their edges.
    cloud_depth: f32 = 0,
    cloud_height: f32 = 1500,
    /// Metres of cloud above the base. Zero selects the single layer.
    cloud_thickness: f32 = 0,
    /// How large the clouds are across against the map's, whose largest are about 2 km.
    cloud_size: f32 = 1,
    /// How many times longer the clouds are along the wind than across it: over 1 draws them out into bands.
    cloud_stretch: f32 = 1,
    /// Thin ice far above the clouds: the most of the sky behind that its thickest streaks hide, 0 to 1. The sun's light
    /// on the ground does not dim under it.
    cirrus: f32 = 0,
    /// From 0, open sky, over 0.7, sheets of loose threads, to 1, a veil over the whole sky.
    cirrus_cover: f32 = 1,
    /// Metres a second the cirrus drifts, in the wind's direction.
    cirrus_speed: f32 = 0,
    /// How much of the open sky's light the clouds pass on at least, 0 to 1, beside the sun's: broken ones have none otherwise, and look warm.
    clouds_skylit: f32 = 0,
    /// Fog: extinction per metre at `fog_base`, falling by e every `fog_falloff` metres up.
    fog_density: f32 = 0,
    /// Metres of the fog on the way to the eye whose light is looked up: the sun's in the shadow maps, and the sky's, where there is
    /// bounced light, by how much of it gets in between what stands there, which goes for the fog behind too. 0 for all of both.
    fog_shadow_range: f32 = 0,
    fog_base: f32 = 0,
    fog_falloff: f32 = 60,
    /// The colour of the light the fog has from the sky and the ground, against grey: blue where shade lies under clear
    /// air. What it has from the sun keeps the sun's.
    fog_tint: Vec3 = @splat(1),
    /// How much of the sun's light it scatters: less where a thick wood shades more of it than the shadows show.
    fog_sun: f32 = 1,
    /// Mist: a second, thinner layer near the ground, as the fog.
    mist_density: f32 = 0,
    mist_base: f32 = 0,
    mist_falloff: f32 = 8,
    /// How wet surfaces are, 0 to 1.
    wetness: f32 = 0,
    /// The share of open, level ground that grains of fresh snow hide, seen from above, on average: 0.05 is a dusting. They
    /// lie in patches, the more so the less there is, hide more the flatter one looks, and stay off what is steep. No drifts:
    /// at most a fifth anywhere.
    /// shortcut: things drawn as voxels far off stay bare, and so does what rays see; give them its mean for thicker snow.
    snow: f32 = 0,
    /// Metres a second, and the direction it blows towards in radians from +x towards +z. The clouds drift with it.
    wind_speed: f32 = 0,
    wind_direction: f32 = 0,

    pub const clear: Weather = .{};
    pub const partly: Weather = .{ .cloud_cover = 0.45, .cloud_depth = 40, .wind_speed = 8, .wind_direction = 0.6 };
    pub const overcast: Weather = .{ .cloud_cover = 1, .cloud_depth = 60, .cloud_height = 1200, .fog_density = 0.00008, .fog_falloff = 400, .wind_speed = 5, .wind_direction = 0.6 };
    pub const foggy_morning: Weather = .{ .cloud_cover = 0.2, .cloud_depth = 6, .fog_density = 0.004, .fog_base = 10, .fog_falloff = 60, .mist_density = 0.05, .mist_base = 0, .mist_falloff = 8, .wetness = 0.3, .wind_speed = 1 };
    pub const after_rain: Weather = .{ .cloud_cover = 0.7, .cloud_depth = 18, .cloud_height = 1300, .fog_density = 0.0003, .fog_falloff = 150, .wetness = 1, .wind_speed = 6, .wind_direction = 2.2 };

    /// Field by field, `a` at 0 and `b` at 1. The wind's direction takes the shorter way round.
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

    /// Whether anything is drawn: clouds, cirrus, fog, wetness or snow.
    pub fn on(w: Weather) bool {
        return w.cirrus > 0 or w.cloud_cover > 0 and w.cloud_depth > 0 or w.fog_density > 0 or w.mist_density > 0 or w.wetness > 0 or w.snow > 0;
    }

    /// The share of the cloud map's thinnest values over which a cloud's edge fades in: shaders/sky.slang's CLOUD_EDGE.
    pub const cloud_edge = 0.3;

    /// The blue sky's hue, of luminance 1.
    pub const sky_hue: Vec3 = .{ 0.62, 1, 1.95 };

    /// How much of the light the clouds pass on is counted as entering them from the open sky above, not the sun.
    /// shortcut: only as the cover closes, since broken cloud's looks were set without it; make it 1 when they are set anew.
    pub fn skylit(w: Weather) f32 {
        const x = std.math.clamp(2 * w.cloud_cover - 1, 0, 1);
        return @max(w.clouds_skylit, x * x * (3 - 2 * x));
    }

    /// The scale from metres on the layer to the map's along the wind and across it.
    pub fn cloudScale(w: Weather) [2]f32 {
        const across = 1 / @max(w.cloud_size, 0.01);
        return .{ across / @max(w.cloud_stretch, 0.01), across };
    }

    /// The map's x and z of a place on the layer, as rows: `cloudScale` in the wind's frame, turned back.
    pub fn cloudFrame(w: Weather) [4]f32 {
        const along, const across = w.cloudScale();
        const c = @cos(w.wind_direction);
        const s = @sin(w.wind_direction);
        const turn = (along - across) * c * s;
        return .{ across + (along - across) * c * c, turn, turn, across + (along - across) * s * s };
    }

    /// The cloud at shape value `v` of the map, as shaders/sky.slang's `cloudAt`: the share of the place covered and the
    /// optical depth straight through the covered part.
    pub fn cloudAt(w: Weather, v: f32) struct { cover: f32, depth: f32 } {
        const th = (1 - w.cloud_cover) * (1 + cloud_edge) - cloud_edge;
        const x = std.math.clamp((v - th) / cloud_edge, 0, 1);
        const body = std.math.clamp((v - th) / @max(1 - th, 1e-3), 0, 1);
        return .{ .cover = x * x * (3 - 2 * x), .depth = w.cloud_depth * (0.05 + 0.95 * body) };
    }

    /// Two-stream diffuse transmission through optical depth `tau` of cloud (asymmetry 0.85).
    pub fn diffuseThrough(tau: f32) f32 {
        return 1 / (1 + 0.75 * 0.15 * tau);
    }

    /// What the clouds do over the whole map, whose shape values are each equally common (src/render/clouds.zig), for the
    /// sun at height `sun_y`: the share covered, the mean optical depth of the covered part, the sun's share through
    /// them, and the share of the sun's light on the layer that leaves its base diffusely.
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

/// A light that stands somewhere: a bulb, a torch, a window's glow. Drawn by the package `bagel.lamps`. It casts no
/// shadow, so give it no more `reach` than its room, or a way to face.
pub const Lamp = struct {
    position: Vec3,
    /// Candela straight ahead: a 60 W bulb gives 65 every way, a candle 1.
    light: Vec3 = .{ 80, 63, 44 },
    /// Metres from its middle to its edge. A larger one lights softer what is close, and shines broader in what is glossy.
    radius: f32 = 0.03,
    /// Metres it lights things within, fading towards them.
    reach: f32 = 10,
    /// The way it shines, of any length, as a flat lamp or a window does; null for all round.
    facing: ?Vec3 = null,
    /// Radians either side of `facing` that it shines: up to a quarter turn for a flat lamp, less for a spotlight.
    spread: f32 = std.math.pi / 2.0,
    /// How strongly it shows in what is glossy: 0 for one that only fills in the dark and should not be found out.
    highlight: f32 = 1,

    /// Metres from `eye` to the nearest thing it can light.
    fn away(l: Lamp, eye: Vec3) f32 {
        return @max(0, math.length(l.position - eye) - l.reach);
    }
};

/// A box of dusty air, a room's: the sun's shafts show in it, and motes glint there. Drawn by the package `bagel.dust`.
pub const Dust = struct {
    centre: Vec3,
    /// Metres from the centre to each side.
    half: Vec3,
    /// What it scatters of the light through it, per metre: 0.02 in a dusty hall, 0.3 to show a shaft a hand long.
    density: f32 = 0.05,
    /// Thinner and thinner from the middle to the sides, as a puff of breath, gas or smoke, instead of filling the box evenly.
    puff: bool = false,
    /// Motes per cubic metre large enough to see one by one, 0 for none.
    motes: f32 = 0,
    /// Metres from the middle of the largest mote to its edge; most are a third of it. Larger than life, for real ones
    /// glint: a room some metres across needs about the default to show any, a hollow half of it.
    mote_radius: f32 = 0.002,

    fn away(d: Dust, eye: Vec3) f32 {
        return math.length(@max(@abs(eye - d.centre) - d.half, splat(0)));
    }
};

/// The planet the scene stands on or flies over, whole: its curve, its edge against space, the sea and the weather all over it.
/// Drawn by the package `bagel.planet`. Its air is `Environment.atmosphere`, and its middle lies straight below the camera
/// however far that goes, so the light on things needs nothing else: a hull is lit from below by what is there.
/// `Environment.ground_albedo` is what that light takes for the sea and the clouds together.
pub const Planet = struct {
    /// Metres from its ground to the world's height 0: 0 for a scene that stands on it, 400,000 for one in orbit.
    altitude: f64 = 0,
    /// Turns the world's directions into the planet's own. To fly over it, turn it: by the metres flown over its radius.
    turn: math.Quat = .{ 0, 0, 0, 1 },
    /// Its weather: of `Weather`, the clouds' cover, height, thickness and depth, the cirrus and the wind's speed, which
    /// roughens the sea. `Environment.weather` is the one over a scene on the ground.
    weather: Weather = .{ .cloud_cover = 0.5, .cloud_height = 700, .cloud_thickness = 2600, .cloud_depth = 60, .cirrus = 0.5, .cirrus_cover = 0.4, .wind_speed = 7 },
    cirrus_height: f32 = 10_000,
    /// How still the low air lies, in kelvin of the lid over it: with the wind it chooses the kind of cloud. Under half a
    /// degree scattered heaps, or gust fronts in rings when it blows over 8 m/s; over it patches with clear lanes; from 2.5 on,
    /// as over cold seas, closed cells and open ones.
    stillness: f32 = 0.5,
    /// The share of light that comes back up out of deep water.
    sea: Vec3 = .{ 0.003, 0.018, 0.05 },

    /// `turn` for a camera at `eye`: the planet's place below it follows as it goes across. Of length 1 whatever `turn` is:
    /// a ten-thousandth too long would lift the sea over the clouds.
    pub fn under(p: Planet, eye: Vec3, radius: f32) math.Quat {
        const turn = p.turn / @as(math.Quat, @splat(@sqrt(@reduce(.Add, p.turn * p.turn))));
        const away = @sqrt(eye[0] * eye[0] + eye[2] * eye[2]);
        if (away == 0) return turn;
        // Up at `eye` leans the way it went.
        return math.product(turn, math.axisAngle(.{ eye[2] / away, 0, -eye[0] / away }, away / radius));
    }
};

test "what lies under the camera follows it across the planet" {
    const p: Planet = .{ .turn = math.axisAngle(math.normalize(.{ 1, 2, 3 }), 0.7) * @as(math.Quat, @splat(1.001)) };
    const at = math.rotate(p.under(.{ 3000, 0, -4000 }, 1_000_000), .{ 0, 1, 0 });
    const want = math.rotate(math.axisAngle(math.normalize(.{ 1, 2, 3 }), 0.7), math.normalize(.{ 0.003, 1, -0.004 }));
    inline for (0..3) |i| try std.testing.expectApproxEqAbs(want[i], at[i], 1e-6);
}

/// The things of `all` nearest `eye`, as many as `out` holds, nearest first.
/// shortcut: those behind the camera count too; leave them out when a game has more in sight than fit.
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
    /// Hours of local solar time, 0 to 24; the sun is highest at 12.
    time_of_day: f32 = 12,
    /// Clear by default; a game sets it, or blends two with `Weather.blend`.
    weather: Weather = .clear,
    /// Seconds of the weather's clock, which drifts the clouds; `App.render` steps it a 60th a frame.
    seconds: f64 = 0,
    /// 1 to 365. 172 is the June solstice.
    day_of_year: f32 = 172,
    /// Degrees north of the equator.
    latitude: f32 = 45,
    atmosphere: Atmosphere = .{},
    /// What the ground far below reflects back into the sky.
    ground_albedo: Vec3 = .{ 0.3, 0.3, 0.3 },
    /// Strength of stable per-instance variation in foliage reflectance.
    foliage_variation: f32 = 0,
    /// Typical height of an unscaled tree in metres. Zero disables crown-scale lighting.
    tree_height: f32 = 0,
    /// World height in metres that ranges of wooded hills past the end of the land reach up to. Zero draws none.
    far_ridges: f32 = 0,
    /// The sun's illuminance outside the atmosphere, in lux.
    sun_illuminance: f32 = 128_000,
    /// How strongly the sky overhead lights things, against what its air and clouds would, and less towards the horizon; it
    /// looks the same. For bright clouds out of sight up there, or for a style with softer or harder shade.
    sky_light: f32 = 1,
    /// The colour of that, against the sky's own: clouds up there are whiter than the blue between them, so about 2, 1.2, 0.8
    /// for a clear sky's shade as a camera sees it. Baked light does not notice a change of it.
    sky_tint: Vec3 = .{ 1, 1, 1 },
    /// Exposure value at ISO 100: 15 suits full sun, lower values brighten the picture.
    exposure: f32 = 15,
    /// Stops added after metering. Positive values brighten the scene.
    exposure_compensation: f32 = 0,
    /// The share the exposure follows of how far the frame's light sits below open ground's at `exposure` (up to
    /// `follow_most`), over about a second (`meterRate`): 0 keeps `exposure` as it is.
    follow_scene: f32 = 0,
    /// In EV. Under closed crowns the ground lies further down than this.
    follow_most: f32 = 3,
    /// The curve from exposed scene values to the display.
    tone_curve: ToneCurve = .agx,
    lens: Lens = .{},
    grade: Grade = .{},
    /// Null is a camera, and costs nothing.
    eyes: ?Eyes = null,
    /// The lamps there are, the game's own to keep and change; the 16 whose light is nearest the camera are lit.
    lamps: []const Lamp = &.{},
    /// Where the air is dusty, likewise; the 4 nearest are drawn.
    dust: []const Dust = &.{},
    /// Null for a sky over flat land.
    planet: ?Planet = null,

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
        if (e.atmosphere.eclipse[0] > 0) return splat(0);
        return splat(e.sun_illuminance) * e.atmosphere.transmittance(height, e.sunDirection()[1]);
    }

    /// What scene values in lux-derived units are multiplied by before the tone curve.
    pub fn exposureScale(e: Environment) f32 {
        return 1 / (1.2 * @exp2(e.exposure - e.exposure_compensation));
    }

    /// An exposure value for `exposure` that follows the light: an incident meter's for the sun and sky on level
    /// ground (log2 of lux over 2.5), taken a quarter of the way back to full sun's 15 so that dusk and night look
    /// darker than day, as eyes see them, and kept from 5 (night stays dark) to 16.
    pub fn meteredExposure(e: Environment) f32 {
        const sun = e.sunDirection()[1];
        const m = e.weather.cloudMean(sun);
        // Under cloud: the sun by its share, the open sky where the clouds are not, their base where they are.
        const base = if (m.cover > 0) luminance(e.cloudBase()) * std.math.pi else 0;
        const lux = luminance(e.sunLight(0)) * @max(sun, 0) * m.share + e.sun_illuminance * (skyIlluminance(sun) * (1 - m.cover) + base * m.cover) * e.overhead();
        const metered = @log2(lux / 2.5);
        return std.math.clamp(15 + 0.75 * (metered - 15), 5, 16);
    }

    /// The sky's light on level ground, as `sky_light` and `sky_tint` have it, against the air's: see `skyBoost` in shaders/sky.slang.
    pub fn overhead(e: Environment) f32 {
        return 0.5 + 0.5 * e.sky_light * luminance(e.sky_tint);
    }

    /// What lights the air under cloud and the fog, in lux per steradian: radiance from every direction alike that
    /// gives the sky's irradiance on level ground from above, the sun's left out, and the ground's from below.
    /// shortcut: grey, as `skyIlluminance` is; send the irradiance table's colour if a game's fog in clear air looks
    /// too grey. Taken here, not from that table, because shaders hoist its reads out of their weather's branches.
    pub fn evenField(e: Environment) Vec3 {
        const sun = e.sunDirection()[1];
        const m = e.weather.cloudMean(sun);
        const base = if (m.cover > 0) luminance(e.cloudBase()) * std.math.pi else 0;
        const sky = e.sun_illuminance * (skyIlluminance(sun) * (1 - m.cover) + base * m.cover);
        const ground = luminance(e.sunLight(0)) * @max(sun, 0) * m.share + sky;
        return e.weather.fog_tint * (splat(sky) + e.ground_albedo * splat(ground)) / splat(2 * std.math.pi);
    }

    /// The radiance of the cloud layer's base per unit of the sun's illuminance outside the air: the sun's light and
    /// the sky's let through diffusely, and the ground's light it reflects back down, averaged over the map.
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

    /// The clouds' drift, in metres along x and z, wrapped by `tile` metres: the wind times `seconds`, in 64 bits.
    pub fn cloudOffset(e: Environment, tile: f64) [2]f32 {
        const w = e.weather;
        return wrapped(@as(f64, w.wind_speed) * e.seconds, w.wind_direction, tile);
    }

    /// `cloudOffset` in the cloud map's own metres, `Weather.cloudFrame` of it.
    pub fn cloudDrift(e: Environment, tile: f64) [2]f32 {
        return wrapped(@as(f64, e.weather.wind_speed) * e.weather.cloudScale()[0] * e.seconds, e.weather.wind_direction, tile);
    }

    /// The cirrus's drift in the frame shaders/sky.slang turns it to, wrapped where all its scales of the map repeat.
    pub fn cirrusDrift(e: Environment) [2]f32 {
        return wrapped(@as(f64, e.weather.cirrus_speed) * e.seconds, e.weather.wind_direction - 0.5351, 1_200_000);
    }

    fn wrapped(metres: f64, direction: f64, tile: f64) [2]f32 {
        return .{ @floatCast(@mod(metres * @cos(direction), tile)), @floatCast(@mod(metres * @sin(direction), tile)) };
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
    for ([_]Atmosphere{ .{}, .measured }) |air| {
        var a = air;
        a.high_haze = 1e-6;
        // Each density integrates in closed form over height: scale height, the tent's or the bell's area.
        const depth = a.rayleigh_scattering * splat(a.rayleigh_scale_height * std.math.gamma(f32, 1 + 1 / a.rayleigh_falloff)) +
            splat((a.mie_scattering + a.mie_absorption) * a.mie_scale_height + a.high_haze * Atmosphere.high_haze_depth * @sqrt(2 * std.math.pi)) +
            a.ozone_absorption * splat(a.ozone_half_width);
        try expectNear(@exp(-depth), a.transmittance(0, 1), 0.003);
    }
    // Near white, slightly warm.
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

test "weather blends field by field, and overcast hides the sun and lowers the meter" {
    const half = Weather.blend(.clear, .overcast, 0.5);
    try std.testing.expectEqual(0.5, half.cloud_cover);
    try std.testing.expectEqual(30, half.cloud_depth);
    // Halfway from 6.2 to 0.2 the short way, over 2 pi.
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
    // A cloud over (300, -200) at the start is found downwind later, at the same place in the map.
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
