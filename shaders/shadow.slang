import shared;
import extras;
import sky;
import air;

static const uint CASCADES = 4;
static const uint TAPS = 8;
static const float RADIUS = 1.5;
static const float SOFT_REACH = 8;
static const float EDGE = 7;

/// Interleaved gradient noise (Jimenez 2014).
float gradientNoise(float2 pixel) {
    return frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715))));
}

static const float2 VOGEL[TAPS] = {
    float2(0.37500000, 0.00000000),
    float2(-0.47926384, 0.43885016),
    float2(0.07253437, -0.83539075),
    float2(0.61942279, 0.77341366),
    float2(-1.12437284, -0.05981928),
    float2(0.95575368, -0.79311264),
    float2(-0.22026528, 1.33500195),
    float2(-0.77939326, -1.22449720),
};

static bool still_traced = false;

float within(uint k) {
    return 1 - 2 * (shadow.soft != 0 ? EDGE + SOFT_REACH : EDGE) * shadow.cascade[k].z;
}

Wind windThen(float3 p) {
    for (uint k = 0; k < shadow.count; k++) if (all(abs(mul(shadow.proj[k], float4(p, 1)).xy) <= within(k))) return shadow.winds[k];
    return (Wind)0;
}

static bool veils = true;

float throughVeil(float3 p) {
    if (shadow.veiled == 0 || !veils) return 1;
    float3 at = float3(dot(shadow.veil[0], float4(p, 1)), dot(shadow.veil[1], float4(p, 1)), dot(shadow.veil[2], float4(p, 1)));
    if (any(at.xy < 0) || any(at.xy > 1)) return 1;
    float4 t = sky_tables.SampleLevel(sky_sampler, (float2(0, VEIL_ROW) + clamp(at.xy * float2(VEIL_MAP), 0.5, float2(VEIL_MAP) - 0.5)) / float2(SKY_SIZE), 0);
    if (t.x < 0.002) return 1;
    return exp(-t.x * saturate(0.5 + (t.y / t.x - at.z) / max(3.46 * t.z / t.x, 0.002)));
}

float4 fromVeil(float3 p) {
    if (shadow.veiled == 0) return float4(0, 0, 0, 1);
    float2 at = (p.xz - shadow.glow.xy) * shadow.glow.zw;
    float2 rim = saturate(8 * min(at, 1 - at));
    float4 t = sky_tables.SampleLevel(sky_sampler, (float2(0, GLOW_ROW) + clamp(at * float2(GLOW_MAP), 0.5, float2(GLOW_MAP) - 0.5)) / float2(SKY_SIZE), 0);
    return lerp(float4(0, 0, 0, 1), float4(t.rgb, 1 - t.a), rim.x * rim.y);
}

