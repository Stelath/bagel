// The sun's shadows as shading reads them (src/render/shadow.zig draws them; the globals are sky.slang's): the
// first cascade whose square holds the point, filtered by 8 compare lookups on a disc turned per pixel, then the
// terrain's shadow heights. Biases: the point moves along its geometric normal turned to the sun, one texel where it
// faces the sun and three where it is edge-on (slope-scaled: at one texel everywhere, a wall at 68 degrees to the
// noon sun lost 3% of its light to its own depth across the disc), and one texel nearer the sun in depth. The
// shadows of what gives way to the wind move by moving the lookup: the maps are drawn without wind and kept.
import shared;
import extras;
import sky;
import air;

/// Mirrored by `shadow.cascade_count`; the terrain's layer follows the cascades'.
static const uint CASCADES = 4;
static const uint TAPS = 8;
/// The disc's radius, in texels.
static const float RADIUS = 1.5;
/// Texels from a point within which soft shadows look for what casts one, and the most their edges blur by.
static const float SOFT_REACH = 8;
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

/// The cascades whose shadows the wind moves: in the others it moves none by a texel.
static const uint SWAYING = 2;
/// Cleared for what gives way to the wind itself, lit where it stands without, and for light averaged over time.
static bool shadows_sway = true;

/// Set once rays have found the shadows of what stands still at this pixel (`nearShadow`): the maps then only tell those of what
/// gives way to the wind, and of the ground.
static bool still_traced = false;

/// Near enough a sine of `turn` whole turns, from two parabolas: this runs for every pixel in tree shade.
hfloat4 swing(float4 turn) {
    hfloat4 x = hfloat4(2 * turn - 1);
    return 4 * x * (abs(x) - 1);
}

/// How far the wind moves what hangs at `p`, `h` metres above what it shades; xz, metres. `windOffset`'s bend, boughs and
/// twigs as one field over the world, for a shadow map does not say whose leaf it holds.
float2 shadowSway(float3 p, float h) {
    Wind w = shadow.wind;
    float blow = 0.42 + 0.55 * valueNoise((p.xz - w.drift.xy) / GUST_CELL, GUST_PERIOD);
    float push = 1.1 * blow * blow;
    hfloat4 slow = swing(frac(float4(27, 31, 53, 59) * w.drift.z + float4(dot(p.xz, float2(0.033, -0.025)), dot(p.xz, float2(-0.029, 0.038)), dot(p.xz, float2(0.143, 0.175)), dot(p.xz, float2(-0.191, 0.111)))));
    hfloat2 quick = swing(float4(frac(float2(97, 113) * w.drift.z + float2(dot(p.xz, float2(-0.812, 0.684)), dot(p.xz, float2(0.589, 0.939)))), 0, 0)).xy;
    float x = min(h / GUST_HEIGHT, 2);
    float2 o = (float2(push, 0) + (0.08 + 0.24 * push) * float2(slow.x, 0.7 * slow.y)) * (BEND * x * sqrt(x));
    o += blow * (smoothstep(0, 2, h) * 0.35 * BRANCH * slow.zw + smoothstep(0, 0.6, h) * TWIG * BRANCH * quick);
    return windStrength(w, p) * float2(o.x * w.field.x - o.y * w.field.z, o.x * w.field.z + o.y * w.field.x);
}

/// Moves a lookup at `uv` and `reference` of cascade `k`, for `position` facing `n`, to where the leaves now between it and
/// the sun hang without wind.
void sway(uint k, float3 position, float3 n, inout float2 uv, inout float reference) {
    float4 c = shadow.cascade[k];
    float3 l = sky.sun_direction.xyz;
    float most = 0.1 + 0.5 * shadow.wind.field.y;
    static const int2 looks[5] = { int2(0, 0), int2(-1, -1), int2(1, -1), int2(-1, 1), int2(1, 1) };
    int apart = int(0.6 * most / c.x);
    float above = 0, hanging = 0, standing = 0;
    [unroll] for (uint i = 0; i < 5; i++) {
        int2 at = clamp(int2(uv / c.z) + looks[i] * apart, int2(0), int2(1 / c.z) - 1);
        float d = shadow_maps.Load(int4(at, int(k), 0));
        if (d <= reference) continue;
        if ((asuint(d) & 1) != 0) {
            above += (d - reference) * c.y;
            hanging++;
        } else standing++;
    }
    if (hanging == 0) return;
    above /= hanging;
    // Less by what stands still among them, whose shadow would move too.
    float2 o = shadowSway(position + l * above, above * l.y) * (hanging / (hanging + standing));
    o *= min(1, most / max(length(o), 1e-4));
    float3 moved = float3(o.x, 0, o.y);
    float3 across = moved - l * dot(moved, l);
    uv -= mul(shadow.proj[k], float4(across, 0)).xy * float2(0.5, -0.5);
    // The surface itself is nearer the sun or further there, and must not shade itself.
    reference += (clamp(dot(n, across) / max(dot(n, l), 0.15), -most, most) + length(across)) / c.y;
}

