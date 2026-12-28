// Self-test of the specular term: a white furnace. For 16 roughnesses and 16 view angles, integrates the GGX
// lobe of shaders/lighting.slang, with Fresnel 1, over the hemisphere by importance sampling the half vector.
// No light is lost to a surface that absorbs nothing, so each integral must stay at or under 1.
// The same for the lobe of a brushed surface, and how far that is from the first where it is not brushed.
import shared;
import lighting;

/// [roughness * 16 + view angle], then BRUSHED [roughness * 32 + seen along v * 16 + view angle], then what differs at both
/// of those roughnesses.
RWStructuredBuffer<float> albedo;

static const uint SAMPLES = 4096;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= 256) {
        if (id.x < 322) albedo[id.x] = id.x < 320 ? brushedAlbedo(id.x - 256) : unbrushed(id.x - 320);
        return;
    }
    float roughness = max(float(id.x / 16 + 1) / 16, MIN_ROUGHNESS);
    float n_dot_v = (float(id.x % 16) + 0.5) / 16;
    float alpha = roughness * roughness;
    float3 v = float3(sqrt(1 - n_dot_v * n_dot_v), 0, n_dot_v);
    float sum = 0;
    for (uint i = 0; i < SAMPLES; i++) {
        // Hammersley points, mapped to half vectors distributed as D(h) (h.n).
        float u = (float(i) + 0.5) / SAMPLES;
        float phi = float(reversebits(i)) * 2.3283064365386963e-10 * 2 * PI;
        float cos_theta = sqrt((1 - u) / (1 + (alpha * alpha - 1) * u));
        float sin_theta = sqrt(1 - cos_theta * cos_theta);
        float3 h = float3(sin_theta * cos(phi), sin_theta * sin(phi), cos_theta);
        float3 l = 2 * dot(v, h) * h - v;
        if (l.z <= 0) continue;
        float v_dot_h = dot(v, h);
        // The sampled light direction's density, written out apart from distributionGGX on purpose.
        float a2 = alpha * alpha;
        float d = cos_theta * cos_theta * (a2 - 1) + 1;
        float pdf = a2 / (PI * d * d) * cos_theta / (4 * v_dot_h);
        sum += distributionGGX(cos_theta, alpha) * visibilitySmithGGX(n_dot_v, l.z, alpha) * l.z / pdf;
    }
    albedo[id.x] = sum / SAMPLES;
}

static const float2 BRUSHED = float2(0.2, 0.6); // the roughnesses

float brushedAlbedo(uint k) {
    float roughness = BRUSHED[k / 32];
    float2 alpha = brushedAlpha(roughness * roughness, 0.8);
    float n_dot_v = (float(k % 16) + 0.5) / 16;
    float side = sqrt(1 - n_dot_v * n_dot_v);
    float3 v = (k / 16) % 2 == 0 ? float3(side, 0, n_dot_v) : float3(0, side, n_dot_v);
    float sum = 0;
    for (uint i = 0; i < SAMPLES; i++) {
        float u = (float(i) + 0.5) / SAMPLES;
        float phi = float(reversebits(i)) * 2.3283064365386963e-10 * 2 * PI;
        // Slopes of the round lobe, drawn out by the two widths.
        float slope = sqrt(u / (1 - u));
        float2 at = slope * float2(cos(phi), sin(phi));
        float3 h = normalize(float3(at * alpha, 1));
        float3 l = 2 * dot(v, h) * h - v;
        if (l.z <= 0) continue;
        float c2 = h.z * h.z;
        float pdf = 1 / (PI * alpha.x * alpha.y * c2 * c2 * (1 + slope * slope) * (1 + slope * slope)) * h.z / (4 * dot(v, h));
        sum += distributionGGX(h, alpha) * visibilitySmithGGX(v, l, alpha) * l.z / pdf;
    }
    return sum / SAMPLES;
}

/// The most that distribution and visibility with two widths are off the round ones where those are one, as a share.
float unbrushed(uint k) {
    float a = BRUSHED[k] * BRUSHED[k];
    float2 alpha = brushedAlpha(a, 0);
    float most = 0;
    for (uint i = 0; i < SAMPLES; i++) {
        float z = (float(i) + 0.5) / SAMPLES;
        float phi = float(reversebits(i)) * 2.3283064365386963e-10 * 2 * PI;
        float3 h = float3(sqrt(1 - z * z) * float2(cos(phi), sin(phi)), z);
        float3 l = float3(sqrt(1 - z * z) * float2(sin(phi), cos(phi)), z);
        float3 v = float3(0.6, 0, 0.8);
        most = max(most, abs(distributionGGX(h, alpha) / distributionGGX(h.z, a) - 1));
        most = max(most, abs(visibilitySmithGGX(v, l, alpha) / visibilitySmithGGX(v.z, l.z, a) - 1));
    }
    return most;
}
