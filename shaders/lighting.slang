import shared;
import extras;
import sky;
import shadow;

struct Surface {
    float3 position;
    float3 normal;
    float3 base_color;
    float metallic;
    float roughness;
    bool foliage;
    bool veined;
    bool cloth;
    float3 through;
    float3 geo;
    float3 round;
    float bend;
};

static const float MIN_ROUGHNESS = 0.045;

static float3 along_u = 0;

/// OpenPBR 1.1, after Burley 2012.
float2 brushedAlpha(float alpha, float brushed) {
    float along = 1 - brushed;
    return max(alpha * sqrt(2 / (1 + along * along)) * float2(1, along), MIN_ROUGHNESS * MIN_ROUGHNESS);
}

float distributionGGX(float3 h, float2 alpha) {
    float3 to = float3(h.xy / alpha, h.z);
    float d = dot(to, to);
    return 1 / (PI * alpha.x * alpha.y * d * d);
}

float visibilitySmithGGX(float3 v, float3 l, float2 alpha) {
    return 0.5 / (l.z * length(float3(alpha * v.xy, v.z)) + v.z * length(float3(alpha * l.xy, l.z)));
}

float3 fresnelSchlick(float v_dot_h, float3 f0) {
    float f = pow(1 - v_dot_h, 5);
    return f0 + (1 - f0) * f;
}

float3 specularAlbedo(float3 f0, float roughness, float n_dot_v) {
    float4 r = roughness * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
    float a004 = min(r.x * r.x, exp2(-9.28 * n_dot_v)) * r.x + r.y;
    float2 ab = float2(-1.04, 1.04) * a004 + r.zw;
    return saturate(f0 * ab.x + ab.y);
}

struct Shift {
    float2 first;
    float2 second;
    float share;
};

float4 shiftedTexel(Shift shift, uint texture, float4 none, Texture2DArray<float4> c0, Texture2DArray<float4> c1, Texture2DArray<float4> c2,
                    Texture2DArray<float4> c3, SamplerState s, float2 uv, float2 uv_dx, float2 uv_dy) {
    float4 t = materialTexel(texture, none, c0, c1, c2, c3, s, uv + shift.first, uv_dx, uv_dy);
    if (shift.share > 0) t = lerp(t, materialTexel(texture, none, c0, c1, c2, c3, s, uv + shift.second, uv_dx, uv_dy), shift.share);
    return t;
}

interface ITextures {
    static Shift shift(Material m, float3 place);
}

