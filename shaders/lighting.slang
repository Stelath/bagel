// Materials, and the light that reaches them: what the parts a game can swap build on. `answer` finds the light, the
// surface part (`ISurface`, by default realistic.slang's) answers it, as it does the lights part's (`ILights`, by default
// daylight.slang's, none), and the air part (`IAir`, by default haze.slang's) lies before what it sends to the eye.
// shading.slang puts them together for the passes. The parts are chosen when
// a game is built (src/parts.zig), so each shader calls them directly.
// Metallic-roughness materials. Two-sided alpha-tested ones are thin foliage: light from the far side passes through. So it
// does through cloth, half of what it sends going each way, without a crown about it.
// The sun's light, direct and passed through, is shadowed by shadow.slang; the sky's comes through sky.slang.
// Units: radiance in `light_unit`s (src/render/renderer.zig) of lux per steradian, scene-referred; exposure and
// the tone curve come later, in tone.slang.
import shared;
import extras;
import sky;
import shadow;

struct Surface {
    float3 position; // world space
    float3 normal; // unit; for a two-sided material it faces the viewer
    float3 base_color; // linear
    float metallic;
    float roughness; // perceptual, 0 to 1
    bool foliage;
    bool veined; // foliage whose maps hold all of its ribs and its own roughness
    bool cloth;
    float3 through; // of foliage, as `Material.through`
    float3 geo; // unit geometric normal, either way round, for the shadows' offset
    float3 round; // `normal` without the bumps of a normal map, for which the light about it was gathered
    float bend; // radians it turns within a pixel, as a pipe does
};

/// Below this, GGX's highlight is narrower than a pixel and flickers.
static const float MIN_ROUGHNESS = 0.045;

/// Which way the texture's u grows on the surface at the pixel being shaded, square to its v: set by `materialSurface`, of
/// any length, none where there is no texture or it has no area.
static float3 along_u = 0;

/// How wide GGX's lobe is across the lines of a brushed surface and along them (OpenPBR 1.1, after Burley 2012), with
/// `alpha` the mean of both, squared; both `alpha` where it is not `brushed`.
float2 brushedAlpha(float alpha, float brushed) {
    float along = 1 - brushed;
    return max(alpha * sqrt(2 / (1 + along * along)) * float2(1, along), MIN_ROUGHNESS * MIN_ROUGHNESS);
}

/// `distributionGGX` with a width along x and one along y (Heitz 2014), for unit `h` in the surface's own frame, z up.
float distributionGGX(float3 h, float2 alpha) {
    float3 to = float3(h.xy / alpha, h.z);
    float d = dot(to, to);
    return 1 / (PI * alpha.x * alpha.y * d * d);
}

/// `visibilitySmithGGX` with two widths, for unit `v` and `l` in the surface's own frame.
float visibilitySmithGGX(float3 v, float3 l, float2 alpha) {
    return 0.5 / (l.z * length(float3(alpha * v.xy, v.z)) + v.z * length(float3(alpha * l.xy, l.z)));
}

float3 fresnelSchlick(float v_dot_h, float3 f0) {
    float f = pow(1 - v_dot_h, 5);
    return f0 + (1 - f0) * f;
}

/// The specular lobe's reflectance over the hemisphere, under uniform light (Karis 2014, after Lazarov 2013).
float3 specularAlbedo(float3 f0, float roughness, float n_dot_v) {
    float4 r = roughness * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
    float a004 = min(r.x * r.x, exp2(-9.28 * n_dot_v)) * r.x + r.y;
    float2 ab = float2(-1.04, 1.04) * a004 + r.zw;
    return saturate(f0 * ab.x + ab.y);
}

/// How a material's textures are read again at another place, to hide that they repeat: at `uv + first`, and where `share`
/// is above 0 that much of `uv + second` too.
struct Shift {
    float2 first;
    float2 second;
    float share;
};

