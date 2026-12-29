// Grass blades from grassgen.slang's lists, drawn twice as the terrain is: in the visibility pass with fs_id, which
// writes GRASS_ID, and in the forward pass after the resolve, where fs_main shades the pixels whose depth it equals.
// A blade is a quadratic Bezier strip (Jahrmann and Wimmer 2017, "Responsive Real-Time Grass Rendering for General
// 3D Scenes"), tapered to its tip, of 7, 3 or 1 segments by its level: `Grass.batch` blades an instance, the level
// in the index's high bits. Its normals are turned across the blade, so it reads round, and towards the ground's up
// (Ghost of Tsushima's grass, GDC 2021). Towards where grass ends blades take the ground layer's mean colour, the
// ground's normal and its light, then shrink (`grassBlend`, GRASS_SHRINK), so no line shows at the end. The near
// level is lit per pixel; the others, a few pixels wide, take grasslight.slang's light at their root and tip, as
// shading each pixel of so thin a triangle cost four times its pixels.
import shared;
import lighting;
import sky;
import blade;
import shading;

ConstantBuffer<View> view;
ConstantBuffer<Grass> grass;
StructuredBuffer<uint4> blades;
StructuredBuffer<uint4> light; // grasslight.slang's, from `Grass.first[1]` on
// Last but the sky's: only fs_main reads it, so the id pipeline binds the ones above alone.
Texture2D<float4> contact; // r the sun's visibility in screen space, contact.slang's

static const uint SEGMENTS[3] = { 7, 3, 1 };

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float3 lit : LIT; // the light of the levels lit per blade
#ifdef WIND
    float motion : MOTION;
#endif
    float t : ALONG; // 0 at the root, 1 at the tip
    float side : SIDE; // -1 at one edge, 1 at the other
    nointerpolation uint blade : BLADE; // its index, past `Grass.first[1]` for the levels lit per blade
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint level = vid >> 16;
    uint s = SEGMENTS[level];
    uint per = 2 * s + 1;
    uint v = vid & 0xffff;
    uint index = grass.first[level] + iid * grass.batch + v / per;
    v %= per;
    GrassBlade k = grassBlade(grass, blades[index], view.eye.xyz);
    bool tip = v == 2 * s;
    float t = tip ? 1.0 : float(v / 2) / float(s);
    float side = tip ? 0.0 : ((v & 1) != 0 ? 1.0 : -1.0);
    VsOut o;
    float3 face;
    // Reserve four pairs for the head up close. Bend the stem once at the tip so the head stays round even during a
    // gust. In the middle distance the stem is far under a pixel wide: the whole blade is the head.
    bool flower = k.variant == BLADE_FLOWER && level < 2;
    uint stem = level == 0 ? 3 : 0;
    float along = flower && v / 2 >= stem ? 1 : flower ? float(v / 2) / 3 : t;
    float3 p = grassAlong(k, along, face);
#ifdef WIND
    o.motion = along * along;
#endif
    float width = k.width * (1 - t * t);
    if (k.variant == BLADE_ROSETTE) width = k.width * (level == 2 ? 0.68 : 0.06 + 3.8 * t * (1 - t) * (0.95 + 0.05 * sin(t * 38)));
    float3 across = k.across;
    if (flower) {
        // Tilt the bloom with the stem. Adjacent pairs form an oval
        // instead of stretching the last blade triangle across the head.
        bool mixed = grass.layers[k.layer].flowers.w > 0;
        bool plume = !mixed && seedPlume(k.root.xz);
        float large = mixed ? 0.4 : (0.6 + 1.1 * k.hue) * flowerValley(k.root.xz);
        float head = min(k.height * 0.14, (0.030 + 0.018 * k.hue) * (1 + large)) * clamp(k.width / 0.030, 1, 3);
        width = 0.003;
        if (v / 2 >= stem) {
            float row = float(v / 2 - stem) / float(s - stem);
            float offset = row * 2 - 1;
            float3 axis = normalize(float3(k.lean.x, plume ? 3 : 0.45 + 0.8 * k.hue, k.lean.z));
            p += axis * (offset * head * (plume ? 1.9 : 0.5));
            width = max(0.003, head * (plume ? 0.55 : 1) * sqrt(saturate(1 - offset * offset)));
            t = level == 0 ? 0.72 + row * 0.28 : 1;
        } else t *= 0.38;
    }
    p += across * (side * 0.5 * width);
    o.position = projectRelative(view, p - view.eye.xyz);
    o.world = p;
    o.t = t;
    o.side = side;
    o.lit = 0;
    if (level > 0) {
        uint4 l = light[index - grass.first[1]];
        o.lit = lerp(float3(unpackHalf(l.x), unpackHalf(l.x >> 16), unpackHalf(l.y)), float3(unpackHalf(l.z), unpackHalf(l.z >> 16), unpackHalf(l.w)), k.variant == BLADE_FLOWER && level == 2 ? t * 0.18 : t);
    }
    o.blade = index;
    return o;
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    // Reads every output, so this pipeline's vertex shader keeps them all and compiles to the same position as
    // fs_main's: with them dead, Metal's compiler placed 14% of a blade's pixels a little deeper, and fs_main lost them.
    float k = dot(input.world + input.lit, 1) + input.t + input.side + float(input.blade);
    uint id = GRASS_ID;
#ifdef WIND
    id |= input.blade | (uint(round(saturate(input.motion) * 63)) << 20);
#endif
    return k == -1e30 ? NO_ID : id;
}

[shader("fragment")]
Shaded fs_main(VsOut input) : SV_Target {
#ifndef RAW
    if (input.blade >= grass.first[1]) return shaded(input.lit);
#endif
    GrassBlade k = grassBlade(grass, blades[input.blade], view.eye.xyz);
    float3 face;
    grassAlong(k, input.t, face);
#ifdef RAW
    if (input.blade >= grass.first[1]) {
        Surface s = grassSurface(grass, k, input.world, face, k.across * (input.side * ROUND), input.t, view.eye.xyz);
#ifdef WEATHER
        wet(s.base_color, s.roughness, 0, s.foliage, s.normal.y);
#endif
        guide(s.base_color, 0, s.roughness, s.normal, normalize(view.eye.xyz - input.world));
        return shaded(input.lit);
    }
#endif
    float c = contact.SampleLevel(sky_sampler, input.position.xy / view.size, 0).r;
    return shaded(shadeGrass(grass, k, input.world, face, k.across * (input.side * ROUND), input.t, view.eye.xyz, c));
}
