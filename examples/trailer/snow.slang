// Snow over the engine's layered surfaces: ground that a texture says how much of lies under snow, and things that it has
// settled on. A material asks for it with a `cloth_roughness` above 1 and no `cloth`: 1 and up to 1 more for the share of
// what faces up that is covered, 2 and more for ground whose metalness says (assets/alps.py), or all of it where that is 1; 4 is bare
// earth without snow.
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
        if (lies >= 3) {
            soil(s, p, smooth);
            return;
        }
        bool ground = lies >= 1;
        // Needles are at their darkest in winter.
        if (s.foliage && !ground) {
            s.base_color *= float3(0.44, 0.50, 0.52);
            s.through *= 0.3;
        }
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
            // Rock near the eye has more to it than its texture: it breaks along edges, down to its grains, and lichen grows on it.
            if (ground) {
                float3 q = float3(p.x + 0.35 * p.y, 1.7 * p.y, p.z);
                float3 bump = edges(q, 0.75, 0.5) + edges(q, 0.23, 0.55) + edges(q, 0.068, 0.5) + edges(q, 0.021, 0.4) + bumps(p, 0.006, 0.3) + edges(q, 21, 0.45) + edges(q, 6.3, 0.5) + edges(q, 2.1, 0.5);
                s.normal = normalize(s.normal + (1 - snow) * bump);
                // Down a cliff the texture is drawn out into streaks: there the colour comes from the place in space.
                float drawn = smoothstep(0.80, 0.50, smooth.y) * (1 - snow);
                float far_stain = 0.45 * lump(q / 17 + 9) + 0.35 * lump(q / 4.7 + 3) + 0.2 * lump(q / 1.3) * saturate(1.3 / (3 * pixel_size) - 0.5);
                float far_dents = saturate(5 * abs(lump(q / 6.3) - 0.5)) * saturate(0.3 + 5 * abs(lump(q / 2.1) - 0.5));
                s.base_color = lerp(s.base_color, lerp(float3(0.115, 0.108, 0.10), float3(0.29, 0.255, 0.215), saturate(2.2 * far_stain - 0.6)) * (0.5 + 0.6 * far_dents), drawn);
                float near = saturate(0.02 / pixel_size) * (1 - snow);
                float stain = lump(p / 0.9 + 40) + 0.5 * lump(p / 0.27) + 0.3 * lump(p / 0.06);
                float lichen = smoothstep(0.95, 1.12, lump(p / 0.31 + 7) + 0.6 * lump(p / 0.045) + 0.25 * lump(p / 0.012));
                float dents = saturate(6 * abs(lump(q / 0.23) - 0.5)) * saturate(0.35 + 5 * abs(lump(q / 0.068) - 0.5));
                s.base_color *= lerp(1, (0.55 + 0.55 * stain) * (0.45 + 0.65 * dents) * (0.85 + 0.3 * lump(p / 0.004)), near);
                s.base_color = lerp(s.base_color, float3(0.030, 0.029, 0.024), 0.8 * near * lichen);
            }
        }
        if (snow <= 0) return;
        float3 even = normalize(lerp(s.normal, smooth, ground ? 0 : 0.75));
        // Wind ripples and grains.
        // What is snow all through has its larger lumps in its shape.
        float wide = lies >= 2 ? 0.2 : 1;
        even = normalize(even + wide * (bumps(p, 0.6, 0.10) + bumps(p, 0.17, 0.12)) + bumps(p, 0.05, 0.12) + bumps(p, 0.016, 0.14) + bumps(p, 0.0045, 0.18));
        s.normal = normalize(lerp(s.normal, even, snow));
        // What is snow all through may have its hollows drawn darker, by a texture of its own.
        if (lies < 2) s.base_color = lerp(s.base_color, float3(0.86, 0.885, 0.91), snow);
        s.roughness = lerp(s.roughness, 0.62, snow);
        skin = lerp(skin, float4(0.05, 0.08, 0.13, skin.w), snow);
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

/// Earth that has been driven over and rained on: paler where it is dry and trodden flat, darker in its hollows and on its
/// broken sides, with clods and grit in relief.
void soil(inout Surface s, float3 p, float3 smooth) {
    float broad = 0.45 * lump(p / 11) + 0.33 * lump(p / 3.1 + 5) + 0.22 * lump(p / 0.83 + 11);
    float level = smoothstep(0.80, 0.97, smooth.y);
    float near = saturate(0.012 / pixel_size);
    float3 rough = edges(p, 0.31, 0.34) + edges(p, 0.11, 0.36) + edges(p, 0.037, 0.34) + edges(p, 0.012, 0.28);
    // Down a steep side the texture is drawn out into streaks: its hue is kept, and the rest comes from the place in space.
    float drawn = smoothstep(0.86, 0.62, smooth.y);
    float grey = max(dot(s.base_color, float3(0.3, 0.5, 0.2)), 0.004);
    s.base_color *= lerp(1, (0.055 + 0.075 * broad + 0.05 * lump(p / 0.047)) / grey, drawn);
    s.normal = normalize(lerp(s.normal, smooth, drawn));
    s.normal = normalize(s.normal + rough * lerp(1.25, 0.35, level));
    float dents = saturate(0.4 + 4.5 * abs(lump(p / 0.31) - 0.5)) * saturate(0.45 + 4 * abs(lump(p / 0.11) - 0.5));
    float dry = saturate(2.6 * broad - 0.8);
    s.base_color *= lerp(0.62, 1.35, dry) * lerp(lerp(0.72, 1, dents), 1, 0.5 * level);
    s.base_color = lerp(s.base_color, dot(s.base_color, float3(0.3, 0.5, 0.2)) * float3(1.42, 1.02, 0.80), 0.55 * dry * level);
}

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

/// The same for a surface broken along sharp creases, `size` metres apart.
float3 edges(float3 p, float size, float much) {
    float seen = saturate(size / (2 * pixel_size) - 0.5);
    if (seen <= 0) return 0;
    float3 q = p / size;
    float at = abs(lump(q) - 0.5);
    const float e = 0.12;
    return much * seen * float3(at - abs(lump(q + float3(e, 0, 0)) - 0.5), at - abs(lump(q + float3(0, e, 0)) - 0.5), at - abs(lump(q + float3(0, 0, e)) - 0.5)) / e;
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
