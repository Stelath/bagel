// A blade of grass as shaders/grass.slang draws it and shaders/grasslight.slang lights it: its shape from the 16
// bytes grassgen.slang's `packBlade` makes, and its light at a point along it. Under WIND the tip leans further along the
// wind by what generation packed in the blade's top bits (`GRASS_SWAY`).
import shared;
import lighting;

/// Metres across, the mean blade's, near the eye; past `Grass.near` blades widen as they thin.
static const float WIDTH = 0.012;
/// How far normals turn across the blade at its edges, and towards up.
static const float ROUND = 0.6;
static const float UP = 1;
/// At the root, the share of the blade's colour.
static const float ROOT_COLOUR = 0.7;
/// The share of a blade's specular kept near the eye: towards a low sun, up-turned normals seen grazing lit the
/// blades white.
static const float SPECULAR = 0.25;

struct GrassBlade {
    float3 root;
    float height;
    float3 lean; // horizontal, unit: the way its tip bends
    float3 across; // horizontal, unit, square to `lean`
    float bend;
    float width; // at the root, metres
    float hue;
    uint layer;
    uint variant;
    float fade; // `grassBlend` at its root
#ifdef WIND
    float2 wind; // xz: the tip's lean along the wind, over its height
#endif
};

GrassBlade grassBlade(Grass g, uint4 b, float3 eye) {
    GrassBlade k;
    k.root = asfloat(b.xyz);
    k.height = float(b.w & 2047) / 1000;
    float angle = float((b.w >> 11) & 255) / 256 * 2 * PI;
    k.lean = float3(cos(angle), 0, sin(angle));
    k.across = float3(-k.lean.z, 0, k.lean.x);
    k.bend = 0.27 + 0.73 * hash01(b.xz, 12);
    float d = length(k.root - eye);
    k.width = WIDTH * (0.7 + 0.6 * hash01(b.xz, 13)) * max(d, g.near) / g.near / grassKept(g, d);
    k.hue = hash01(b.xz, 14);
    k.layer = (b.w >> 19) & 7;
    k.fade = grassBlend(g, d);
    k.variant = (b.w >> 22) & 3;
    if (k.variant == 1) {
        k.width *= lerp(3.2, 1, k.fade);
        k.bend += 0.28;
    }
    if (k.variant == 3) {
        k.width = k.height * (0.25 + 0.18 * k.hue);
        k.bend = 0.62 + 0.28 * hash01(uint2(b.x, b.w), 44);
    }
    if (k.variant == 2) k.bend *= 0.4;
#ifdef WIND
    k.wind = g.wind.xz * (float(b.w >> 24) / 255.0 * GRASS_SWAY);
#endif
    return k;
}

/// The point `t` of the way up the blade's middle, 0 at the root and 1 at the tip, and its own normal there, of
/// either side.
float3 grassAlong(GrassBlade k, float t, out float3 face) {
    float3 up = float3(0, 1, 0);
    float3 p1 = k.root + up * k.height;
    if (k.variant == 3) p1 = k.root + (up * 0.63 + k.lean * 0.22) * k.height;
    // shortcut: the anti-aliasing reprojects grass from depth alone, under wind too; recompute the lean there from the
    // root under the pixel if swaying grass smears.
#ifdef WIND
    // The wind's lean added to the blade's own, the tip kept from bending past 0.9 of its height.
    float2 v = k.lean.xz * k.bend + k.wind;
    float bend = min(length(v), 0.9);
    float2 lean = v / max(length(v), 1e-6);
    float3 p2 = k.root + up * (k.height * (1 - 0.5 * bend)) + float3(lean.x, 0, lean.y) * (k.height * bend);
#else
    float3 p2 = k.root + up * (k.height * (1 - 0.5 * k.bend)) + k.lean * (k.height * k.bend);
#endif
    float3 tangent = normalize(2 * (1 - t) * (p1 - k.root) + 2 * t * (p2 - p1));
    face = normalize(cross(k.across, tangent));
    return (1 - t) * (1 - t) * k.root + 2 * t * (1 - t) * p1 + t * t * p2;
}

/// Radiance towards `eye` from `p`, `t` of the way up blade `k`, whose own normal is `face` turned across it by
/// `round`; `contact` the share of the sun the contact shadows leave.
float3 shadeGrass(Grass g, GrassBlade k, float3 p, float3 face, float3 round, float t, float3 eye, float contact) {
    float3 up = float3(0, 1, 0);
    // Either side of the blade faces the eye, turned across it and towards up.
    float3 f = dot(face, eye - p) < 0 ? -face : face;
    GrassLayer l = g.layers[k.layer];
    float3 tint = lerp(float3(0.8, 0.95, 0.75), float3(1.15, 1.05, 0.85), k.hue);
    Surface s;
    s.position = p;
    s.normal = normalize(lerp(normalize(f + round + up * UP), up, k.fade));
    s.base_color = lerp(l.colour.rgb * tint * lerp(ROOT_COLOUR, 1, t), l.far.rgb, k.fade);
    if (l.flowers.x > 0) {
        float swath = valueNoise(k.root.xz * float2(0.11,0.19), 1024, 195);
        float clump = valueNoise(k.root.xz * 2.7, 1024, 196);
        float tip = smoothstep(0, 0.82, t);
        float3 variation = lerp(float3(0.76,0.86,0.85), float3(1.19,1.13,1.04), swath);
        s.base_color *= lerp(variation * (0.31 + 0.68 * tip + 0.33 * clump), float3(1), k.fade);
    }
    if (k.variant == 2) {
        float3 petal = lerp(float3(1, 0.52, 0.035), float3(1, 0.94, 0.66), k.hue);
        float h = (t - 0.86) / 0.14;
        float w = length(round) / ROUND;
        float d2 = h * h + w * w * saturate(1 - h * h);
        petal = lerp(float3(0.82, 0.34, 0.016), petal, smoothstep(0.04, 0.20, d2));
        s.base_color = lerp(s.base_color, petal, smoothstep(0.71, 0.76, t) * (1 - k.fade));
    }
    if (k.variant == 3) {
        float side = length(round);
        float rib = 1 - smoothstep(0, 0.05, side);
        float vein = rib + 0.42 * pow(saturate(cos(t * 38 - side * 6)), 6);
        s.base_color *= (0.56 + 0.72 * t) * (1 + 0.35 * vein);
    }
    s.metallic = 0;
    // Rougher with the fade, as the ground.
    s.roughness = lerp(0.7, 1, saturate(2 * k.fade));
    s.foliage = k.fade < 0.99;
    // The shadows' offset along the ground's up: a blade's own normal would push it out of thin shadows.
    s.geo = up;
    return shade(s, eye, contact, lerp(SPECULAR, 0, k.fade));
}

// Half floats by hand: `f32tof16` makes slangc declare 16-bit types, which a Vulkan device need not have.
uint packHalf(float v) {
    uint x = asuint(clamp(v, 0, 65504.0));
    int e = int(x >> 23) - 112;
    if (e <= 0) return e < -9 ? 0 : (x & 0x7fffff | 0x800000) >> uint(14 - e);
    return uint(e) << 10 | (x >> 13 & 0x3ff);
}

float unpackHalf(uint h) {
    uint e = h >> 10 & 31, m = h & 0x3ff;
    return e == 0 ? float(m) * 5.9604645e-8 : asfloat((e + 112) << 23 | m << 13);
}
