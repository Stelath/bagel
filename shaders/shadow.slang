// The sun's shadows as shading reads them (src/render/shadow.zig draws them; the globals are sky.slang's): the
// first cascade whose square holds the point, filtered by 8 compare lookups on a disc turned per pixel, then the
// terrain's shadow heights. Biases: the point moves along its geometric normal turned to the sun, one texel where it
// faces the sun and three where it is edge-on (slope-scaled: at one texel everywhere, a wall at 68 degrees to the
// noon sun lost 3% of its light to its own depth across the disc), and one texel nearer the sun in depth.
import shared;
import sky;

/// Mirrored by `shadow.cascade_count`; the terrain's layer follows the cascades'.
static const uint CASCADES = 4;
static const uint TAPS = 8;
/// The disc's radius, in texels.
static const float RADIUS = 1.5;
/// Texels a point keeps from its cascade's edge, for the disc, the lookups' own texel and the offsets; mirrored
/// by `shadow.edge_texels`.
static const float EDGE = 7;

/// Interleaved gradient noise (Jimenez 2014): a value in [0, 1) per pixel, which neighbours spread evenly.
float gradientNoise(float2 pixel) {
    return frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715))));
}

/// Precomputed Vogel spiral offsets for 8 taps (`sqrt((i + 0.5) / 8) * RADIUS * (cos, sin)(i * 2.39996323)`), rotated
/// per pixel by one `sincos(angle)` instead of 8 `sin`/`cos`/`sqrt` calls.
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

/// `sunVisibility` when the caller already projected `position` through `sky.view_proj` to `screen_uv`.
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
        if (any(abs(p.xy) > 1 - 2 * EDGE * c.z)) continue;
        float2 uv = p.xy * float2(0.5, -0.5) + 0.5;
        float reference = p.z + c.x / c.y;
        float sum = 0;
        [unroll] for (uint i = 0; i < TAPS; i++) {
            float2 d = VOGEL[i];
            float2 at = uv + c.z * float2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
            sum += shadow_maps.SampleCmpLevelZero(shadow_compare, float3(at, float(k)), reference);
        }
        visible = sum / TAPS;
        cascade = k;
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
    return visible;
}

/// The sun's visibility at `position`, 0 to 1, and the cascade read (CASCADES for none); `geo` is the unit
/// geometric normal, either way round.
float sunVisibility(float3 position, float3 geo, out uint cascade) {
    float4 s = mul(sky.view_proj, float4(position, 1));
    float2 screen_uv = s.xy / s.w * float2(0.5, -0.5) + 0.5;
    return sunVisibilityUv(position, geo, screen_uv, cascade);
}

/// A colour per cascade, white for none, for the debugging tint.
float3 cascadeTint(uint k) {
    static const float3 tints[CASCADES + 1] = { float3(1, 0.35, 0.35), float3(0.35, 1, 0.35), float3(0.4, 0.55, 1), float3(1, 1, 0.3), float3(1, 1, 1) };
    return shadow.tint != 0 ? tints[min(k, CASCADES)] : 1;
}

// Fraction of the sightline in shadow, stratified along the ray.
float shadowedAir(float3 dir, float reach, float jitter, int taps) {
    float occluded = 0;
    [loop] for (int i = 0; i < taps; ++i) {
        float3 p = sky.eye.xyz + dir * ((i + jitter) * reach / taps);
        for (uint k = 0; k < shadow.count; ++k) {
            float3 q = mul(shadow.proj[k], float4(p,1)).xyz;
            if (any(abs(q.xy) >= 0.995) || q.z < 0 || q.z > 1) continue;
            float2 suv = q.xy * float2(0.5,-0.5) + 0.5;
            occluded += 1 - shadow_maps.SampleCmpLevelZero(shadow_compare, float3(suv, float(k)), q.z);
            break;
        }
    }
    return occluded / taps;
}
