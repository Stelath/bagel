// Grass blades from grassgen.slang's lists, drawn twice as the terrain is: in the visibility pass with fs_id, which
// writes GRASS_ID, and in the forward pass after the resolve, where fs_main shades the pixels whose depth it equals.
// A blade is a quadratic Bezier strip (Jahrmann and Wimmer 2017, "Responsive Real-Time Grass Rendering for General
// 3D Scenes"), tapered to its tip, of 7, 3 or 1 segments by its level: `Grass.batch` blades an instance, the level
// in the index's high bits. Its normals are turned across the blade, so it reads round, and towards the ground's up
// (Ghost of Tsushima's grass, GDC 2021). Towards where grass ends blades take the ground layer's mean colour, the
// ground's normal and its light, then shrink (`grassBlend`, GRASS_SHRINK), so no line shows at the end.
import shared;
import lighting;

ConstantBuffer<View> view;
ConstantBuffer<Grass> grass;
StructuredBuffer<uint4> blades;
// Last but the sky's: only fs_main reads it, so the id pipeline binds the ones above alone.
Texture2D<float4> contact; // r the sun's visibility in screen space, contact.slang's

static const uint SEGMENTS[3] = { 7, 3, 1 };
/// Metres across, the mean blade's, near the eye; past `Grass.near` blades widen as they thin.
static const float WIDTH = 0.012;
/// How far normals turn across the blade at its edges, and towards up.
static const float ROUND = 0.6;
static const float UP = 1;
/// At the root, the share of the blade's colour, and of the sky's light, that the sward around it lets through.
static const float ROOT_COLOUR = 0.6;
static const float ROOT_SKY = 0.25;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float3 face : FACE; // the blade's own normal, of the side the strip faces
    float3 round : ROUND; // what turns it across the blade, towards its edges
    float t : ALONG; // 0 at the root, 1 at the tip
    nointerpolation float fade : FADE;
    nointerpolation float hue : HUE;
    nointerpolation uint layer : LAYER;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint level = vid >> 16;
    uint s = SEGMENTS[level];
    uint per = 2 * s + 1;
    uint v = vid & 0xffff;
    uint4 b = blades[grass.first[level] + iid * grass.batch + v / per];
    v %= per;
    float3 root = asfloat(b.xyz);
    float h = float(b.w & 2047) / 1000;
    float angle = float((b.w >> 11) & 255) / 256 * 2 * PI;
    float fade = grassBlend(grass, length(root - view.eye.xyz));
    bool tip = v == 2 * s;
    float t = tip ? 1.0 : float(v / 2) / float(s);
    float side = tip ? 0.0 : ((v & 1) != 0 ? 1.0 : -1.0);
    float bend = 0.15 + 0.45 * hash01(b.xz, 12);
    float width = WIDTH * (0.7 + 0.6 * hash01(b.xz, 13)) * max(length(root - view.eye.xyz), grass.near) / grass.near;
    float3 up = float3(0, 1, 0);
    float3 lean = float3(cos(angle), 0, sin(angle));
    float3 across = float3(-lean.z, 0, lean.x);
    float3 p1 = root + up * h;
    // Wind enters here, moving the tip's control point; a moving blade will need motion vectors for the TAA.
    float3 p2 = root + up * (h * (1 - 0.5 * bend)) + lean * (h * bend);
    float3 p = (1 - t) * (1 - t) * root + 2 * t * (1 - t) * p1 + t * t * p2;
    float3 tangent = normalize(2 * (1 - t) * (p1 - root) + 2 * t * (p2 - p1));
    p += across * (side * 0.5 * width * (1 - t * t));
    VsOut o;
    o.position = mul(view.view_proj, float4(p, 1));
    o.world = p;
    o.face = normalize(cross(across, tangent));
    o.round = across * (side * ROUND);
    o.t = t;
    o.fade = fade;
    o.hue = hash01(b.xz, 14);
    o.layer = (b.w >> 19) & 7;
    return o;
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    // Reads every output, so this pipeline's vertex shader keeps them all and compiles to the same position as
    // fs_main's: with them dead, Metal's compiler placed 14% of a blade's pixels a little deeper, and fs_main lost them.
    float k = dot(input.world + input.face + input.round, 1) + input.t + input.fade + input.hue + float(input.layer);
    return k == -1e30 ? NO_ID : GRASS_ID;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    // Either side of the blade faces the eye, turned across it and towards up.
    float3 f = normalize(input.face);
    if (dot(f, view.eye.xyz - input.world) < 0) f = -f;
    float3 n = normalize(lerp(normalize(f + input.round + float3(0, UP, 0)), float3(0, 1, 0), input.fade));
    GrassLayer l = grass.layers[input.layer];
    float3 tint = lerp(float3(0.8, 0.95, 0.75), float3(1.15, 1.05, 0.85), input.hue);
    float3 base = l.colour.rgb * tint * lerp(ROOT_COLOUR, 1, input.t);
    Surface s;
    s.position = input.world;
    s.normal = normalize(n);
    s.base_color = lerp(base, l.far.rgb, input.fade);
    s.metallic = 0;
    s.roughness = 0.7;
    s.foliage = input.fade < 0.99;
    // The shadows' offset along the ground's up: a blade's own normal would push it out of thin shadows.
    s.geo = float3(0, 1, 0);
    float sky = lerp(lerp(ROOT_SKY, 1, input.t), 1, input.fade);
    return float4(shade(s, view.eye.xyz, contact.Load(int3(int2(input.position.xy), 0)).r, sky), 1);
}
