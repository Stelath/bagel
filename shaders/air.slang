// Hillaire 2020, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique", after its reference
// implementation (github.com/sebh/UnrealEngineSkyAtmosphere, RenderSkyCommon.hlsl and RenderSkyRayMarching.hlsl).
import shared;
import extras;

struct Air {
    float4 rayleigh_scattering;
    float4 ozone_absorption;
    float4 ground_albedo;
    float4 sun_direction;
    float4 ray_x;
    float4 ray_y;
    float4 ray_z;
    float mie_scattering;
    float mie_absorption;
    float rayleigh_scale_height;
    float mie_scale_height;
    float mie_anisotropy;
    float ozone_center;
    float ozone_half_width;
    float ground_radius;
    float top_radius;
    float camera_radius;
    float high_haze;
    float high_haze_height;
    float4 cloud_base;
    float4 cloud;
    float4 eclipse;
};

static const uint2 TRANSMITTANCE_SIZE = uint2(256, 64);
static const uint MULTISCATTERING_SIZE = 32;
static const uint2 SKY_VIEW_SIZE = uint2(192, 108);
static const uint IRRADIANCE_SIZE = 32;
static const uint DOME_SIZE = 32;
static const uint HAZE_SIZE = 32;
static const uint HAZE_LAYERS = 32;
static const float HAZE_KM = 32;
static const uint HAZE_ROW = 8;
static const uint2 HAZE_ATLAS = uint2(HAZE_ROW, HAZE_LAYERS / HAZE_ROW) * HAZE_SIZE;
static const uint HAZE_TOP = SKY_VIEW_SIZE.y + IRRADIANCE_SIZE;
static const uint CLOUD_ROW = HAZE_TOP + HAZE_ATLAS.y;
static const uint CLOUD_TEXELS = 254;
static const uint VEIL_ROW = 2 * CLOUD_ROW;
static const uint2 VEIL_MAP = uint2(256, 384);
static const uint GLOW_ROW = VEIL_ROW + VEIL_MAP.y + 8;
static const uint2 GLOW_MAP = uint2(64, 128);
static const uint2 SKY_SIZE = uint2(max(SKY_VIEW_SIZE.x, HAZE_ATLAS.x), (PLUMES ? 4 : 2) * CLOUD_ROW);

float2 hazeUv(float2 uv, uint k) {
    float2 corner = float2(k % HAZE_ROW, k / HAZE_ROW) * HAZE_SIZE + float2(0, HAZE_TOP);
    return (corner + clamp(uv * HAZE_SIZE, 0.5, HAZE_SIZE - 0.5)) / float2(SKY_SIZE);
}

/// In closed form (Quilez, "Better fog").
float fogDepth(float4 f, float3 eye, float3 dir, float length) {
    float h = (eye.y - f.y) / f.z;
    float x = length * dir.y / f.z;
    float near = exp(-max(h, -60));
    float mean = abs(x) < 0.1 ? near * (1 - x * (1.0 / 2 - x * (1.0 / 6 - x * (1.0 / 24 - x / 120)))) : (near - exp(-max(h + x, -60))) / x;
    return f.x * length * mean;
}

static const float SUN_RADIUS = 0.004675;

float toTexels(float x, float n) {
    return (0.5 + x * (n - 1)) / n;
}

float fromTexels(float u, float n) {
    return (u * n - 0.5) / (n - 1);
}

struct Medium {
    float3 rayleigh;
    float mie;
    float3 scattering;
    float3 extinction;
};

static const float HIGH_HAZE_DEPTH = 4;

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

float rayleighPhase(float c) {
    return 3 / (16 * PI) * (1 + c * c);
}

/// Cornette and Shanks, as the reference implementation's Mie phase function.
float miePhase(float g, float c) {
    float k = 3 / (8 * PI) * (1 - g * g) / (2 + g * g);
    return k * (1 + c * c) / pow(1 + g * g - 2 * g * c, 1.5);
}

float distanceOut(float r, float mu, float radius) {
    return -r * mu + sqrt(max(0, (radius - r) * (radius + r) + r * r * mu * mu));
}

float2 across(float r, float mu, float radius) {
    float square = (radius - r) * (radius + r) + r * r * mu * mu;
    if (mu >= 0 || square <= 0) return 0;
    float half = sqrt(square);
    return float2(-r * mu - half, -r * mu + half);
}

