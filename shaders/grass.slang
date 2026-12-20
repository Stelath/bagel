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
    // Reserve the last two pairs for the head. Bend its stem only
    // once at the tip so the head stays round even during a gust.
    bool flower = k.variant == 2 && level < 2;
    float along = flower ? min(1, float(v / 2) / max(1.0, float(s) - 2)) : t;
    float3 p = grassAlong(k, along, face);
    if (view.wind.field.y > 0) {
        float wave = dot(k.root.xz - view.wind.flutter.zw, float2(0.41, 0.26));
        float push = (0.24 + 0.12 * sin(wave) + 0.06 * view.wind.wave.x) * min(view.wind.field.y, 1.5);
        p.xz += view.wind.field.xz * (push * along * along * k.height * (1 - k.fade));
    }
    float width = k.width * (1 - t * t);
    float3 across = k.across;
    if (flower) {
        // A narrow stalk opening into a flared head at the penultimate pair of vertices.
        float2 eye = view.eye.xz - k.root.xz;
        if (dot(eye, eye) > 1e-6) across = normalize(float3(-eye.y, 0, eye.x));
        float head = min(k.height * 0.12, 0.035 + 0.015 * k.hue);
        width = 0.004;
        if (v / 2 >= s - 2) {
            float row = float(v / 2) - float(s - 2);
            p.y += (row - 1) * head * 0.42;
            width = row == 0 ? 0.004 : head;
            // Keep the whole stalk green, including the long mid-distance triangle.
            t = row == 0 ? 0.12 : 1;
        } else t *= 0.38;
    }
    p += across * (side * 0.5 * width);
    o.position = mul(view.view_proj, float4(p, 1));
    o.world = p;
    o.t = t;
    o.side = side;
    o.lit = 0;
    if (level > 0) {
        uint4 l = light[index - grass.first[1]];
        o.lit = lerp(float3(unpackHalf(l.x), unpackHalf(l.x >> 16), unpackHalf(l.y)), float3(unpackHalf(l.z), unpackHalf(l.z >> 16), unpackHalf(l.w)), k.variant == 2 && level == 2 ? t * 0.18 : t);
    }
    o.blade = index;
    return o;
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    // Reads every output, so this pipeline's vertex shader keeps them all and compiles to the same position as
    // fs_main's: with them dead, Metal's compiler placed 14% of a blade's pixels a little deeper, and fs_main lost them.
    float k = dot(input.world + input.lit, 1) + input.t + input.side + float(input.blade);
    return k == -1e30 ? NO_ID : GRASS_ID;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    if (input.blade >= grass.first[1]) return float4(input.lit, 1);
    GrassBlade k = grassBlade(grass, blades[input.blade], view.eye.xyz);
    float3 face;
    grassAlong(k, input.t, face);
    float c = contact.SampleLevel(sky_sampler, input.position.xy / view.size, 0).r;
    return float4(shadeGrass(grass, k, input.world, face, k.across * (input.side * ROUND), input.t, view.eye.xyz, c), 1);
}