float sunVisibilityUv(float3 position, float3 geo, float2 screen_uv, out uint cascade) {
    cascade = CASCADES;
    float3 l = sky.sun_direction.xyz;
    float3 n = dot(geo, l) < 0 ? -geo : geo;
    float n_dot_l = dot(n, l);
    float offset = 1 + 2 * sqrt(saturate(1 - n_dot_l * n_dot_l));
    float angle = 2 * PI * gradientNoise(floor(screen_uv * shadow.screen) + 5.588238 * float(shadow.frame & 63));
    float sa, ca;
    sincos(angle, sa, ca);
    float visible = 1;
    for (uint k = 0; k < shadow.count; k++) {
        float4 c = shadow.cascade[k];
        float4 p = mul(shadow.proj[k], float4(position + n * c.x * offset, 1));
        if (any(abs(p.xy) > within(k))) continue;
        float2 uv = p.xy * float2(0.5, -0.5) + 0.5;
        float reference = p.z + c.x / c.y;
        cascade = k;
        float wide = 1;
        float2 slope = 0;
        if (shadow.soft != 0) {
            slope = c.x / (c.y * max(abs(n_dot_l), 0.2)) * float2(-dot(n, normalize(shadow.proj[k][0].xyz)), dot(n, normalize(shadow.proj[k][1].xyz)));
            float above = 0, met = 0;
            [unroll] for (uint i = 0; i < TAPS; i++) {
                float2 d = VOGEL[i] * (SOFT_REACH / RADIUS);
                d = float2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
                float there = shadow_maps.Load(int4(int2(uv / c.z + d), int(k), 0));
                float off = there - reference - dot(slope, d);
                if (off <= 0 || (still_traced && (asuint(there) & 1) == 0)) continue;
                above += off;
                met++;
            }
            if (met == 0) break;
            wide = clamp(above / met * c.y * SUN_RADIUS * shadow.soft / c.x, 1, SOFT_REACH) / RADIUS;
        }
        float sum = 0;
        [unroll] for (uint i = 0; i < TAPS; i++) {
            float2 d = VOGEL[i] * wide;
            d = float2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
            sum += shadow_maps.SampleCmpLevelZero(shadow_compare, float3(uv + c.z * d, float(k)), reference + dot(slope, d));
        }
        visible = sum / TAPS;
        break;
    }
    if (shadow.terrain != 0) {
        float3 p = position + n * shadow.ground.z;
        float2 uv = (p.xz - shadow.ground.xy) / (shadow.ground.z * shadow.ground.w);
        float reference = (p.y + shadow.ground_depth.z - shadow.ground_depth.x) * shadow.ground_depth.y;
        visible = min(visible, shadow_maps.SampleCmpLevelZero(shadow_compare, float3(uv, float(CASCADES)), reference));
    }
#if defined(WEATHER) && !defined(MEAN_CLOUDS)
    visible *= cloudShadow(position);
#endif
    if (PLUMES) visible *= throughVeil(position);
    return visible;
}

float sunVisibility(float3 position, float3 geo, out uint cascade) {
    float4 s = projected(sky.view_proj, sky.eye.xyz, position);
    float2 screen_uv = s.xy / s.w * float2(0.5, -0.5) + 0.5;
    return sunVisibilityUv(position, geo, screen_uv, cascade);
}

float2 nearShadow(float2 px) {
    if (shadow.near == 0) return 1;
    float v = shadow_maps.Load(int4(int2(px) / int(shadow.near), CASCADES + 1, 0));
    if (shadow.contact == 2) {
        int2 part = int2(px) % int(shadow.near) * 2 / int(shadow.near);
        uint seen = uint(v * 16777216) >> (6 * (2 * part.y + part.x)) & 63;
        if (seen == 63) return 1;
        still_traced = true;
        return float2(seen / 62.0, 1);
    }
    if (shadow.folds == 0) return float2(v, 1);
    uint both = uint(round(v * 65535));
    return float2(shadow.contact != 0 ? both >> 8 : 255, both & 255) / 255;
}

static const uint SHOW_CASCADES = 1;
static const uint SHOW_COLOUR = 3;
static const uint SHOW_NORMALS = 4;
static const uint SHOW_ROUGHNESS = 5;
static const uint SHOW_DEPTH = 6;
static const uint SHOW_CLAY = 7;
static const uint SHOW_DIRECT = 8;
static const uint SHOW_INDIRECT = 9;

float3 cascadeTint(uint k) {
    static const float3 tints[CASCADES + 1] = { float3(1, 0.35, 0.35), float3(0.35, 1, 0.35), float3(0.4, 0.55, 1), float3(1, 1, 0.3), float3(1, 1, 1) };
    return shadow.show == SHOW_CASCADES ? tints[min(k, CASCADES)] : 1;
}

float sunInAir(float3 p) {
    for (uint k = 0; k < shadow.count; ++k) {
        float3 q = mul(shadow.proj[k], float4(p,1)).xyz;
        if (any(abs(q.xy) >= 0.995) || q.z < 0 || q.z > 1) continue;
        float2 suv = q.xy * float2(0.5,-0.5) + 0.5;
        float lit = shadow_maps.SampleCmpLevelZero(shadow_compare, float3(suv, float(k)), q.z);
        return PLUMES ? lit * throughVeil(p) : lit;
    }
    return PLUMES ? throughVeil(p) : 1;
}

float shadowedAir(float3 dir, float reach, float jitter, int taps) {
    float occluded = 0;
    [loop] for (int i = 0; i < taps; ++i) occluded += 1 - sunInAir(sky.eye.xyz + dir * ((i + jitter) * reach / taps));
    return occluded / taps;
}