/// `materialTexel` at both places of `shift`.
float4 shiftedTexel(Shift shift, uint texture, float4 none, Texture2DArray<float4> c0, Texture2DArray<float4> c1, Texture2DArray<float4> c2,
                    Texture2DArray<float4> c3, SamplerState s, float2 uv, float2 uv_dx, float2 uv_dy) {
    float4 t = materialTexel(texture, none, c0, c1, c2, c3, s, uv + shift.first, uv_dx, uv_dy);
    if (shift.share > 0) t = lerp(t, materialTexel(texture, none, c0, c1, c2, c3, s, uv + shift.second, uv_dx, uv_dy), shift.share);
    return t;
}

/// Where a material's textures are read, asked once a pixel: `place` is the point on the mesh in metres, still where the
/// mesh moves.
interface ITextures {
    static Shift shift(Material m, float3 place);
}

/// The surface a material gives at one pixel. `uv_dx`, `uv_dy`, `p_dx` and `p_dy` are the screen derivatives of
/// the texture coordinates and the world position, which pick mip levels and build the normal map's frame
/// (Schüler 2013, "Normal Mapping Without Precomputed Tangents"). `back` is true on a back face, which only
/// two-sided materials draw; their normal then turns to face the viewer.
/// `b`, `n` and `r` are each kind's arrays, base colours (sRGB), normal maps and metallic-roughness, by size class. The
/// textures are read where `T` says for `place`; `mask` is the red of the metallic-roughness texture.
Surface materialSurface<T : ITextures>(Material m, float3 place, out float mask, float3 position, float3 normal, bool back, float2 uv, float2 uv_dx, float2 uv_dy, float3 p_dx, float3 p_dy,
                        Texture2DArray<float4> b0, Texture2DArray<float4> b1, Texture2DArray<float4> b2, Texture2DArray<float4> b3,
                        Texture2DArray<float4> n0, Texture2DArray<float4> n1, Texture2DArray<float4> n2, Texture2DArray<float4> n3,
                        Texture2DArray<float4> r0, Texture2DArray<float4> r1, Texture2DArray<float4> r2, Texture2DArray<float4> r3, SamplerState s) {
    Surface o;
    Shift shift = T.shift(m, place);
    float3 n = normalize(normal) * (back ? -1.0 : 1.0);
    o.round = n;
    o.bend = 0;
    // A leaf whose red map says how much light gets through where: its veins let less by, and stand out from its lower side.
    bool veined = isLeaf(m) && m.glow.w > 0;
    float4 under = veined && back ? underOf(m) : float4(1);
    float relief = m.normal_scale * under.w;
    float normalSpread = 0;
    if (m.normal_texture != 0) {
        // Normal maps keep x and y (BC5 has no third channel); z is what makes the normal unit length.
        float2 xy = shiftedTexel(shift, m.normal_texture, 0, n0, n1, n2, n3, s, uv, uv_dx, uv_dy).xy * 2 - 1;
        // Probe the same material inside its pixel footprint, avoiding derivatives across visibility IDs.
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
    // Without a texture, roughness and metallic are their factors.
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
    // The map holds 0.8 where as much gets through as `Material.through` says.
    o.through = m.through * (veined ? mask * 1.25 : 1);
    if (veined) {
        o.base_color *= 1 + (under.rgb - 1) * (1 + 2 * saturate(1.6 - 2 * mask));
        o.through /= under.rgb;
    }
    // The triangle's plane, which the position's derivatives lie in; the normal where they are parallel.
    float3 g = cross(p_dx, p_dy);
    o.geo = dot(g, g) > 1e-30 ? normalize(g) : n;
    return o;
}

#ifdef WEATHER
/// Set by a surface that has wetted itself by its own rule, as the ground does, so `shade` leaves it.
static bool wetted = false;

/// The weather's wetness on a surface (Lagarde 2013): porous (rough) surfaces darken, and roughness is pulled towards
/// a water film's; leaves take half as much, faces that look up more than others.
void wet(inout float3 base_color, inout float roughness, float metallic, bool foliage, float up) {
    float w = sky.fog.w * (foliage ? 0.5 : 1) * lerp(0.6, 1, saturate(up));
    float porosity = saturate((roughness - 0.5) / 0.4);
    // Wholly porous, as dark as the ground's rule makes it, so grass fading into the ground matches it.
    base_color *= lerp(1, lerp(1, 0.45, porosity), w * (1 - metallic));
    roughness = lerp(roughness, foliage ? 0.35 : 0.1, w * lerp(1, 0.5, porosity));
}

/// The ground's own rule, in place of `wet`'s: soil and litter darken by more and keep a rougher film.
void wetGround(inout Surface s) {
    s.base_color *= lerp(1, 0.45, sky.fog.w);
    s.roughness = lerp(s.roughness, min(s.roughness, 0.75), sky.fog.w);
    wetted = true;
}
#endif

#ifdef WIND
/// Where the surface shaded stands without wind, and where it stood when its shadow map was drawn, which the resolve sets:
/// what sways looks the sun up there. The grass, which casts no shadow, is lit where it is drawn.
static float3 wind_rest = 0;
static float3 wind_stood = 0;
static bool wind_rested = false;
#endif

#ifdef WEATHER
static const float GRAIN = 0.0035; // radius of the largest, metres
static const float GRAIN_CELL = 0.0084; // each has one at most
static const float GRAIN_MOST = 0.196; // of level ground that they hide where each has: their mean area over the cell's

/// The weather's fresh snow on what looks up: grains that lie apart, each a ball half sunk, so they hide the more of the
/// ground the flatter one looks along it. Where they are smaller than a pixel, as many of the pixels are whiter as have one.
void snowOn(inout Surface s, float3 eye) {
    float3 p = s.position;
#ifdef WIND
    if (wind_rested) p = wind_rest;
#endif
    // The less there is of it, the more it lies in patches, with next to none between them; 3.3 is 1 over their mean.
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
        // Cells about a pixel wide, whiter the fewer of them have any.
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
            // From its middle to where the way to the eye passes it closest.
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

// The same tilted layers continue through exposed terrain and rock meshes.
float3 mineralTint(float3 position, float footprint) {
    float bedding = position.y - dot(position.xz,float2(0.065,-0.035)) - 1.7*sin(dot(position.xz,float2(0.044,0.016)));
    float strata = valueNoise(float2((position.x + position.z) / 34, bedding / 6), 2048, 27);
    float rock = valueNoise(position.xz * 0.48 + position.y * 0.28, 2048, 53);
    float band = sin(bedding * (2 * PI / 6)) * (1-smoothstep(0.5,3,footprint));
    return float3(1.05,0.99,0.89) * (0.54 + 0.42 * strata + 0.32 * rock + 0.08 * band);
}

float2 faceNoise(float along, float y, float footprint) {
    // x: water stains down the face, y: broken rock.
    float fine = 1 - smoothstep(0.8, 3.2, footprint);
    along += 7 * (valueNoise(float2(along / 17, y / 29), 4096, 60) - 0.5);
    float stain = 0.56 * valueNoise(float2(along / 31, y / 83), 2048, 61) + 0.29 * valueNoise(float2(along / 8.3, y / 41), 4096, 62) + 0.15 * lerp(0.5, valueNoise(float2(along / 1.7, y / 27), 4096, 63), fine);
    float crack = 1 - smoothstep(0, 0.07, abs(valueNoise(float2(along / 8.3, y / 44), 4096, 64) - 0.5));
    float blocks = 0.5 * valueNoise(float2(along / 6.1, y / 7.7), 4096, 65) + 0.5 * lerp(0.5, valueNoise(float2(along / 2.1, y / 2.6), 8192, 66), fine);
    return float2(saturate((stain - 0.5) * 2.4 + 0.5) * (1 - 0.22 * crack), saturate((blocks - 0.5) * 2 + 0.5));
}

/// What a tall face's rock keeps of its colour: dark and streaked where it is sheer, pale and broken in the chutes that
/// cut it, where it leans back.
float3 cliffTint(float3 position, float3 normal, float footprint) {
    float across = smoothstep(0.3, 0.7, normal.x * normal.x / max(dot(normal.xz, normal.xz), 1e-5));
    float2 f = lerp(faceNoise(position.x, position.y, footprint), faceNoise(position.z, position.y, footprint), across);
    float chute = smoothstep(0.24, 0.36, normal.y) * smoothstep(0.68, 0.56, normal.y);
    float grit = 0.6 * valueNoise(float2(position.x + position.z, position.y * 0.55) * 0.42, 8192, 67) + 0.4 * f.y;
    chute *= smoothstep(0.34, 0.60, grit);
    return lerp(float3(0.58, 0.58, 0.57) * (0.30 + 1.15 * f.x) * (0.50 + 0.95 * f.y), float3(2.9, 2.8, 2.75) * (0.2 + 1.3 * grit), chute);
}

// Share one tint between the clustered and voxel representations. The
// low-frequency field varies by stand, with a smaller per-tree offset, `tree`, which the canopy's maps hold.
float3 leafTint(float3 origin, float tree = -1) {
    if (sky.ground_albedo.w == 0) return float3(1);
    float stand = 0.35 * valueNoise(origin.xz * 0.034, 2048, 412) + 0.65 * smoothstep(0.2, 0.8, valueNoise(origin.xz * 0.0085, 2048, 413));
    if (tree < 0) tree = hash01(asuint(origin.xz), 311);
    float t = saturate(0.52 * tree + 0.48 * stand);
    float3 tint = lerp(float3(0.36, 0.44, 0.36), float3(0.92, 0.90, 0.68), t);
    return lerp(float3(1), tint, sky.ground_albedo.w);
}

// Fade from individual leaf lighting to the projected crown as leaves
// shrink. Both cluster and voxel hits see the same sunward gradient.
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
    // Far off the leaves' own light and shade is lost in the pixel, and the crown's has to carry the wood.
    float far = smoothstep(90, 400, away);
    // Close by, the shaded side is near black between the crowns; further off the gaps are too small to see and lift it.
    float shaded = lerp(0.10, 0.42, smoothstep(80, 180, away));
    float sun = lerp(shaded, lerp(1.12, 1.55, far), side * (0.56 + 0.44 * outside));
    // A spray under a pixel or two across would only speckle the crown's round light.
    float sprays = smoothstep(0.06, 0.18, local.y) * smoothstep(620, 160, away);
    return lerp(1, sun, weight) * (sprays > 0 ? lerp(1, sprayLight(world - root.xyz, height, asuint(root.x)), sprays) : 1);
}

/// A crown is made of sprays: flat-bottomed clumps of leaves whose tops catch the light and whose undersides and gaps
/// are dark. The light on the leaf at `local` metres from the root of tree `seed`, about 1 on average.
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

/// What a leaf of `colour` sends on of the sun on its one side or its other, the same every way: `through` as
/// `Material.through`. Its gloss is not in it.
float3 leafSun(float3 colour, float nl, float3 through) {
    return colour * (max(nl, 0) + through * (USUALLY_THROUGH * max(-nl, 0)));
}

// Estimate how much of the crown above this point catches sun. The
// inner sample sees nearby leaves, the outer ring sees neighbouring crowns.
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

// Leaves inside a crown see less of the light around it. The gather already carries bounced light: adding more
// here filled the crowns' shadows.
float3 leafIndirect(float3 ambient, float openness) {
    float3 among = ambient * (DEEP_LEAF + 0.73 * openness);
    // Deep in a crown that light has been through leaves, which keep its blue. With light indoors the gathered light tells.
    return gi.on >= 2 && gi.cell.z == 0 ? among : among * lerp(float3(1.10, 1.0, 0.62), float3(1), openness);
}

/// How many times over the light that gets in among thin sheets of `albedo` counts there, as they pass it on to each
/// other, `kept` being the share of the sky's that does (Jimenez et al. 2016, "Practical Real-Time Strategies for
/// Accurate Indirect Occlusion"). Bright petals glow with it; green leaves, below 0.1, keep the 1 they had.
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

/// The area, in voxel faces, that voxel record `r`'s surfaces block along unit mesh-space direction `v`. Its
/// coverage along each axis is an optical depth across the voxel, tau = -ln(1 - c); along v the depth over a side's
/// length is sqrt(sum tau_i^2 v_i^2), as the projected area of a microflake distribution goes, and the cube's
/// shadow, sum |v_i| faces, is crossed by a mean chord of 1 / sum |v_i| sides. Summing c |v_i| instead counted
/// sparse leaves seen along a diagonal up to sqrt(3) times over.
float blockedArea(uint4 r, float3 v) {
    float3 c = min(float3(unorm8(r.x, 24), unorm8(r.y, 0), unorm8(r.y, 8)), 0.99);
    float3 tau = -log(1 - c);
    float shadow = dot(abs(v), 1);
    return shadow * (1 - exp(-length(tau * v) / shadow));
}

/// How much of what lies in voxel record `r` is solid, such as wood, which weighs half as much as leaves in the second moment.
float solidShare(uint4 r) {
    return saturate(2 - 2 * (unorm8(r.y, 16) + unorm8(r.y, 24) + unorm8(r.z, 0)));
}

/// The id of splat number `splat`, of voxel record `r`.
uint splatId(uint splat, uint4 r) {
    return (VOXEL_BASE + splat) | (solidShare(r) < 0.5 ? 0 : VOXEL_WOOD);
}

/// Lays the splat of voxel record `r` where its limb is, if it is mostly wood: as long as the voxel along the limb, as thin as its area
/// then leaves, and to the side of the voxel that the limb is on. `u` and `v` are the sides of its square and `shift` its middle on
/// the screen, whose axes in mesh space are `x` and `y`. A splat anywhere in its voxel, as leaves have it, breaks a trunk two or
/// three voxels wide up into dots. A limb's normals spread across it, never along it, and their mean points out of it.
void layWood(uint4 r, float3 x, float3 y, float voxel, inout float2 u, inout float2 v, inout float2 shift) {
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float wood = solidShare(r);
    if (wood < 0.5) return;
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    float3x3 m = float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z);
    float3 mx = mul(m, x), my = mul(m, y);
    float both = dot(x, mx) + dot(y, my);
    float2 twice = float2(dot(x, mx) - dot(y, my), 2 * dot(y, mx));
    float most = length(twice);
    float2 across = float2(twice.x + most, twice.y);
    across = dot(across, across) > 1e-10 ? normalize(across) : float2(0, 1);
    float area = u.x * v.y;
    // What fills little of its voxel, such as a fallen leaf or a thin stick, may lie anywhere in it and seldom runs all through it: it keeps its
    // chance place, or sticks one behind another all stand at the middles of their voxels and cover a quarter less.
    float full = saturate(2 * area / (voxel * voxel));
    float along = lerp(u.x, voxel, full * wood * most / max(both, 1e-5));
    u = across * (area / along);
    v = float2(-across.y, across.x) * along;
    float3 n = float3(snorm8(r.w, 0), snorm8(r.w, 8), snorm8(r.w, 16));
    shift = lerp(shift, across * (-0.5 * max(voxel - area / along, 0) * clamp(dot(float2(dot(n, x), dot(n, y)), across) / wood, -1, 1)), full);
}