/// The normal map's frame after Schüler 2013, "Normal Mapping Without Precomputed Tangents".
Surface materialSurface<T : ITextures>(Material m, float3 place, out float mask, float3 position, float3 normal, bool back, float2 uv, float2 uv_dx, float2 uv_dy, float3 p_dx, float3 p_dy,
                        Texture2DArray<float4> b0, Texture2DArray<float4> b1, Texture2DArray<float4> b2, Texture2DArray<float4> b3,
                        Texture2DArray<float4> n0, Texture2DArray<float4> n1, Texture2DArray<float4> n2, Texture2DArray<float4> n3,
                        Texture2DArray<float4> r0, Texture2DArray<float4> r1, Texture2DArray<float4> r2, Texture2DArray<float4> r3, SamplerState s) {
    Surface o;
    Shift shift = T.shift(m, place);
    float3 n = normalize(normal) * (back ? -1.0 : 1.0);
    o.round = n;
    o.bend = 0;
    bool veined = isLeaf(m) && m.glow.w > 0;
    float4 under = veined && back ? underOf(m) : float4(1);
    float relief = m.normal_scale * under.w;
    float normalSpread = 0;
    if (m.normal_texture != 0) {
        // BC5 has no third channel.
        float2 xy = shiftedTexel(shift, m.normal_texture, 0, n0, n1, n2, n3, s, uv, uv_dx, uv_dy).xy * 2 - 1;
        float2 stepUV = dot(uv_dx,uv_dx)>dot(uv_dy,uv_dy) ? uv_dx : uv_dy;
        float2 neighbourXY = shiftedTexel(shift, m.normal_texture,0,n0,n1,n2,n3,s,uv+0.5*stepUV,uv_dx,uv_dy).xy*2-1;
        float2 variation = (neighbourXY - xy)*relief;
        normalSpread = min(0.046,0.13*dot(variation,variation));
        float3 t = float3(xy * relief, sqrt(saturate(1 - dot(xy, xy))));
        float3 dp_dy_perp = cross(p_dy, n);
        float3 dp_dx_perp = cross(n, p_dx);
        float3 tangent = dp_dy_perp * uv_dx.x + dp_dx_perp * uv_dy.x;
        float3 bitangent = dp_dy_perp * uv_dx.y + dp_dx_perp * uv_dy.y;
        float scale = rsqrt(max(max(dot(tangent, tangent), dot(bitangent, bitangent)), 1e-30));
        // glTF's v runs down the image and its normal maps' green runs up it.
        n = normalize((tangent * t.x - bitangent * t.y) * scale + n * t.z);
    }
    float4 base = shiftedTexel(shift, m.base_color_texture, 1, b0, b1, b2, b3, s, uv, uv_dx, uv_dy) * m.base_color_factor;
    float4 mr = shiftedTexel(shift, m.metallic_roughness_texture, 1, r0, r1, r2, r3, s, uv, uv_dx, uv_dy);
    mask = mr.r;
    o.position = position;
    o.normal = n;
    along_u = cross(p_dy, o.round) * uv_dx.x + cross(o.round, p_dx) * uv_dy.x;
    o.base_color = base.rgb;
    o.metallic = saturate(mr.b * m.metallic_factor);
    o.roughness = clamp(mr.g * m.roughness_factor, MIN_ROUGHNESS, 1);
    o.roughness = min(1,sqrt(sqrt(pow(o.roughness,4) + normalSpread)));
    o.foliage = isLeaf(m);
    o.veined = veined;
    o.cloth = m.two_sided == 2;
    o.through = m.through * (veined ? mask * 1.25 : 1);
    if (veined) {
        o.base_color *= 1 + (under.rgb - 1) * (1 + 2 * saturate(1.6 - 2 * mask));
        o.through /= under.rgb;
    }
    float3 g = cross(p_dx, p_dy);
    o.geo = dot(g, g) > 1e-30 ? normalize(g) : n;
    return o;
}

#ifdef WEATHER
static bool wetted = false;

void wet(inout float3 base_color, inout float roughness, float metallic, bool foliage, float up) {
    float w = sky.fog.w * (foliage ? 0.5 : 1) * lerp(0.6, 1, saturate(up));
    float porosity = saturate((roughness - 0.5) / 0.4);
    base_color *= lerp(1, lerp(1, 0.45, porosity), w * (1 - metallic));
    roughness = lerp(roughness, foliage ? 0.35 : 0.1, w * lerp(1, 0.5, porosity));
}

void wetGround(inout Surface s) {
    s.base_color *= lerp(1, 0.45, sky.fog.w);
    s.roughness = lerp(s.roughness, min(s.roughness, 0.75), sky.fog.w);
    wetted = true;
}
#endif

#ifdef WIND
static float3 wind_rest = 0;
static float3 wind_stood = 0;
static bool wind_rested = false;
#endif

#ifdef WEATHER
static const float GRAIN = 0.0035;
static const float GRAIN_CELL = 0.0084;
static const float GRAIN_MOST = 0.196;

