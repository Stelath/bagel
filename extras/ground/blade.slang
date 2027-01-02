import shared;
import lighting;
import shading;

static const float WIDTH = 0.0145;
static const float ROUND = 0.6;
static const float UP = 1;
static const float ROOT_COLOUR = 0.7;
static const float SPECULAR = 0.25;
static const float STEM = 0.0036;
static const float EAR = 0.0065;

struct GrassBlade {
    float3 root;
    float height;
    float3 lean;
    float3 across;
    float bend;
    float width;
    float hue;
    uint layer;
    uint variant;
    float fade;
    float ear;
#ifdef WIND
    float2 wind;
    float sheen;
#endif
};

GrassBlade grassBlade(Grass g, Wind w, uint4 b, float3 eye) {
    GrassBlade k;
    k.root = asfloat(b.xyz);
    k.height = bladeHeight(b.w);
    float angle = bladeAngle(b.w);
    k.lean = float3(cos(angle), 0, sin(angle));
    k.across = float3(-k.lean.z, 0, k.lean.x);
    k.bend = bladeBend(b);
    float d = length(k.root - eye);
    k.width = WIDTH * (0.7 + 0.6 * hash01(b.xz, 13)) * pow(max(d, g.near) / g.near, 0.82) / grassKept(g, d);
    k.hue = hash01(b.xz, 14);
    k.layer = (b.w >> 18) & 7;
    k.fade = grassBlend(g, d);
    k.variant = bladeVariant(b.w);
    bool mixed = g.layers[k.layer].flowers.w > 0;
    float far = smoothstep(5, mixed ? 22 : 20, d);
    if (k.variant == BLADE_LEAF) k.width *= lerp(mixed ? 2.6 : 1.6, 1, far);
    if (!mixed && k.variant == 0 && g.layers[k.layer].flowers.x > 0) k.width *= lerp(0.62, 1, far);
    if (k.variant == BLADE_LONG) k.width *= lerp(1.75, 1.2, far);
    if (k.variant == BLADE_STALK) k.width *= lerp(0.26, 0.55, far);
    if (k.variant == BLADE_TURF) k.width *= lerp(0.36, 0.75, far);
    if (k.variant == BLADE_FINE) k.width *= lerp(0.52, 0.82, far);
    if (k.variant == BLADE_ROSETTE) {
        k.width = k.height * (0.25 + 0.18 * k.hue);
    }
    k.ear = 0;
    if (g.layers[k.layer].ears.a > 0) {
        float grown = pow(max(d, g.near) / g.near, 0.82) / grassKept(g, d);
        k.width = (k.variant == BLADE_FLOWER ? EAR : 1.2 * EAR) * (0.8 + 0.4 * hash01(b.xz, 13)) * grown;
        if (k.variant == BLADE_FLOWER) {
            k.ear = min(g.layers[k.layer].ears.a * (0.8 + 0.4 * k.hue) / max(k.height, 1e-3), 0.5);
            float2 to = k.root.xz - eye.xz;
            k.across = normalize(float3(-to.y, 1e-6, to.x));
        }
    }
#ifdef WIND
    float sway = float(b.w >> 24) / 255.0 * GRASS_SWAY;
    k.wind = grassPush(w, b, sway);
    k.sheen = grassSheen(sway / max(w.field.y, 0.01) + GRASS_PRESS * (1 - grassFlex(b)), w.field.y);
#endif
    return k;
}

float3 grassAlong(GrassBlade k, float t, out float3 face) {
    float3 up = float3(0, 1, 0);
    float3 p1 = k.root + up * k.height;
    if (k.variant >= BLADE_LONG) p1 = k.root + (up * (1 - 0.26 * k.bend) + k.lean * ((k.variant == BLADE_LONG ? 0.26 : 0.56) * k.bend)) * k.height;
    if (k.ear > 0) p1 = k.root + up * (0.5 * k.height);
    if (k.variant == BLADE_ROSETTE) p1 = k.root + (up * 0.63 + k.lean * 0.22) * k.height;
#ifdef WIND
    float3 p2 = k.root + k.height * bladeTip(k.lean.xz * k.bend, k.wind);
#else
    float3 p2 = k.root + up * (k.height * (1 - 0.5 * k.bend)) + k.lean * (k.height * k.bend);
#endif
    float3 tangent = normalize(2 * (1 - t) * (p1 - k.root) + 2 * t * (p2 - p1));
    face = normalize(cross(k.across, tangent));
    return (1 - t) * (1 - t) * k.root + 2 * t * (1 - t) * p1 + t * t * p2;
}