/// Loop-invariant SGGX orthonormal basis and Cholesky factors for sampling visible normals from `s` seen from `v`
/// (Heitz, Dupuy, Crassin and Dachsbacher 2015, "The SGGX Microflake Distribution").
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

/// Where `world` falls across the view, 0 to 1.
float2 screenUv(float3 world) {
    float4 clip = projected(sky.view_proj, sky.eye.xyz, world);
    return float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
}

/// A light where it reaches a surface, past all that shades it.
struct Light {
    float3 to; // unit, towards the light
    float3 colour; // illuminance on a face turned to it, `seen` counted already
    float seen; // the share of it in sight, 0 to 1
    float3 open; // `colour` with nothing in its way
    float wide; // its radius over its distance; the sun's is left at 0
    float dull; // the share of its highlight to leave out
};

/// The light from everywhere else.
struct Around {
    float3 light; // irradiance from the sky and what stands around, for foliage and cloth on both sides together
    float3 open; // the open sky's as far as the surface sees it, for reflections
    float front; // the share of `light` on foliage that falls on the side seen, bumps and all: half where it is not known
};

/// Surfaces too small to see apart, in a voxel or a far crown: `albedo` and `roughness` are linear, and the weighted
/// second moment of their normals has the diagonal `md` and the off-diagonal `mo` (xy, xz, yz), as `baked.Voxel` holds
/// them, in a frame turned by `q`.
struct Far {
    float3 position;
    float3 albedo;
    float roughness;
    float3 md;
    float3 mo;
    float4 q;
    uint seed; // shifts samples
    float beyond; // as `answer`'s
    float crown;

