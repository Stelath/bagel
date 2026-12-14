// Self-test of the specular term: a white furnace. For 16 roughnesses and 16 view angles, integrates the GGX
// lobe of shaders/lighting.slang, with Fresnel 1, over the hemisphere by importance sampling the half vector.
// No light is lost to a surface that absorbs nothing, so each integral must stay at or under 1.
import shared;
import lighting;

RWStructuredBuffer<float> albedo; // [roughness * 16 + view angle]

static const uint SAMPLES = 4096;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= 256) return;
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