void snowOn(inout Surface s, float3 eye) {
    float3 p = s.position;
#ifdef WIND
    if (wind_rested) p = wind_rest;
#endif
    float drift = 3.3 * smoothstep(0.4, 0.8, 0.7 * valueNoise(p.xz / 2.4, 4096, 71) + 0.3 * valueNoise(p.xz / 0.4, 4096, 72));
    drift = lerp(drift, 1, smoothstep(0.02, 0.06, sky.snow.x));
    float share = min(sky.snow.x * drift * smoothstep(0.35, 0.85, s.normal.y) * (s.foliage ? 0.2 : 1), GRAIN_MOST);
    if (share <= 0) return;
    float3 to = eye - s.position;
    float away = length(to);
    float3 v = to / away;
    float slope = max(dot(s.normal, v), 0.06);
    float cover = 1 - pow(1 - share, (1 + slope) / (2 * slope));
    float3 n = s.normal;
    float pixel = 2 * away / (shadow.screen.y * length(sky.view_proj[1].xyz));
    float near = 1 - smoothstep(0.6, 1.6, pixel / GRAIN);
    if (near < 1) {
        float level = log2(max(pixel / GRAIN_CELL, 1));
        float found = 0;
        for (int k = 0; k < 2; k++) {
            float wide = exp2(floor(level) + k);
            float have = min(share / GRAIN_MOST * wide * wide, 1);
            if (hash01(uint2(int2(floor(p.xz / (GRAIN_CELL * wide))) + (1 << 20)), 77 + k) < have)
                found += min(cover / have, 1) * (k == 0 ? 1 - frac(level) : frac(level));
        }
        cover = found;
    }
    if (near > 0) {
        float best = 0;
        int2 cell = int2(floor(p.xz / GRAIN_CELL));
        for (int i = 0; i < 9; i++) {
            int2 c = cell + int2(i % 3, i / 3) - 1;
            uint2 id = uint2(c + (1 << 20));
            if (hash01(id, 73) * GRAIN_MOST >= share) continue;
            float size = hash01(id, 74);
            float r = GRAIN * (0.35 + 0.65 * size * size);
            float3 lump = float3(hash01(id, 79), hash01(id, 80), hash01(id, 81)) * 2 - 1;
            float2 at = (float2(c) + float2(hash01(id, 75), hash01(id, 76))) * GRAIN_CELL - p.xz;
            float3 q = v * max(at.x * v.x + at.y * v.z, 0) - float3(at.x, 0, at.y);
            r *= 0.8 + 0.25 * sin(5 * dot(q / r, lump) + 6 * lump.x);
            float wide = max(r, 0.5 * pixel);
            float hides = saturate((wide - length(q)) / pixel + 0.5) * (r * r) / (wide * wide);
            if (hides <= best) continue;
            best = hides;
            n = normalize(q + v * sqrt(max(r * r - dot(q, q), 1e-9)));
        }
        cover = lerp(cover, best, near);
        n = normalize(lerp(s.normal, n, near));
    }
    s.base_color = lerp(s.base_color, float3(0.80, 0.82, 0.86), cover);
    s.roughness = lerp(s.roughness, 0.7, cover);
    s.metallic *= 1 - cover;
    s.normal = normalize(lerp(s.normal, n, cover));
}
#endif

float3 mineralTint(float3 position, float footprint) {
    float bedding = position.y - dot(position.xz,float2(0.065,-0.035)) - 1.7*sin(dot(position.xz,float2(0.044,0.016)));
    float strata = valueNoise(float2((position.x + position.z) / 34, bedding / 6), 2048, 27);
    float rock = valueNoise(position.xz * 0.48 + position.y * 0.28, 2048, 53);
    float band = sin(bedding * (2 * PI / 6)) * (1-smoothstep(0.5,3,footprint));
    return float3(1.05,0.99,0.89) * (0.54 + 0.42 * strata + 0.32 * rock + 0.08 * band);
}

float2 faceNoise(float along, float y, float footprint) {
    float fine = 1 - smoothstep(0.8, 3.2, footprint);
    along += 7 * (valueNoise(float2(along / 17, y / 29), 4096, 60) - 0.5);
    float stain = 0.56 * valueNoise(float2(along / 31, y / 83), 2048, 61) + 0.29 * valueNoise(float2(along / 8.3, y / 41), 4096, 62) + 0.15 * lerp(0.5, valueNoise(float2(along / 1.7, y / 27), 4096, 63), fine);
    float crack = 1 - smoothstep(0, 0.07, abs(valueNoise(float2(along / 8.3, y / 44), 4096, 64) - 0.5));
    float blocks = 0.5 * valueNoise(float2(along / 6.1, y / 7.7), 4096, 65) + 0.5 * lerp(0.5, valueNoise(float2(along / 2.1, y / 2.6), 8192, 66), fine);
    return float2(saturate((stain - 0.5) * 2.4 + 0.5) * (1 - 0.22 * crack), saturate((blocks - 0.5) * 2 + 0.5));
}

float3 cliffTint(float3 position, float3 normal, float footprint) {
    float across = smoothstep(0.3, 0.7, normal.x * normal.x / max(dot(normal.xz, normal.xz), 1e-5));
    float2 f = lerp(faceNoise(position.x, position.y, footprint), faceNoise(position.z, position.y, footprint), across);
    float chute = smoothstep(0.24, 0.36, normal.y) * smoothstep(0.68, 0.56, normal.y);
    float grit = 0.6 * valueNoise(float2(position.x + position.z, position.y * 0.55) * 0.42, 8192, 67) + 0.4 * f.y;
    chute *= smoothstep(0.34, 0.60, grit);
    return lerp(float3(0.58, 0.58, 0.57) * (0.30 + 1.15 * f.x) * (0.50 + 0.95 * f.y), float3(2.9, 2.8, 2.75) * (0.2 + 1.3 * grit), chute);
}