    /// Which way what of it shows towards unit `v` faces, on the whole.
    float3 facing(float3 v) {
        float3x3 m = float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z);
        return normalize(rotate(q, mul(m, rotate(conjugate(q), v))) + 1e-4 * v);
    }
};

/// How a surface answers light, as radiance towards unit `v`, its highlights times `gloss`. The engine finds the light and
/// adds up the answers.
interface ISurface {
    /// Before anything is asked about a mesh's surface `s` of material `m`: `mask` is the red of its roughness texture and
    /// `smooth` its normal without the normal map. For what a package keeps of the material or changes in `s`.
    static void prepare(inout Surface s, Material m, float mask, float3 smooth) {}

    /// Then, of a mesh with hairs: light from unit `w` meets `hairs.w + dot(hairs.xyz, w)` of them on its way, none where that is
    /// below 0 (src/render/hairs.zig). Of any other mesh it means nothing.
    static void among(float4 hairs) {}

    /// And of a mesh that bends, how much larger the surface is than at rest, in powers of two (`drawnOut`).
    static void strained(inout Surface s, float much) {}

    /// Whether light from behind `s` matters to it, as to a leaf or a curtain.
    static bool lightBehind(Surface s) { return s.foliage || s.cloth; }

    /// How many metres of itself the sun shines through at `s` before it counts as shaded by them.
    static float sunReach(Surface s) { return 0; }

