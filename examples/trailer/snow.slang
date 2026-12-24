// Snow over the engine's layered surfaces: ground that a texture says how much of lies under snow, and things that it has
// settled on. A material asks for it with a `cloth_roughness` above 1 and no `cloth`: 1 and up to 1 more for the share of
// what faces up that is covered, 2 and more for ground whose metalness says (assets/alps.py), or all of it where that is 1.
// Snow is lit through (`skin`), and its crystals flash where they mirror the sun.
import shared;
import sky;
import lighting;
import realistic;
import layered;

static float snow = 0;
static float3 grain_at = 0;
static float pixel_size = 1;

struct Snowy : ISurface {
    override static void prepare(inout Surface s, Material m, float mask, float3 smooth) {
        LayeredRealistic.prepare(s, m, mask, smooth);
        snow = 0;
        float lies = m.cloth.w - 1;
        if (lies <= 0 || any(m.cloth.rgb > 0)) return;
        float3 p = s.position - snowOrigin();
        pixel_size = max(length(s.position - sky.eye.xyz) * 0.0007, 1e-4);
        bool ground = lies >= 1;
        // Rough edges at every scale the picture shows.
        float n = 0, sum = 0;
        for (float w = 6, a = 1; w > 0.02; w *= 0.37, a *= 0.72) {
            float seen = saturate(w / (3 * pixel_size) - 0.5);
            n += a * seen * (lump(p / w) - 0.5);
            sum += a;
        }
        n /= sum;
        float cover;
        if (ground) {
            cover = s.metallic;
            s.metallic = 0;
            cover = saturate(cover + 5.5 * n * saturate(4 * cover * (1 - cover) + 0.03) + (lies - 1));
        } else cover = saturate((0.65 * s.normal.y + 0.35 * smooth.y - 1 + lies) * 4 + 3 * n + 0.5);
        snow = smoothstep(0.42, 0.58, cover);
        if (!ground || snow < 1) {
            // Rock near the eye has more to it than its texture.
            float3 bump = bumps(p, 0.05, 0.35) + bumps(p, 0.6, 0.3);
            if (ground) {
                s.normal = normalize(s.normal + (1 - snow) * bump);
                s.base_color *= lerp(1, 0.72 + 0.9 * (lump(p / 0.21) * lump(p / 1.3)) + 0.25 * lump(p / 0.03), saturate(0.3 / pixel_size) * (1 - snow));
            }
        }
        if (snow <= 0) return;
        float3 even = normalize(lerp(s.normal, smooth, ground ? 0 : 0.75));
        // Wind ripples and grains.
        even = normalize(even + bumps(p, 0.11, 0.05) + bumps(p, 0.018, 0.10) + bumps(p, 0.0045, 0.16));
        s.normal = normalize(lerp(s.normal, even, snow));
        s.base_color = lerp(s.base_color, float3(0.86, 0.885, 0.91), snow);
        s.roughness = lerp(s.roughness, 0.62, snow);
        skin = lerp(skin, float4(0.10, 0.14, 0.20, skin.w), snow);
        skin_depth = lerp(skin_depth, 0.03, snow);
        coat_normal = normalize(lerp(coat_normal, smooth, 0.5));
        grain_at = p;
    }

    override static bool lightBehind(Surface s) { return snow > 0 || LayeredRealistic.lightBehind(s); }
    override static float sunReach(Surface s) { return LayeredRealistic.sunReach(s); }

    static float3 respond(Surface s, Light light, float3 v, float gloss) {
        float3 sent = LayeredRealistic.respond(s, light, v, gloss);
        float facing = dot(s.normal, light.to);
        if (snow > 0.5 && facing > 0) {
            // One crystal in a cell about a pixel wide; past a few metres many share it, and they even out.
            float size = 0.0012 * exp2(ceil(log2(max(pixel_size * 1.2 / 0.0012, 1))));
            int3 c = int3(floor(grain_at / size));
            uint2 seed = uint2(uint(c.x) * 73856093u ^ uint(c.y) * 19349663u, uint(c.z) * 83492791u ^ asuint(size));
            float3 m = normalize(float3(hash01(seed, 11), hash01(seed, 23), hash01(seed, 37)) * 2 - 1 + 0.6 * s.normal);
            float hit = smoothstep(0.9975, 0.9995, abs(dot(m, normalize(v + light.to))));
            sent += snow * hit * 5 * saturate(0.006 / size) * light.colour * saturate(4 * facing) * gloss;
        }
        return sent;
    }

    static float3 respondAround(Surface s, Around around, float3 v, float gloss) { return LayeredRealistic.respondAround(s, around, v, gloss); }
    override static float3 respondFar(Far f, float3 v) { return LayeredRealistic.respondFar(f, v); }
};

/// Where the pattern is counted from, near the eye, so that it does not lose its grain far from the origin.
float3 snowOrigin() { return 0; }

/// Smooth noise in space, 0 to 1, one lump a unit.
float lump(float3 p) {
    float3 i = floor(p);
    float3 f = p - i;
    f = f * f * (3 - 2 * f);
    float sum = 0;
    [unroll] for (uint k = 0; k < 8; k++) {
        uint3 o = uint3(k & 1, (k >> 1) & 1, k >> 2);
        int3 c = int3(i) + int3(o);
        float3 w = lerp(1 - f, f, float3(o));
        sum += w.x * w.y * w.z * hash01(uint2(uint(c.x) * 73856093u ^ uint(c.y) * 19349663u, uint(c.z) * 83492791u), 417);
    }
    return sum;
}

/// How far lumps `size` metres wide and `much` as steep tilt a normal, none where the picture is too coarse for them.
float3 bumps(float3 p, float size, float much) {
    float seen = saturate(size / (2 * pixel_size) - 0.5);
    if (seen <= 0) return 0;
    float3 q = p / size;
    float at = lump(q);
    const float e = 0.25;
    return much * seen * float3(at - lump(q + float3(e, 0, 0)), at - lump(q + float3(0, e, 0)), at - lump(q + float3(0, 0, e))) / e;
}