Surface grassSurface(Grass g, GrassBlade k, float3 p, float3 face, float3 round, float t, float3 eye) {
    float3 up = float3(0, 1, 0);
    float3 f = dot(face, eye - p) < 0 ? -face : face;
    GrassLayer l = g.layers[k.layer];
    float3 tint = lerp(float3(0.8, 0.95, 0.75), float3(1.15, 1.05, 0.85), k.hue);
    float d = length(k.root - eye);
    float alone = pow(g.near / max(d, g.near), 0.82) * grassKept(g, d);
    float apart = sqrt(alone) * saturate(1.29 * (1 - exp(-0.5 * l.far.a * k.height * k.width * alone)));
    if (l.flowers.x > 0 && k.variant != BLADE_FLOWER && k.variant != BLADE_ROSETTE && k.variant != BLADE_STALK) tint *= lerp(1, lerp(0.38, 1.28, smoothstep(0.18, 0.62, hash01(asuint(k.root.xz), 16))), apart);
    Surface s;
    s.position = p;
    s.normal = normalize(lerp(normalize(f + round + up * UP), up, k.fade));
    s.base_color = lerp(l.colour.rgb * tint * lerp(ROOT_COLOUR, 1, t), l.far.rgb * (l.flowers.w > 0 ? swardDepth(d) : 1), k.fade);
    if (l.flowers.x > 0) {
        float swath = valueNoise(k.root.xz * float2(0.11,0.19), 1024, 195);
        float clump = valueNoise(k.root.xz * 2.7, 1024, 196);
        float tip = smoothstep(0, 0.82, t);
        float3 variation = lerp(float3(0.60,0.79,0.84), float3(1.24,1.14,0.90), swath);
        variation *= lerp(float3(0.80,0.91,1.05), float3(1.13,1.08,0.90),clump);
        float closes = lerp(k.height, l.colour.a, smoothstep(0.45, 0.9, k.height / l.colour.a));
        float open = smoothstep(0.22, 1.12, t * k.height / closes);
        s.base_color *= lerp(variation * lerp(1, lerp(0.22, 1.35, open), apart) * lerp(0.62, 1.38, clump), float3(1), k.fade * k.fade) * lerp(1, tussock(k.root.xz, l.flowers.w > 0), smoothstep(8, 24, d));
    }
    if (l.ears.a > 0) {
        float deep = lerp(0.16, 1, pow(saturate(t * k.height / l.colour.a), 1.6));
        float field = 0.88 + 0.24 * valueNoise(k.root.xz * float2(0.10, 0.16), 1024, 195);
        float3 green = l.colour.rgb * lerp(float3(0.75, 0.9, 1.15), float3(1.2, 1.1, 0.85), k.hue);
        float3 eared = l.ears.rgb * lerp(float3(0.84, 0.92, 0.9), float3(1.15, 1.08, 1.05), k.hue);
        float3 own = k.ear > 0 ? lerp(green, eared, smoothstep(0.66, 0.74, t)) : green;
        s.base_color = lerp(own * deep * field, l.far.rgb, k.fade);
    }
    if (k.variant >= BLADE_LONG) {
        float dry = smoothstep(0.96, 1, hash01(asuint(k.root.xz), 17));
        float3 own = lerp(float3(0.72, 0.92, 1.15), float3(1.02, 1.04, 0.9), k.hue);
        if (k.variant == BLADE_LONG) own = lerp(float3(0.66, 0.86, 0.90), float3(1.0, 1.05, 0.82), k.hue);
        if (k.variant == BLADE_TURF) own = float3(1.62, 1.42, 1.0);
        s.base_color *= lerp(own, float3(1), 0.6 * k.fade);
        if (k.variant == BLADE_STALK) dry = 0.8 * smoothstep(0.66, 0.9, t);
        s.base_color = lerp(s.base_color, float3(0.30, 0.25, 0.10) * (0.4 + 0.6 * t), dry * 0.8 * (1 - k.fade));
    }
    if (k.variant == BLADE_LEAF && l.flowers.w > 0) s.base_color *= lerp(float3(0.74, 0.88, 0.85), float3(1), k.fade);
    if (k.variant == BLADE_FLOWER && k.ear == 0) {
        float valley = flowerValley(k.root.xz);
        float3 petal = lerp(float3(0.80, 0.29, 0.012), float3(0.76, 0.56, 0.115), saturate(valley + 0.7 * (k.hue - 0.5)));
        if (l.flowers.w > 0) petal = lerp(float3(0.88, 0.40, 0.07), lerp(float3(0.95, 0.60, 0.06), float3(0.98, 0.74, 0.20), k.hue), valley);
        float h = (t - 0.86) / 0.14;
        float w = length(round) / ROUND;
        float d2 = h * h + w * w * saturate(1 - h * h);
        if (l.flowers.w == 0) petal = lerp(float3(0.82, 0.34, 0.016), petal, smoothstep(0.04, 0.20, d2));
        float gap = smoothstep(0.62, 0.86, sqrt(d2) * (1.10 - 0.34 * cos(5 * atan2(h, w * sign(dot(round, k.across)) + 1e-5))));
        if (h < 0.999 && l.flowers.w == 0) petal = lerp(petal, s.base_color, gap);
        if (l.flowers.w == 0 && seedPlume(k.root.xz)) petal = float3(0.34, 0.225, 0.11) * (0.7 + 0.6 * k.hue);
        s.base_color = lerp(s.base_color, petal, smoothstep(0.71, 0.76, t) * (1 - k.fade * k.fade));
    }
    if (k.variant == BLADE_ROSETTE) {
        float side = length(round);
        float rib = 1 - smoothstep(0, 0.05, side);
        float vein = rib + 0.42 * pow(saturate(cos(t * 38 - side * 6)), 6);
        s.base_color *= (0.56 + 0.72 * t) * (1 + 0.35 * vein);
    }
    s.metallic = 0;
    s.roughness = lerp(0.7, 1, saturate(2 * k.fade));
    s.foliage = k.fade < 0.99;
    s.veined = false;
    s.cloth = false;
    s.through = 1;
    s.geo = up;
    s.round = s.normal;
    s.bend = 0;
#ifdef WIND
    s.base_color *= k.sheen;
#endif
    return s;
}

float3 shadeGrass(Grass g, GrassBlade k, float3 p, float3 face, float3 round, float t, float3 eye, float contact) {
    return shade(grassSurface(g, k, p, face, round, t, eye), eye, float2(contact, 1), lerp(SPECULAR, 0, k.fade), 1, true);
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
