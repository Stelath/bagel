// The atmosphere of Hillaire 2020, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique", after
// its public reference implementation (github.com/sebh/UnrealEngineSkyAtmosphere, RenderSkyCommon.hlsl and
// RenderSkyRayMarching.hlsl): the media, phase functions, table sizes and parameterisations and the ray march.
// Shared by the passes that build the tables (atmosphere.slang, skylight.slang), the seam that reads them
// (sky.slang) and the self-test's probe. It declares no global parameters, so importing it adds no bindings.
//
// Lengths in km. Positions are centred on the planet with +y up, so the camera is at (0, r, 0) and a world
// direction is used as it is: the scene is small enough for the ground under it to be flat.
import shared;
import extras;

/// Mirrored by `shared.Air` in src/render/shared.zig: the atmosphere and what the table passes are built for.
struct Air {
    float4 rayleigh_scattering; // rgb, per km; a: the density falls as exp(-(height / scale height) ^ a)
    float4 ozone_absorption; // rgb, per km
    float4 ground_albedo; // rgb
    float4 sun_direction; // xyz: unit, towards the sun
    // The view rays of `View`, for the haze volume's texels.
    float4 ray_x;
    float4 ray_y;
    float4 ray_z; // w as `wideOf`
    float mie_scattering; // per km
    float mie_absorption; // per km
    float rayleigh_scale_height; // km
    float mie_scale_height; // km
    float mie_anisotropy;
    float ozone_center; // km
    float ozone_half_width; // km
    float ground_radius; // km
    float top_radius; // km
    float camera_radius; // km
    float high_haze; // scattering per km in the middle of the thin layer far over the weather
    float high_haze_height; // km
    float4 cloud_base; // weather: rgb the cloud base's radiance per unit of the sun's outside, a the share covered
    float4 cloud; // weather: x the covered part's mean optical depth, y the sun's mean share through the clouds
    float4 eclipse; // x the radius in km of the moon's shadow, 0 for none; yz km, east and south from the camera to its axis
};

/// Table sizes, as the reference implementation's; mirrored in src/render/sky.zig.
static const uint2 TRANSMITTANCE_SIZE = uint2(256, 64);
static const uint MULTISCATTERING_SIZE = 32;
static const uint2 SKY_VIEW_SIZE = uint2(192, 108);
static const uint IRRADIANCE_SIZE = 32;
static const uint DOME_SIZE = 32;
/// The haze volume: layers of `HAZE_SIZE` texels square across the view, layer k holding the haze over
/// HAZE_KM ((k + 1) / HAZE_LAYERS)^2 km, side by side `HAZE_ROW` layers across.
static const uint HAZE_SIZE = 32;
static const uint HAZE_LAYERS = 32;
static const float HAZE_KM = 32;
static const uint HAZE_ROW = 8;
static const uint2 HAZE_ATLAS = uint2(HAZE_ROW, HAZE_LAYERS / HAZE_ROW) * HAZE_SIZE;
/// The seam's texture: the sky-view table, with the irradiance table below it at the left, then from row
/// `HAZE_TOP` the haze's layers. One texture, so a shading pass samples one texture for all of the sky.
static const uint HAZE_TOP = SKY_VIEW_SIZE.y + IRRADIANCE_SIZE;
/// Below the haze from row CLOUD_ROW, the cloud map (src/render/clouds.zig): CLOUD_TEXELS a side and a texel of the
/// tile's far side around it. The texture is exactly four times its height without what follows the haze, so every other
/// coordinate in it goes by a power of two exactly and the tables read as they did; twice where no game wants that.
static const uint CLOUD_ROW = HAZE_TOP + HAZE_ATLAS.y;
static const uint CLOUD_TEXELS = 254;
/// Below that, how much of the sun a thick cloud near by lets through (`throughVeil` in shaders/shadow.slang), and the light it
/// sends down on the ground about it (`fromVeil`).
static const uint VEIL_ROW = 2 * CLOUD_ROW;
static const uint2 VEIL_MAP = uint2(256, 384);
static const uint GLOW_ROW = VEIL_ROW + VEIL_MAP.y + 8;
static const uint2 GLOW_MAP = uint2(64, 128);
static const uint2 SKY_SIZE = uint2(max(SKY_VIEW_SIZE.x, HAZE_ATLAS.x), (PLUMES ? 4 : 2) * CLOUD_ROW);

/// Where `uv` across the view falls in layer `k` of the haze, in the seam's texture, kept to the layer's texel
/// centres so that filtering never reaches the next.
float2 hazeUv(float2 uv, uint k) {
    float2 corner = float2(k % HAZE_ROW, k / HAZE_ROW) * HAZE_SIZE + float2(0, HAZE_TOP);
    return (corner + clamp(uv * HAZE_SIZE, 0.5, HAZE_SIZE - 0.5)) / float2(SKY_SIZE);
}