float horizonDip(float ground, float r) {
    return sqrt(max(0, (r - ground) * (r + ground))) / r;
}

float distanceToGround(float ground, float r, float mu) {
    return -r * mu - sqrt(max(0, (ground - r) * (ground + r) + r * r * mu * mu));
}

float2 transmittanceUv(float ground, float top, float r, float mu) {
    float h = sqrt((top - ground) * (top + ground));
    float rho = sqrt(max(0, (r - ground) * (r + ground)));
    float d_min = top - r;
    float d_max = rho + h;
    float x_mu = (distanceOut(r, mu, top) - d_min) / (d_max - d_min);
    return float2(toTexels(saturate(x_mu), TRANSMITTANCE_SIZE.x), toTexels(saturate(rho / h), TRANSMITTANCE_SIZE.y));
}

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

float3 transmittanceToSun(Texture2D<float4> table, SamplerState s, float ground, float top, float r, float mu) {
    if (mu < -horizonDip(ground, r)) return 0;
    return table.SampleLevel(s, transmittanceUv(ground, top, r, mu), 0).rgb;
}

float2 multiscatteringUv(Air a, float r, float mu_sun) {
    float h = saturate((r - a.ground_radius) / (a.top_radius - a.ground_radius));
    return float2(toTexels(saturate(mu_sun * 0.5 + 0.5), MULTISCATTERING_SIZE), toTexels(h, MULTISCATTERING_SIZE));
}

float2 domeUv(Air a, float r, float mu_sun) {
    float h = saturate((r - a.ground_radius) / (a.top_radius - a.ground_radius));
    return float2(toTexels(0.5 + 0.5 * sign(mu_sun) * sqrt(saturate(abs(mu_sun))), DOME_SIZE), toTexels(sqrt(h), DOME_SIZE));
}

/// The reference's `SkyViewLutParamsToUv`, non-linear.
float2 skyViewUv(float ground, float r, float mu, float cos_azimuth) {
    float dip = horizonDip(ground, r);
    float beta = acos(dip);
    float horizon = PI - beta;
    float zenith = acos(clamp(mu, -1, 1));
    float v = mu >= -dip ? (1 - sqrt(saturate(1 - zenith / horizon))) * 0.5 : sqrt(saturate((zenith - horizon) / beta)) * 0.5 + 0.5;
    float u = sqrt(saturate(0.5 - 0.5 * cos_azimuth));
    return float2(toTexels(u, SKY_VIEW_SIZE.x), toTexels(v, SKY_VIEW_SIZE.y));
}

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

float2 sunAzimuth(float3 sun) {
    float l = length(sun.xz);
    return l > 1e-6 ? sun.xz / l : float2(1, 0);
}

float2 irradianceUv(float3 n, float2 sun_azimuth) {
    float l = length(n.xz);
    float c = l > 1e-6 ? dot(n.xz / l, sun_azimuth) : 1;
    float2 x = acos(clamp(float2(c, n.y), -1, 1)) / PI;
    return float2(toTexels(x.x, IRRADIANCE_SIZE), toTexels(x.y, IRRADIANCE_SIZE));
}

float moonless(float4 eclipse, float3 off, float3 sun, float more) {
    if (eclipse.x <= 0) return 1;
    off -= float3(eclipse.y, 0, eclipse.z);
    off -= dot(off, sun) * sun;
    float x = saturate((sqrt(dot(off, off) + more * more) - eclipse.x) / 3500);
    return 1 - 2 / PI * (acos(x) - x * sqrt(1 - x * x));
}

struct Scattering {
    float3 light;
    float3 transmittance;
    float3 multiple;
};

/// The reference's `IntegrateScatteredLuminance`, integrated analytically over each step (Hillaire 2015). Its fixed-count
/// path leaves out the last 0.7 of a step.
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
        if (use_multiple) {
            float3 off = p - float3(0, a.camera_radius, 0);
            sunlight *= moonless(a.eclipse, off, sun, 0);
            multiple *= moonless(a.eclipse, off, sun, 1.3 * a.eclipse.x);
        }
        float3 step = exp(-m.extinction * dt);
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