float3 leafTint(float3 origin, float tree = -1) {
    if (sky.ground_albedo.w == 0) return float3(1);
    float stand = 0.35 * valueNoise(origin.xz * 0.034, 2048, 412) + 0.65 * smoothstep(0.2, 0.8, valueNoise(origin.xz * 0.0085, 2048, 413));
    if (tree < 0) tree = hash01(asuint(origin.xz), 311);
    float t = saturate(0.52 * tree + 0.48 * stand);
    float3 tint = lerp(float3(0.36, 0.44, 0.36), float3(0.92, 0.90, 0.68), t);
    return lerp(float3(1), tint, sky.ground_albedo.w);
}

float crownExposure(float3 world, float4 root) {
    float height = sky.sun_direction.w * root.w;
    if (height <= 0) return 1;
    float3 local = (world - root.xyz) / height;
    float away = length(world - sky.eye.xyz);
    float weight = smoothstep(0.09, 0.26, local.y) * smoothstep(24, 104, away);
    float3 radial = (local - float3(0,0.68,0)) * float3(3.7,2.9,3.7);
    float3 n = radial * rsqrt(max(dot(radial, radial), 0.28));
    float side = saturate(0.48 + 0.58 * dot(n, sky.sun_direction.xyz));
    float outside = smoothstep(0.3, 0.94, length(radial));
    float far = smoothstep(90, 400, away);
    float shaded = lerp(0.10, 0.42, smoothstep(80, 180, away));
    float sun = lerp(shaded, lerp(1.12, 1.55, far), side * (0.56 + 0.44 * outside));
    float sprays = smoothstep(0.06, 0.18, local.y) * smoothstep(620, 160, away);
    return lerp(1, sun, weight) * (sprays > 0 ? lerp(1, sprayLight(world - root.xyz, height, asuint(root.x)), sprays) : 1);
}

float sprayLight(float3 local, float height, uint seed) {
    float3 p = local / clamp(0.13 * height, 0.8, 2.1) * float3(1, 1.7, 1);
    float3 base = floor(p - 0.5);
    float nearest = 1e9, second = 1e9;
    float3 out_ = 0;
    [unroll] for (uint i = 0; i < 8; ++i) {
        float3 c = base + float3(i & 1, (i >> 1) & 1, i >> 2);
        int3 k = int3(c);
        uint2 key = uint2(uint(k.x) * 73856093u ^ uint(k.y) * 19349663u, uint(k.z) * 83492791u ^ seed);
        float3 d = p - (c + 0.5 + 0.75 * (float3(hash01(key, 71), hash01(key, 72), hash01(key, 73)) - 0.5));
        float r = dot(d, d);
        if (r < nearest) { second = nearest; nearest = r; out_ = d; } else second = min(second, r);
    }
    float top = dot(out_, normalize(sky.sun_direction.xyz + float3(0, 0.7, 0)));
    float gap = smoothstep(0, 0.22, sqrt(second) - sqrt(nearest));
    return lerp(0.17, 1.80, smoothstep(-0.40, 0.52, top)) * lerp(0.62, 1.06, gap);
}

float3 leafSun(float3 colour, float nl, float3 through) {
    return colour * (max(nl, 0) + through * (USUALLY_THROUGH * max(-nl, 0)));
}

float crownLight(float3 p, uint cascade, float fallback) {
    if (cascade >= CASCADES) return fallback;
    float4 c = shadow.cascade[cascade];
    float3 q = mul(shadow.proj[cascade], float4(p + float3(0, 1.35, 0), 1)).xyz;
    float2 uv = q.xy * float2(0.5, -0.5) + 0.5;
    float r = 1.45 * c.z / c.x;
    if (any(abs(uv - 0.5) + r >= 0.5)) return fallback;
    float lit = 0;
    const float2 offsets[4] = { float2(1,0), float2(0,1), float2(-1,0), float2(0,-1) };
    [unroll] for (uint i=0; i<4; ++i)
        lit += shadow_maps.SampleCmpLevelZero(shadow_compare, float3(uv + offsets[i]*r, float(cascade)), q.z);
    return lit * 0.25;
}