/// Cleared by what lights the cloud itself.
static bool veils = true;

/// The share of the sun that a thick cloud near by lets through to `p`, in it or behind it (shaders/plumeveil.slang).
float throughVeil(float3 p) {
    if (shadow.veiled == 0 || !veils) return 1;
    float3 at = float3(dot(shadow.veil[0], float4(p, 1)), dot(shadow.veil[1], float4(p, 1)), dot(shadow.veil[2], float4(p, 1)));
    if (any(at.xy < 0) || any(at.xy > 1)) return 1;
    float4 t = sky_tables.SampleLevel(sky_sampler, (float2(0, VEIL_ROW) + clamp(at.xy * float2(VEIL_MAP), 0.5, float2(VEIL_MAP) - 0.5)) / float2(SKY_SIZE), 0);
    if (t.x < 0.002) return 1;
    // As if it were spread evenly about its middle, as wide as it is.
    return exp(-t.x * saturate(0.5 + (t.y / t.x - at.z) / max(3.46 * t.z / t.x, 0.002)));
}

/// The light a thick cloud near by sends on level ground at `p`, and in w how much of the sky's it leaves.
/// shortcut: the same for a face turned any way; keep where it comes from once a wall beside one shows it.
float4 fromVeil(float3 p) {
    if (shadow.veiled == 0) return float4(0, 0, 0, 1);
    float2 at = (p.xz - shadow.glow.xy) * shadow.glow.zw;
    float2 rim = saturate(8 * min(at, 1 - at));
    float4 t = sky_tables.SampleLevel(sky_sampler, (float2(0, GLOW_ROW) + clamp(at * float2(GLOW_MAP), 0.5, float2(GLOW_MAP) - 0.5)) / float2(SKY_SIZE), 0);
    return lerp(float4(0, 0, 0, 1), float4(t.rgb, 1 - t.a), rim.x * rim.y);
}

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
        if (any(abs(p.xy) > 1 - 2 * (shadow.soft != 0 ? EDGE + SOFT_REACH : EDGE) * c.z)) continue;
        float2 uv = p.xy * float2(0.5, -0.5) + 0.5;
        float reference = p.z + c.x / c.y;
        if (shadows_sway && k < SWAYING && shadow.wind.field.y > 0) sway(k, position, n, uv, reference);
        cascade = k;
        float wide = 1;
        // How much nearer the sun the surface is a texel on: a wide disc would find it in its own shadow.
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
            wide = clamp(above / met * c.y * SUN_RADIUS / c.x, 1, SOFT_REACH) / RADIUS;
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

/// The sun's visibility at `position`, 0 to 1, and the cascade read (CASCADES for none); `geo` is the unit
/// geometric normal, either way round.
float sunVisibility(float3 position, float3 geo, out uint cascade) {
    float4 s = projected(sky.view_proj, sky.eye.xyz, position);
    float2 screen_uv = s.xy / s.w * float2(0.5, -0.5) + 0.5;
    return sunVisibilityUv(position, geo, screen_uv, cascade);
}

/// The share of the sun (x) and of the bounced light (y) that what stands close by leaves pixel `px`, seen in the depth
/// buffer (shaders/nearshadow.slang), or as rays found it (`fs_sun` in shaders/gi.slang): ask before `sunVisibility`.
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

// Values of `Show` in src/render/shadow.zig. From SHOW_COLOUR on it is a part of the picture, without the air.
static const uint SHOW_CASCADES = 1;
static const uint SHOW_COLOUR = 3;
static const uint SHOW_NORMALS = 4;
static const uint SHOW_ROUGHNESS = 5;
static const uint SHOW_DEPTH = 6;
static const uint SHOW_CLAY = 7;
static const uint SHOW_DIRECT = 8;
static const uint SHOW_INDIRECT = 9;

/// A colour per cascade, white for none, for the debugging tint.
float3 cascadeTint(uint k) {
    static const float3 tints[CASCADES + 1] = { float3(1, 0.35, 0.35), float3(0.35, 1, 0.35), float3(0.4, 0.55, 1), float3(1, 1, 0.3), float3(1, 1, 1) };
    return shadow.show == SHOW_CASCADES ? tints[min(k, CASCADES)] : 1;
}

/// 1 where the sun reaches `p` in the air, past the first cascade that holds it.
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

// Fraction of the sightline in shadow, stratified along the ray.
float shadowedAir(float3 dir, float reach, float jitter, int taps) {
    float occluded = 0;
    [loop] for (int i = 0; i < taps; ++i) occluded += 1 - sunInAir(sky.eye.xyz + dir * ((i + jitter) * reach / taps));
    return occluded / taps;
}
