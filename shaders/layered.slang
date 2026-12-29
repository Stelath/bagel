// Surfaces with more to them than one skin, over any other: a clear coat, tinted or not, fuzz as cloth has, light that
// spreads under the surface as in skin and wax or comes through it as through a leaf, light of their own, highlights drawn
// out as brushed metal's, and less of a shine than others. What each material has of them is its `Finish`
// (src/render/baked.zig); one with none is lit as `Base` lights it. Far off, as voxels, all are. A game's own look takes
// them on by naming a `Layered<Mine>`, as `bagel.layered` does below.
import shared;
import sky;
import lighting;
import realistic;

/// The material's at the pixel being shaded, set by `prepare`; none for ground, grass and what has no finish.
static float4 coat = 0;
static float4 cloth = 0;
static float4 skin = 0;
static float3 through = 0;
static float3 glow = 0;
static float3 coat_normal = 0;
static float skin_depth = 0;
static float dull = 0;
/// How much, and across the lines, unit; 0 also where the texture gives them no direction.
static float brushed = 0;
static float3 across = 0;

struct Layered<Base : ISurface> : ISurface {
    override static void prepare(inout Surface s, Material m, float mask, float3 smooth) {
        Base.prepare(s, m, mask, smooth);
        float much = m.glow.w > 0 ? mask : 1;
        coat = float4(m.coat.rgb, m.coat.w * much);
        cloth = float4(m.cloth.rgb * much, max(m.cloth.w, 0.3));
        // A thing is a body or a sheet: one colour serves both.
        bool sheet = m.vary.z == 1;
        skin = float4(sheet ? 0 : m.skin.rgb * much, max(m.skin.w, MIN_ROUGHNESS));
        through = sheet && !s.foliage ? m.skin.rgb * much : 0;
        glow = m.glow.rgb * much;
        coat_normal = smooth;
        dull = m.vary.w;
        skin_depth = any(skin.rgb > 0) ? m.vary.y : 0;
        float length2 = dot(along_u, along_u);
        brushed = length2 > 1e-30 && length2 < 1e30 ? m.brushed * much : 0;
        if (brushed > 0) across = along_u / sqrt(length2);
    }

    override static bool lightBehind(Surface s) { return Base.lightBehind(s) || any(skin.rgb > 0) || any(through > 0) || coat.w > 0; }

    /// Else a body's own shadow would cut the light under its skin off where it turns from the sun.
    override static float sunReach(Surface s) {
        return Base.sunReach(s) + skin_depth * smoothstep(0.35, 0.1, dot(s.normal, sky.sun_direction.xyz));
    }