    /// Whether the folds found from depth shade it. Not what counts its own, as hair does.
    static bool folds() { return true; }

    /// What the camera's scene keeps in its alpha, asked once it is lit: 1, or less but above 0
    /// for a package's own passes. More would tell the anti-aliasing that it is water, or blurred; between 1/2 and 1, hair.
    static float apart() { return 1; }

    /// The share of what it mirrors that is its own image, found along its own ways where reflections stand beside the light; the
    /// rest is the light about it. Must be 0 where `mirrors` in shaders/gi.slang looks for none.
    static float polish(float roughness) { return 1 - smoothstep(0.2, 0.45, roughness); }

    /// To one light, asked only where the surface faces it or `lightBehind` says so.
    static float3 respond(Surface s, Light light, float3 v, float gloss);

    /// To the light from everywhere else.
    static float3 respondAround(Surface s, Around around, float3 v, float gloss);

    /// To all of it, for what is too far off to draw as surfaces. By default one surface facing as those seen do on
    /// average: a wall's own way, a crown's towards the eye.
    static float3 respondFar(Far f, float3 v) {
        Surface s;
        s.position = f.position;
        s.normal = f.facing(v);
        s.base_color = f.albedo;
        s.metallic = 0;
        s.roughness = max(f.roughness, MIN_ROUGHNESS);
        s.foliage = f.md.x + f.md.y + f.md.z > 0.75; // half for solid surfaces, 1 for thin ones
        s.veined = false;
        s.cloth = false;
        s.through = 1;
        s.geo = sky.sun_direction.xyz;
        s.round = s.normal;
        s.bend = 0;
        return answer<This>(s, screenUv(f.position), v, 1, 1, f.crown, false, f.beyond);
    }
}

