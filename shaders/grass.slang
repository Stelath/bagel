// TRIAL (milestone 11): grass blades from grassgen.slang's records, drawn as quadratic Bezier strips (Jahrmann and
// Wimmer 2017) with normals tilted across the blade so it reads round (Ghost of Tsushima, GDC 2021). fs_id writes
// GRASS_ID into the visibility buffer; fs_main shades the pixels it won afterwards, as the terrain does, or alone
// after the resolve, writing depth (the forward variant).
import shared;
import lighting;

struct GrassParams {
    float4 colour;
    float4 far_colour;
    float4 sun;
    float tile;
    float density;
    float near;
    float radius;
    float fade;
    float height;
    float width;
    float lod1;
    float lod2;
    uint rule;
    uint layer;
    uint capacity;
    uint tiles;
    float shadow_len;
    uint shadow_steps;
    uint batch; // blades per drawn instance
};

struct Blade {
    float4 root;
    float4 shape;
};

struct Lod {
    uint base;
    uint segments;
    uint _p0, _p1;
};

ConstantBuffer<View> view;
ConstantBuffer<GrassParams> grass;
ConstantBuffer<Lod> lod;
StructuredBuffer<Blade> blades;
// Last but the sky's: only fs_main reads it.
Texture2D<float4> contact; // r: the sun's contact visibility, from contact.slang

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float t : ALONG;
    nointerpolation float fade : FADE;
    nointerpolation float hue : HUE;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint s = lod.segments;
    uint per = 2 * s + 1;
    Blade b = blades[lod.base + iid * grass.batch + vid / per];
    vid = vid % per;
    bool tip = vid >= 2 * s;
    float t = tip ? 1.0 : float(vid / 2) / float(s);
    float side = tip ? 0.0 : ((vid & 1) != 0 ? 1.0 : -1.0);
    float h = b.root.w;
    float bend = b.shape.z;
    float3 lean = float3(cos(b.shape.y), 0, sin(b.shape.y));
    float3 across = float3(-lean.z, 0, lean.x);
    float3 p0 = b.root.xyz;
    float3 p1 = p0 + float3(0, h, 0);
    float3 p2 = p0 + float3(0, h * (1 - 0.5 * bend), 0) + lean * (h * bend);
    float3 p = (1 - t) * (1 - t) * p0 + 2 * t * (1 - t) * p1 + t * t * p2;
    float3 tangent = normalize(2 * (1 - t) * (p1 - p0) + 2 * t * (p2 - p1));
    float w = b.shape.x * (1 - t * t);
    p += across * (side * 0.5 * w);
    float3 n = normalize(cross(across, tangent));
    n = normalize(n + across * (side * 0.6));
    // Where the grass ends, blades lie down in the ground's colour and normal (up, for meadows of gentle slope).
    n = normalize(lerp(n, float3(0, 1, 0), b.shape.w));
    VsOut o;
    o.position = mul(view.view_proj, float4(p, 1));
    o.world = p;
    o.normal = n;
    o.t = t;
    o.fade = b.shape.w;
    uint hh = asuint(b.root.x) * 0x8da6b343u ^ asuint(b.root.z) * 0xd8163841u;
    hh ^= hh >> 15;
    hh *= 0x846ca68bu;
    o.hue = float(hh >> 8) / 16777216.0;
    return o;
}

Surface bladeSurface(VsOut i) {
    float3 n = normalize(i.normal);
    float3 v = normalize(view.eye.xyz - i.world);
    if (dot(n, v) < 0 && i.fade < 0.99) n = -n;
    float3 base = grass.colour.rgb * lerp(float3(0.8, 0.95, 0.75), float3(1.15, 1.05, 0.85), i.hue);
    // Darker where blades crowd at the root, lighter towards the tip.
    base *= lerp(0.35, 1.0, i.t);
    base = lerp(base, grass.far_colour.rgb, i.fade);
    Surface s;
    s.position = i.world;
    s.normal = n;
    s.base_color = base;
    s.metallic = 0;
    s.roughness = 0.6;
    s.foliage = i.fade < 0.99;
    // The shadows' offset along the ground's up, not the blade's side: a side normal pushes blades out of thin shadows.
    s.geo = float3(0, 1, 0);
    return s;
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    return GRASS_ID;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    Surface s = bladeSurface(input);
    float c = grass.shadow_steps > 0 ? contact.Load(int3(int2(input.position.xy), 0)).r : 1.0;
    return float4(shadeContact(s, view.eye.xyz, c), 1);
}