/// The optical depth of fog `f` (x extinction per metre at height y, falling by e every z metres up) over `length`
/// metres from `eye` along unit `dir`, in closed form (Quilez, "Better fog"): each end's density in one exponent, so
/// that looking far down onto fog from above never multiplies by an infinity, and a series where the ends nearly agree.
/// The density is held under e^60 of its base's, so 1000 km through fog of 1 per metre stays finite in 32 bits.
float fogDepth(float4 f, float3 eye, float3 dir, float length) {
    float h = (eye.y - f.y) / f.z;
    float x = length * dir.y / f.z;
    float near = exp(-max(h, -60));
    float mean = abs(x) < 0.1 ? near * (1 - x * (1.0 / 2 - x * (1.0 / 6 - x * (1.0 / 24 - x / 120)))) : (near - exp(-max(h + x, -60))) / x;
    return f.x * length * mean;
}

/// The sun's angular radius, as the reference implementation's.
static const float SUN_RADIUS = 0.004675;

/// `x` in [0, 1] as a texture coordinate across `n` texels, from the first texel's centre to the last's, so a
/// table's ends are sampled exactly. The reference's `fromUnitToSubUvs`, corrected to land on the centres.
float toTexels(float x, float n) {
    return (0.5 + x * (n - 1)) / n;
}

float fromTexels(float u, float n) {
    return (u * n - 0.5) / (n - 1);
}

struct Medium {
    float3 rayleigh; // scattering
    float mie; // scattering
    float3 scattering;
    float3 extinction;
};

/// The high haze's standard deviation in height, km; `Atmosphere.high_haze_depth`.
static const float HIGH_HAZE_DEPTH = 4;

/// The air `height` km above the ground. Same as `Atmosphere.extinction` in src/render/environment.zig.
Medium medium(Air a, float height) {
    float fall = height / a.rayleigh_scale_height;
    if (a.rayleigh_scattering.a != 1) fall = pow(max(fall, 0), a.rayleigh_scattering.a);
    float rayleigh = exp(-fall);
    float mie = exp(-height / a.mie_scale_height);
    float ozone = max(0, 1 - abs(height - a.ozone_center) / a.ozone_half_width);
    Medium m;
    m.rayleigh = a.rayleigh_scattering.rgb * rayleigh;
    float high = (height - a.high_haze_height) / HIGH_HAZE_DEPTH;
    m.mie = a.mie_scattering * mie + a.high_haze * exp(-0.5 * high * high);
    m.scattering = m.rayleigh + m.mie;
    m.extinction = m.scattering + a.mie_absorption * mie + a.ozone_absorption.rgb * ozone;
    return m;
}

/// `c` is the cosine between the direction towards the light and the direction looked along: 1 looking at it.
float rayleighPhase(float c) {
    return 3 / (16 * PI) * (1 + c * c);
}

/// Cornette and Shanks, as the reference implementation's Mie phase function.
float miePhase(float g, float c) {
    float k = 3 / (8 * PI) * (1 - g * g) / (2 + g * g);
    return k * (1 + c * c) / pow(1 + g * g - 2 * g * c, 1.5);
}

/// Distance from radius `r` along a direction of cosine `mu` with straight up to the sphere of radius `radius`,
/// for a sphere around the point (the top of the atmosphere seen from inside it).
float distanceOut(float r, float mu, float radius) {
    return -r * mu + sqrt(max(0, (radius - r) * (radius + r) + r * r * mu * mu));
}

/// Where a ray from radius `r` along cosine `mu` crosses the sphere of radius `radius` from outside it: how far to where it
/// goes in and to where it comes out. Both 0 where it misses.
float2 across(float r, float mu, float radius) {
    float square = (radius - r) * (radius + r) + r * r * mu * mu;
    if (mu >= 0 || square <= 0) return 0;
    float half = sqrt(square);
    return float2(-r * mu - half, -r * mu + half);
}

/// The sine of how far the horizon lies below level, seen from radius `r`: rays with a cosine with straight up
/// below its negative meet the ground.
float horizonDip(float ground, float r) {
    return sqrt(max(0, (r - ground) * (r + ground))) / r;
}

/// Distance from radius `r` along cosine `mu` to the ground, for a ray that meets it.
float distanceToGround(float ground, float r, float mu) {
    return -r * mu - sqrt(max(0, (ground - r) * (ground + r) + r * r * mu * mu));
}