float3 leafIndirect(float3 ambient, float openness) {
    float3 among = ambient * (DEEP_LEAF + 0.73 * openness);
    return gi.on >= 2 && gi.cell.z == 0 ? among : among * lerp(float3(1.10, 1.0, 0.62), float3(1), openness);
}

/// Jimenez et al. 2016, "Practical Real-Time Strategies for Accurate Indirect Occlusion".
float3 passedOn(float3 albedo, float kept) {
    return max(1, (kept * (2.0404 * albedo - 0.3324) - 4.7951 * albedo + 0.6417) * kept + 2.7552 * albedo + 0.6903);
}

float unorm8(uint x, uint shift) {
    return float((x >> shift) & 0xff) / 255.0;
}

float snorm8(uint x, uint shift) {
    int v = int((x >> shift) & 0xff);
    if (v > 127) v -= 256;
    return max(float(v) / 127.0, -1.0);
}

float4 conjugate(float4 q) {
    return float4(-q.xyz, q.w);
}

float blockedArea(uint4 r, float3 v) {
    float3 c = min(float3(unorm8(r.x, 24), unorm8(r.y, 0), unorm8(r.y, 8)), 0.99);
    float3 tau = -log(1 - c);
    float shadow = dot(abs(v), 1);
    return shadow * (1 - exp(-length(tau * v) / shadow));
}

float solidShare(uint4 r) {
    return saturate(2 - 2 * (unorm8(r.y, 16) + unorm8(r.y, 24) + unorm8(r.z, 0)));
}

uint splatId(uint splat, uint4 r) {
    return (VOXEL_BASE + splat) | (solidShare(r) < 0.5 ? 0 : VOXEL_WOOD);
}

void layWood(uint4 r, float3 x, float3 y, float voxel, inout float2 u, inout float2 v, inout float2 shift) {
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float wood = solidShare(r);
    if (wood < 0.5) return;
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24));
    float3x3 m = float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z);
    float3 mx = mul(m, x), my = mul(m, y);
    float both = dot(x, mx) + dot(y, my);
    float2 twice = float2(dot(x, mx) - dot(y, my), 2 * dot(y, mx));
    float most = length(twice);
    float2 across = float2(twice.x + most, twice.y);
    across = dot(across, across) > 1e-10 ? normalize(across) : float2(0, 1);
    float area = u.x * v.y;
    float full = saturate(2 * area / (voxel * voxel));
    float along = lerp(u.x, voxel, full * wood * most / max(both, 1e-5));
    u = across * (area / along);
    v = float2(-across.y, across.x) * along;
    float3 n = float3(snorm8(r.w, 0), snorm8(r.w, 8), snorm8(r.w, 16));
    shift = lerp(shift, across * (-0.5 * max(voxel - area / along, 0) * clamp(dot(float2(dot(n, x), dot(n, y)), across) / wood, -1, 1)), full);
}

/// Heitz, Dupuy, Crassin and Dachsbacher 2015, "The SGGX Microflake Distribution".
struct SggxBasis {
    float3 k;
    float3 j;
    float3 v;
    float3 mk;
    float3 mj;
    float3 mi;
};

SggxBasis sggxBasis(float3x3 s, float3 v) {
    SggxBasis b;
    b.v = v;
    b.k = normalize(cross(abs(v.x) < 0.9 ? float3(1, 0, 0) : float3(0, 1, 0), v));
    b.j = cross(v, b.k);
    float3 sk = mul(s, b.k);
    float3 sj = mul(s, b.j);
    float3 sv = mul(s, v);
    float skk = dot(b.k, sk);
    float sjj = dot(b.j, sj);
    float sii = dot(v, sv);
    float skj = dot(b.k, sj);
    float ski = dot(b.k, sv);
    float sji = dot(b.j, sv);
    float det = abs(skk * sjj * sii - skj * skj * sii - ski * ski * sjj - sji * sji * skk + 2 * skj * ski * sji);
    float inv_sii = rsqrt(sii);
    float t = sqrt(max(sjj * sii - sji * sji, 1e-12));
    b.mk = float3(sqrt(det) / t, 0, 0);
    b.mj = float3(-inv_sii * (ski * sji - skj * sii) / t, inv_sii * t, 0);
    b.mi = float3(inv_sii * ski, inv_sii * sji, inv_sii * sii);
    return b;
}