    static float3 respond(Surface s, Light light, float3 v, float gloss) {
        float n_dot_l = dot(s.normal, light.to);
        // A brushed one's highlight is this file's, not `Base`'s.
        float3 sent = Base.respond(s, light, v, brushed > 0 ? 0 : gloss * (1 - dull)) + s.base_color * through * max(-n_dot_l, 0) * light.colour / PI;
        if (any(skin.rgb > 0) && !s.foliage) {
            // Light spreads into the shade, red the furthest, and evens out over the bumps: wrapped round by as much, with
            // the same sum over the sphere (Green 2004 and McAuley's normalisation), on a normal as much smoother.
            float3 past = 0;
            [unroll] for (uint c = 0; c < 3; c++) {
                float w = skin[c];
                past[c] = saturate((dot(normalize(lerp(s.normal, coat_normal, w)), light.to) + w) / ((1 + w) * (1 + w)));
            }
            sent += s.base_color * (1 - s.metallic) * (past - max(n_dot_l, 0)) * light.colour / PI;
        }
        float3 h = normalize(v + light.to);
        float n_dot_v = max(dot(s.normal, v), 1e-4);
        if (n_dot_l > 0 && brushed > 0) {
            float3 x = normalize(across - s.normal * dot(across, s.normal));
            float3 y = cross(s.normal, x);
            float2 alpha = brushedAlpha(s.roughness * s.roughness, brushed);
            float d = distributionGGX(float3(dot(x, h), dot(y, h), dot(s.normal, h)), alpha);
            float seen = visibilitySmithGGX(float3(dot(x, v), dot(y, v), n_dot_v), float3(dot(x, light.to), dot(y, light.to), n_dot_l), alpha);
            sent += d * seen * fresnelSchlick(saturate(dot(v, h)), lerp(float3(0.04), s.base_color, s.metallic)) * gloss * (1 - dull) * light.colour * n_dot_l;
        }
        if (n_dot_l > 0 && any(cloth.rgb > 0)) {
            // Estevez and Kulla 2017's "Charlie" fuzz with Neubelt and Pettineo 2013's visibility.
            float inv = 1 / (cloth.w * cloth.w);
            float d = (2 + inv) * pow(max(1 - pow(dot(s.normal, h), 2), 1e-4), 0.5 * inv) / (2 * PI);
            float3 fuzz = cloth.rgb * d / (4 * (n_dot_l + n_dot_v - n_dot_l * n_dot_v));
            // Bright where the sun grazes, it would end at the shadow's stepped edge: their terminator softening.
            fuzz *= smoothstep(0, 0.35, n_dot_l);
            sent = sent * (1 - most(cloth.rgb) * max(fuzzAlbedo(n_dot_v), fuzzAlbedo(n_dot_l))) + fuzz * light.colour * n_dot_l;
        }
        if (coat.w > 0) {
            float nl = saturate(dot(coat_normal, light.to));
            float nv = max(dot(coat_normal, v), 1e-4);
            float alpha = skin.w * skin.w;
            float shine = distributionGGX(saturate(dot(coat_normal, h)), alpha) * visibilitySmithGGX(nv, max(nl, 1e-4), alpha) * fresnelSchlick(saturate(dot(v, h)), 0.04).x;
            // Past the coat's own edge what light there is comes in from the side.
            sent = sent * under(max(nl, 0.3)) * under(nv) + coat.w * shine * gloss * light.colour * nl;
        }
        return sent;
    }

    static float3 respondAround(Surface s, Around around, float3 v, float gloss) {
        float3 sent = Base.respondAround(s, around, v, gloss * (1 - dull));
        float n_dot_v = max(dot(s.normal, v), 1e-4);
        if (any(cloth.rgb > 0)) {
            float a = fuzzAlbedo(n_dot_v);
            sent = sent * (1 - most(cloth.rgb) * a) + cloth.rgb * a * around.light / PI;
        }
        // What the sky sends its other side, by the share of it seen from this one.
        if (any(through > 0)) sent += s.base_color * through * skyIrradiance(-s.normal) * giKept(around.open, skyIrradiance(s.normal)) / PI;
        if (coat.w > 0) {
            float nv = max(dot(coat_normal, v), 1e-4);
            // The sky itself in a smooth coat, the light all round in a rough one; both by the share of the sky seen here.
            float3 open = skyIrradiance(s.normal);
            float3 r = reflect(-v, coat_normal);
            float3 mirrored = lerp(skyDiffuse(normalize(r), false), open / PI, saturate(1.6 * skin.w));
            float seen = giKept(around.open, open);
            // Its own light crosses the coat once, on the way out.
            sent = (sent * under(0.7) + glow) * under(nv) + coat.w * specularAlbedo(0.04, skin.w, nv) * gloss * mirrored * seen;
        } else sent += glow;
        return sent;
    }

    override static float3 respondFar(Far f, float3 v) { return Base.respondFar(f, v); }
};

typealias LayeredRealistic = Layered<Realistic>;

float most(float3 c) {
    return max(c.r, max(c.g, c.b));
}

/// The share of light that crosses the coat at an angle of cosine `c` outside it: past its reflection, and through its
/// tint, a longer way the flatter it goes.
float3 under(float c) {
    float inside = sqrt(1 - (1 - c * c) / 2.25);
    return lerp(1, (1 - fresnelSchlick(c, 0.04).x) * pow(max(coat.rgb, 1e-3), 1 / inside), coat.w);
}

/// The share of light the fuzz sends back, seen at cosine `c`: a fit within 0.03 of the integral of `respond`'s.
float fuzzAlbedo(float c) {
    float r = cloth.w;
    float x = 1 - c;
    float3 k = float3(-0.046, 0.138, 0.057) + x * float3(-0.470, 2.178, -1.492) + pow(x, 3) * float3(1.969, -4.122, 2.346) + pow(x, 20) * float3(0.792, -1.753, 1.071);
    return saturate(dot(k, float3(1, r, r * r)));
}