/// Bruneton's parameterisation of the transmittance table, as the reference's `LutTransmittanceParamsToUv`.
float2 transmittanceUv(float ground, float top, float r, float mu) {
    float h = sqrt((top - ground) * (top + ground));
    float rho = sqrt(max(0, (r - ground) * (r + ground)));
    float d_min = top - r;
    float d_max = rho + h;
    float x_mu = (distanceOut(r, mu, top) - d_min) / (d_max - d_min);
    return float2(toTexels(saturate(x_mu), TRANSMITTANCE_SIZE.x), toTexels(saturate(rho / h), TRANSMITTANCE_SIZE.y));
}

/// The inverse of `transmittanceUv`: the radius and cosine a texel holds.
float2 transmittanceParams(float ground, float top, float2 uv) {
    float h = sqrt((top - ground) * (top + ground));
    float rho = h * fromTexels(uv.y, TRANSMITTANCE_SIZE.y);
    float r = sqrt(rho * rho + ground * ground);
    float d_min = top - r;
    float d_max = rho + h;
    float d = d_min + fromTexels(uv.x, TRANSMITTANCE_SIZE.x) * (d_max - d_min);
    float mu = d == 0 ? 1 : (h * h - rho * rho - d * d) / (2 * r * d);
    return float2(r, clamp(mu, -1, 1));
}

/// The share of sunlight reaching radius `r` from a sun of cosine `mu` with straight up; zero once the ground hides it.
float3 transmittanceToSun(Texture2D<float4> table, SamplerState s, float ground, float top, float r, float mu) {
    if (mu < -horizonDip(ground, r)) return 0;
    return table.SampleLevel(s, transmittanceUv(ground, top, r, mu), 0).rgb;
}

float2 multiscatteringUv(Air a, float r, float mu_sun) {
    float h = saturate((r - a.ground_radius) / (a.top_radius - a.ground_radius));
    return float2(toTexels(saturate(mu_sun * 0.5 + 0.5), MULTISCATTERING_SIZE), toTexels(h, MULTISCATTERING_SIZE));
}

/// The dome table's coordinates: across, the sun's cosine with straight up, packed about level, where dusk falls within a few
/// degrees; down, the height, packed towards the ground.
float2 domeUv(Air a, float r, float mu_sun) {
    float h = saturate((r - a.ground_radius) / (a.top_radius - a.ground_radius));
    return float2(toTexels(0.5 + 0.5 * sign(mu_sun) * sqrt(saturate(abs(mu_sun))), DOME_SIZE), toTexels(sqrt(h), DOME_SIZE));
}

/// The sky-view table's coordinates for a ray from radius `r` of cosine `mu` with straight up, whose azimuth
/// from the sun's has cosine `cos_azimuth`. Its upper half holds the sky, its lower half the rays that meet the
/// ground, each with rows packed towards the horizon (the reference's `SkyViewLutParamsToUv`, non-linear).
float2 skyViewUv(float ground, float r, float mu, float cos_azimuth) {
    float dip = horizonDip(ground, r);
    float beta = acos(dip); // between straight down and the horizon
    float horizon = PI - beta; // the horizon's angle from straight up
    float zenith = acos(clamp(mu, -1, 1));
    float v = mu >= -dip ? (1 - sqrt(saturate(1 - zenith / horizon))) * 0.5 : sqrt(saturate((zenith - horizon) / beta)) * 0.5 + 0.5;
    float u = sqrt(saturate(0.5 - 0.5 * cos_azimuth));
    return float2(toTexels(u, SKY_VIEW_SIZE.x), toTexels(v, SKY_VIEW_SIZE.y));
}

/// The inverse of `skyViewUv`: the cosines with straight up and with the sun's azimuth a texel holds, and
/// whether its ray meets the ground.
float2 skyViewParams(float ground, float r, float2 uv, out bool meets_ground) {
    float dip = horizonDip(ground, r);
    float beta = acos(dip);
    float horizon = PI - beta;
    float2 x = float2(fromTexels(uv.x, SKY_VIEW_SIZE.x), fromTexels(uv.y, SKY_VIEW_SIZE.y));
    meets_ground = x.y >= 0.5;
    float c = abs(1 - 2 * x.y);
    float mu = meets_ground ? cos(horizon + beta * c * c) : cos(horizon * (1 - c * c));
    return float2(mu, 1 - 2 * x.x * x.x);
}

/// The sun's direction across the ground, unit; any when it stands straight up.
float2 sunAzimuth(float3 sun) {
    float l = length(sun.xz);
    return l > 1e-6 ? sun.xz / l : float2(1, 0);
}