/// Light from ways of mean `way`, 0 for all round and 1 long for one way only, on a face turned to unit `n`, against the mean
/// on all faces: nearly Hazel's fit (Geomerics 2015, "Reconstructing Diffuse Lighting from Spherical Harmonic Data"), with a
/// whole power in place of his.
float facingShare(float3 way, float3 n) {
    float r = length(way);
    float q = 0.5 + 0.5 * dot(way, n) / max(r, 1e-4);
    r = min(r, 1);
    return lerp(1, q * q * lerp(3, 4 * q, r), 2 * r / (1 + r));
}

/// Of the light about it what a place sees that `open` of its sky is left to, in a fold of its own colour `albedo`, which
/// passes some on (Jimenez et al. 2016, equation 10).
float3 inFold(float open, float3 albedo) {
    float3 a = 2.0404 * albedo - 0.3324;
    float3 b = -4.7951 * albedo + 0.6417;
    float3 c = 2.7552 * albedo + 0.6903;
    return max(open, ((open * a + b) * open + c) * open);
}

/// What `s`, at `uv` across the view, sends towards unit `v`, answering light as `A` does. The sun's comes times `contact.x`,
/// light bounced indoors by what `contact.y` leaves of it,
/// and within a crown as `crown` says (`crownExposure`). `ground_light` is for grass, which is lit as the ground it stands
/// on. Past the last shadow cascade, `beyond` is the share of the sun that gets through.
float3 answer<A : ISurface>(Surface s, float2 uv, float3 v, float gloss, float2 contact, float crown, bool ground_light, float beyond = 1) {
    // The gather sees the current silhouette. Only the shadow maps are older.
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
    // What faces away costs no shadow lookups.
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
    // What is gathered below is of both sides together and without the bumps: it falls on them as the open sky's light does.
    a.front = ground_light ? 0.5 : dot(a.open, 1) / max(dot(a.light, 1), 1e-6);
    // How far it was rays that found the light, now or when it was baked, which meet the leaves about it: else those are
    // guessed at.
    float met = gi.on == 3 ? raysFind(gi, length(s.position - sky.eye.xyz)) : shadow.baked;
    if (gi.on != 0) {
        // The gathered light in place of the open sky's; the sky's reflection by the share of it the cones kept.
        bool leaf = s.foliage && !ground_light;
        // Blades and leaves stand off the plane their light was gathered on.
        float4 found = giOn(s.position, uv, leaf || s.cloth, s.foliage ? 0 : s.geo, gi.on == 3 ? s.bend : 0);
        float3 e = found.rgb;
        if (leaf && gi.on == 3) {
            // By the pixels that 2 cm take: the light was gathered for the bare triangle, and up close the folds of its mesh would show.
            float shows = 0.01 * gi.scene.y * length(sky.view_proj[1].xyz) / max(length(s.position - sky.eye.xyz), 1e-3);
            if (shows > 2) e *= lerp(1, giTurned(s.position, uv, float3x3(s.geo, n, n), found, true).x, smoothstep(2, 4, shows));
        }
        float kept = giKept(e, a.light);
        a.light = leaf && met < 1 ? e * lerp(passedOn(s.base_color * (1 - s.metallic), kept), 1, met) : e;
        a.open *= kept;
        float folded = A.folds() ? contact.y : 1;
        // With reflections of its own a smooth surface mirrors those and a rough one the light about it.
        if (gi.on >= 2 && !leaf) {
            float smooth = A.polish(s.roughness - 0.1 * s.metallic);
            if (s.cloth) a.open = 0.5 * e;
            else if (s.foliage) a.open = e;
            else {
                // The light was gathered for the surface without its bumps, by rays for the very triangle; those and a rough
                // mirror look elsewhere.
                float3x3 ways = { gi.on == 3 ? faceforward(s.geo, -v, s.geo) : s.round, n, reflect(-v, n) };
                float2 turned = giTurned(s.position, uv, ways, found);
                a.light = e * turned[0];
                a.open = e * turned[1];
            }
            if (smooth > 0) {
                // Rays steady what is rough enough to blur what it shows, however round it is.
                float bent = gi.on == 3 && s.roughness * s.roughness > GLOSS_SPREAD ? 0 : smoothstep(0.04, 0.12, s.bend * float(gi.gloss_factor));
                float4 mirrored = giGloss(s.position, uv, s.geo, bent);
                a.open = lerp(a.open, PI * mirrored.rgb, smooth * mirrored.w);
            }
            a.light *= inFold(folded, s.base_color * (1 - s.metallic));
            // A mirror looks one way only, past most of what shades it (Lagarde and de Rousiers 2014).
            a.open *= saturate(pow(saturate(dot(n, v)) + folded, exp2(-16 * s.roughness * s.roughness - 1)) - 1 + folded);
        } else if (shadow.baked > 0) {
            // Of a thin thing's both sides together, each has about half.
            float3 light = e;
            float3 open = 0.5 * e;
            if (!s.foliage && !s.cloth) {
                // Found for the bare surface: bumps and what mirrors look elsewhere.
                float3 way = giWay(uv);
                float3 ahead = e / max(facingShare(way, faceforward(s.geo, -v, s.geo)), 0.05);
                light = min(ahead * facingShare(way, n), 4 * e);
                open = min(ahead * facingShare(way, reflect(-v, n)), 4 * e);
            }
            a.light = lerp(a.light, light * inFold(folded, s.base_color * (1 - s.metallic)), shadow.baked);
            a.open = lerp(a.open, open * folded, shadow.baked);
        }
    }
    if (PLUMES) {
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

/// The lights that stand about, besides the sun: asked for one at a time, and each answered by the surface part.
interface ILights {
    static uint count();

    /// Light `i` as it reaches `position`; its `seen` is 0 where it does not.
    static Light at(uint i, float3 position);
}

/// What lies between a surface and the eye, and before the sky. Each gives the light it adds in rgb and in a the share
/// of what is behind that gets through, for fog looked up in a volume as well as for fog in closed form.
interface IAir {
    /// The air before `world`, at `uv` across the view.
    static float4 between(float3 world, float2 uv);

    /// The same for water and drops, which cover one another many times: a cheaper form where there is one.
    static float4 quick(float3 world, float2 uv) { return This.between(world, uv); }

    /// What lies before the sky along `dir`, where the sky does not count it itself.
    static float4 beyond(float3 dir) { return float4(0, 0, 0, 1); }
}

/// What is seen where nothing stands in front, by whoever looks straight at it. Light on things and what they mirror
/// come from sky.slang's tables whoever does this.
interface ISky {
    /// The radiance from along unit `dir`, the air before it counted in but for `IAir.beyond`.
    static float3 behind(float3 dir);
}

/// `colour` from behind `air`.
float3 seenThrough(float4 air, float3 colour) {
    return colour * air.a + air.rgb;
}

/// Two airs at once, `B` before `A`, for a game that asks for both (`Clashes` in src/parts.zig).
struct Stacked<A : IAir, B : IAir> : IAir {
    static float4 both(float4 a, float4 b) { return float4(seenThrough(b, a.rgb), a.a * b.a); }
    static float4 between(float3 world, float2 uv) { return both(A.between(world, uv), B.between(world, uv)); }
    override static float4 quick(float3 world, float2 uv) { return both(A.quick(world, uv), B.quick(world, uv)); }
    override static float4 beyond(float3 dir) { return both(A.beyond(dir), B.beyond(dir)); }
}