float3 visibleNormal(SggxBasis b, float u1, float u2) {
    float r = sqrt(u1);
    float phi = 2 * PI * u2;
    float s_phi, c_phi;
    sincos(phi, s_phi, c_phi);
    float u = r * c_phi;
    float w = r * s_phi;
    float z = sqrt(max(1 - u1, 0));
    float3 m = normalize(u * b.mk + w * b.mj + z * b.mi);
    return m.x * b.k + m.y * b.j + m.z * b.v;
}

float2 screenUv(float3 world) {
    float4 clip = projected(sky.view_proj, sky.eye.xyz, world);
    return float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
}

struct Light {
    float3 to;
    float3 colour;
    float seen;
    float3 open;
    float wide;
    float dull;
};

struct Around {
    float3 light;
    float3 open;
    float front;
};

struct Far {
    float3 position;
    float3 albedo;
    float roughness;
    float3 md;
    float3 mo;
    float4 q;
    uint seed;
    float beyond;
    float crown;

    float3 facing(float3 v) {
        float3x3 m = float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z);
        return normalize(rotate(q, mul(m, rotate(conjugate(q), v))) + 1e-4 * v);
    }
};

interface ISurface {
    static void prepare(inout Surface s, Material m, float mask, float3 smooth) {}

    static void among(float4 hairs) {}

    static void strained(inout Surface s, float much) {}

    static bool lightBehind(Surface s) { return s.foliage || s.cloth; }

    static float sunReach(Surface s) { return 0; }

    static bool folds() { return true; }

    static float apart() { return 1; }

    static float polish(float roughness) { return 1 - smoothstep(0.2, 0.45, roughness); }

    static float3 respond(Surface s, Light light, float3 v, float gloss);

    static float3 respondAround(Surface s, Around around, float3 v, float gloss);

    static float3 respondFar(Far f, float3 v) {
        Surface s;
        s.position = f.position;
        s.normal = f.facing(v);
        s.base_color = f.albedo;
        s.metallic = 0;
        s.roughness = max(f.roughness, MIN_ROUGHNESS);
        s.foliage = f.md.x + f.md.y + f.md.z > 0.75;
        s.veined = false;
        s.cloth = false;
        s.through = 1;
        s.geo = sky.sun_direction.xyz;
        s.round = s.normal;
        s.bend = 0;
        return answer<This>(s, screenUv(f.position), v, 1, 1, f.crown, false, f.beyond);
    }
}

/// Nearly Hazel's fit (Geomerics 2015, "Reconstructing Diffuse Lighting from Spherical Harmonic Data").
float facingShare(float3 way, float3 n) {
    float r = length(way);
    float q = 0.5 + 0.5 * dot(way, n) / max(r, 1e-4);
    r = min(r, 1);
    return lerp(1, q * q * lerp(3, 4 * q, r), 2 * r / (1 + r));
}

float3 inFold(float open, float3 albedo) {
    float3 a = 2.0404 * albedo - 0.3324;
    float3 b = -4.7951 * albedo + 0.6417;
    float3 c = 2.7552 * albedo + 0.6903;
    return max(open, ((open * a + b) * open + c) * open);
}