/// The irradiance table's coordinates for a surface facing `n` (unit): its angle from the sun's azimuth, 0 to pi,
/// across, since the sky is the same either side of the sun; its angle from straight up down. Texels sit on
/// both poles and both ends, so the table has no seam.
float2 irradianceUv(float3 n, float2 sun_azimuth) {
    float l = length(n.xz);
    float c = l > 1e-6 ? dot(n.xz / l, sun_azimuth) : 1;
    float2 x = acos(clamp(float2(c, n.y), -1, 1)) / PI;
    return float2(toTexels(x.x, IRRADIANCE_SIZE), toTexels(x.y, IRRADIANCE_SIZE));
}

/// The share of the sun, towards `sun`, that the moon leaves free `off` km from the camera, `more` km farther from the axis of its shadow
/// `eclipse` than that is: 0 within the shadow, all of it 3500 km beyond, as one disc draws off another as wide.
float moonless(float4 eclipse, float3 off, float3 sun, float more) {
    if (eclipse.x <= 0) return 1;
    off -= float3(eclipse.y, 0, eclipse.z);
    off -= dot(off, sun) * sun;
    float x = saturate((sqrt(dot(off, off) + more * more) - eclipse.x) / 3500);
    return 1 - 2 / PI * (acos(x) - x * sqrt(1 - x * x));
}

struct Scattering {
    float3 light; // in-scattered towards the origin, per unit of sun illuminance outside the atmosphere
    float3 transmittance; // from the origin to the ray's end
    float3 multiple; // the reference's `MultiScatAs1`: light scattered as if the light around were 1
};

/// The reference's `IntegrateScatteredLuminance`: single scattering of sunlight along `t_max` km of the ray from
/// `origin` along `dir`, in `samples` steps (spread as the square of the distance if `squared`), each integrated
/// analytically over its step (Hillaire 2015), plus multiple scattering from `multiscattering` if `use_multiple`.
/// `phases` picks the Rayleigh and Mie phase functions over an isotropic one. If `ground` the ray ends on the
/// ground, which reflects the sun by its albedo. `lit` is the share of the sun that reaches the ray past whatever shades it:
/// air in shadow keeps what the air around it sends, which is blue.
/// Deviation from the reference: the steps cover the whole ray; its fixed-count path leaves out the last 0.7 of a step.
Scattering integrate(Air a, Texture2D<float4> transmittance, Texture2D<float4> multiscattering, SamplerState s, float3 origin, float3 dir,
                     float t_max, uint samples, bool squared, bool phases, bool use_multiple, bool ground, float lit = 1) {
    float3 sun = a.sun_direction.xyz;
    float c = dot(sun, dir);
    float mie_phase = miePhase(a.mie_anisotropy, c);
    float rayleigh_phase = rayleighPhase(c);
    Scattering o;
    o.light = 0;
    o.transmittance = 1;
    o.multiple = 0;
    float t0 = 0;
    for (uint i = 0; i < samples; i++) {
        float x = float(i + 1) / samples;
        float t1 = t_max * (squared ? x * x : x);
        float dt = t1 - t0;
        float3 p = origin + (t0 + 0.5 * dt) * dir;
        t0 = t1;
        float r = length(p);
        Medium m = medium(a, r - a.ground_radius);
        float mu_sun = dot(sun, p) / r;
        float3 sunlight = transmittanceToSun(transmittance, s, a.ground_radius, a.top_radius, r, mu_sun);
        float3 phase_scattering = phases ? m.rayleigh * rayleigh_phase + m.mie * mie_phase : m.scattering / (4 * PI);
        float3 multiple = use_multiple ? multiscattering.SampleLevel(s, multiscatteringUv(a, r, mu_sun), 0).rgb : 0;
        // shortcut: what is scattered into the shadow comes from about a third of its radius beyond it; a table of its own when one flies through its edge.
        if (use_multiple) {
            float3 off = p - float3(0, a.camera_radius, 0);
            sunlight *= moonless(a.eclipse, off, sun, 0);
            multiple *= moonless(a.eclipse, off, sun, 1.3 * a.eclipse.x);
        }
        float3 step = exp(-m.extinction * dt);
        // The step's own transmittance, integrated over it.
        float3 through = (1 - step) / max(m.extinction, 1e-9);
        o.light += o.transmittance * (sunlight * lit * phase_scattering + multiple * m.scattering) * through;
        o.multiple += o.transmittance * m.scattering * through;
        o.transmittance *= step;
    }
    if (ground) {
        float3 p = origin + t_max * dir;
        float r = length(p);
        float mu_sun = dot(sun, p) / r;
        o.light += (use_multiple ? moonless(a.eclipse, p - float3(0, a.camera_radius, 0), sun, 0) : 1) * transmittanceToSun(transmittance, s, a.ground_radius, a.top_radius, r, mu_sun) * o.transmittance * saturate(mu_sun) * a.ground_albedo.rgb / PI;
    }
    return o;
}