float3 answer<A : ISurface>(Surface s, float2 uv, float3 v, float gloss, float2 contact, float crown, bool ground_light, float beyond = 1) {
    float3 at = s.position;
    float2 at_uv = uv;
#ifdef WIND
    if (wind_rested) {
        at = wind_stood;
        at_uv = screenUv(at);
    }
#endif
    float3 n = s.normal;
    float3 sent = 0;
    uint cascade = CASCADES;
    if (dot(n, sky.sun_direction.xyz) > 0 || A.lightBehind(s)) {
        Light sun = { sky.sun_direction.xyz, 0, sunVisibilityUv(at + sky.sun_direction.xyz * A.sunReach(s), s.geo, at_uv, cascade) * contact.x };
        if (cascade == CASCADES) sun.seen *= beyond;
        sun.open = sunOn(s.position);
        sun.colour = sun.open * sun.seen * cascadeTint(cascade) * crown;
        sent = A.respond(s, sun, v, gloss);
    }
    if (shadow.show == SHOW_DIRECT) return sent;
    Around a;
    a.open = skyIrradiance(n);
    a.light = s.foliage || s.cloth ? a.open + skyIrradiance(-n) : a.open;
    a.front = ground_light ? 0.5 : dot(a.open, 1) / max(dot(a.light, 1), 1e-6);
    float met = gi.on == 3 ? raysFind(gi, length(s.position - sky.eye.xyz)) : shadow.baked;
    if (gi.on != 0) {
        bool leaf = s.foliage && !ground_light;
        float4 found = giOn(s.position, uv, leaf || s.cloth, s.foliage ? 0 : s.geo, gi.on == 3 ? s.bend : 0);
        float3 e = found.rgb;
        if (leaf && gi.on == 3) {
            float shows = 0.01 * gi.scene.y * length(sky.view_proj[1].xyz) / max(length(s.position - sky.eye.xyz), 1e-3);
            if (shows > 2) e *= lerp(1, giTurned(s.position, uv, float3x3(s.geo, n, n), found, true).x, smoothstep(2, 4, shows));
        }
        float kept = giKept(e, a.light);
        a.light = leaf && met < 1 ? e * lerp(passedOn(s.base_color * (1 - s.metallic), kept), 1, met) : e;
        a.open *= kept;
        float folded = A.folds() ? contact.y : 1;
        if (gi.on >= 2 && !leaf) {
            float smooth = A.polish(s.roughness - 0.1 * s.metallic);
            if (s.cloth) a.open = 0.5 * e;
            else if (s.foliage) a.open = e;
            else {
                float3x3 ways = { gi.on == 3 ? faceforward(s.geo, -v, s.geo) : s.round, n, reflect(-v, n) };
                float2 turned = giTurned(s.position, uv, ways, found);
                a.light = e * turned[0];
                a.open = e * turned[1];
            }
            if (smooth > 0) {
                float bent = gi.on == 3 && s.roughness * s.roughness > GLOSS_SPREAD ? 0 : smoothstep(0.04, 0.12, s.bend * float(gi.gloss_factor));
                float4 mirrored = giGloss(s.position, uv, s.geo, bent);
                a.open = lerp(a.open, PI * mirrored.rgb, smooth * mirrored.w);
            }
            a.light *= inFold(folded, s.base_color * (1 - s.metallic));
            a.open *= saturate(pow(saturate(dot(n, v)) + folded, exp2(-16 * s.roughness * s.roughness - 1)) - 1 + folded);
        } else if (shadow.baked > 0) {
            float3 light = e;
            float3 open = 0.5 * e;
            if (!s.foliage && !s.cloth) {
                float3 way = giWay(uv);
                float3 ahead = e / max(facingShare(way, faceforward(s.geo, -v, s.geo)), 0.05);
                light = min(ahead * facingShare(way, n), 4 * e);
                open = min(ahead * facingShare(way, reflect(-v, n)), 4 * e);
            }
            a.light = lerp(a.light, light * inFold(folded, s.base_color * (1 - s.metallic)), shadow.baked);
            a.open = lerp(a.open, open * folded, shadow.baked);
        }
    }
    if (VEILS) {
        float4 cloud = fromVeil(at);
        a.light = a.light * cloud.a + cloud.rgb;
        a.open = a.open * cloud.a + cloud.rgb;
    }
    if (s.foliage && met < 1) {
        float3 inside = sqrt(crown);
        if (shadow.count > 0) inside = leafIndirect(inside, crownLight(at, cascade, beyond));
        inside = lerp(inside, 1, met);
        a.light *= inside;
        a.open *= inside;
    }
    return (shadow.show == SHOW_INDIRECT ? 0 : sent) + A.respondAround(s, a, v, gloss);
}

interface ILights {
    static uint count();

    static Light at(uint i, float3 position);
}

interface IAir {
    static float4 between(float3 world, float2 uv);

    static float4 quick(float3 world, float2 uv) { return This.between(world, uv); }

    static float4 beyond(float3 dir) { return float4(0, 0, 0, 1); }
}

interface ISky {
    static float3 behind(float3 dir);
}

float3 seenThrough(float4 air, float3 colour) {
    return colour * air.a + air.rgb;
}

struct Stacked<A : IAir, B : IAir> : IAir {
    static float4 both(float4 a, float4 b) { return float4(seenThrough(b, a.rgb), a.a * b.a); }
    static float4 between(float3 world, float2 uv) { return both(A.between(world, uv), B.between(world, uv)); }
    override static float4 quick(float3 world, float2 uv) { return both(A.quick(world, uv), B.quick(world, uv)); }
    override static float4 beyond(float3 dir) { return both(A.beyond(dir), B.beyond(dir)); }
}
