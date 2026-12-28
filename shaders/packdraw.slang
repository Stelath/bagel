// Draws loose ground (src/render/pack.zig): squares of a grid, finer the nearer, each vertex on its way to the next coarser
// one's place before that takes over. Its look comes from its shape: hollows that hide their floors, the sun across tracks,
// and a surface as fine as it is broken up.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import pack;

ConstantBuffer<View> view;
ConstantBuffer<Pack> pack;
Texture2D<float> heights;
Texture2D<float4> shape;
Texture2D<float4> farther;
SamplerState wrapped;
StructuredBuffer<float4> nodes; // xy world x and z of the first corner, z metres between vertices, w how far off the next coarser takes over

/// Mirrored by `quads` in src/render/pack.zig.
static const uint QUADS = 32;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    float4 n = nodes[iid];
    float2 g = float2(float(vid % (QUADS + 1)), float(vid / (QUADS + 1)));
    float2 xz = n.xy + g * n.z;
    float turn = saturate((length(xz - view.eye.xz) / n.w - 0.7) / 0.25);
    xz -= frac(g / 2) * 2 * turn * n.z;
    xz = clamp(xz, pack.ground.xy, pack.ground.xy + (float2(pack.size) - 1) * pack.ground.z);
    VsOut o;
    o.world = float3(xz.x, laidAt(heights, pack, xz).x + lieAt(shape, farther, pack, xz).height, xz.y);
    o.position = projectRelative(view, o.world - view.eye.xyz);
    return o;
}

/// The terrain's id, so that the resolve leaves its pixels to fs_main and light is gathered on it as on ground.
[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    return TERRAIN_ID;
}

/// Metres the grain of the surface stands up at `at`, of what is no smaller than `least` metres; broken ground is lumpy.
float grainOf(float3 at, float churned, float pressed, float least) {
    float2 xz = at.xz + at.y * float2(0.8, -0.6); // so that it does not stretch down walls
    float h = 0;
    float a = lerp(pack.uneven, max(0.012, pack.uneven), churned) * (1 - 0.75 * pressed);
    float across = 0.075;
    [unroll] for (uint i = 0; i < 4; i++) {
        float w = saturate(across / max(least, 1e-5) * 0.4 - 0.6);
        if (w > 0) h += w * a * valueNoise(xz / across + 7.3 * float(i), 65536, 90 + i);
        across *= 0.43;
        a *= 0.52;
    }
    return h;
}

/// Over the undisturbed surface, for what looks across the ground.
float topAt(float2 xz) {
    return shape.SampleLevel(wrapped, xz / (pack.cell * float(PACK_SIDE)), 0).x;
}

[shader("fragment")]
Shaded fs_main(VsOut input) : SV_Target {
    float3 p = input.world;
    float away = length(p - view.eye.xyz);
    float least = away / view.proj_px;
    float3 laid = laidAt(heights, pack, p.xz);
    Lie l = lieAt(shape, farther, pack, p.xz);
    float e = max(0.0015, least);
    float2 slope = laid.yz + l.slope;
    float h = grainOf(p, l.churned, l.pressed, e);
    float2 fine = float2(grainOf(p + float3(e, slope.x * e, 0), l.churned, l.pressed, e), grainOf(p + float3(0, slope.y * e, e), l.churned, l.pressed, e)) - h;
    float3 n = normalize(float3(-slope.x, 1, -slope.y));
    float3 sun = sky.sun_direction.xyz;
    float open = 1;
    float lit = 1;
    float near = inFine(pack, p.xz);
    if (near > 0) {
        // The sky over the walls about it, at two distances each way.
        float seen = 0;
        [unroll] for (uint k = 0; k < 8; k++) {
            float s, c;
            sincos((float(k) + 0.5 * float(k & 1)) * PI / 4, s, c);
            float up = 0;
            [unroll] for (uint j = 0; j < 2; j++) {
                float r = j == 0 ? 0.035 : 0.13;
                up = max(up, (topAt(p.xz + float2(c, s) * r) - l.height) / r);
            }
            seen += 1 / (1 + up * up) / 8;
        }
        open = lerp(1, seen, near);
        if (sun.y > 0 && dot(n, sun) > 0) {
            float run = max(length(sun.xz), 1e-4);
            float rise = sun.y / run - dot(laid.yz, sun.xz / run);
            float hidden = 0;
            [loop] for (uint i = 1; i <= 18; i++) {
                float t = 0.75 * float(i * i) / 324.0;
                hidden = max(hidden, (topAt(p.xz + sun.xz / run * t) - l.height - h - rise * t - 0.002) / (0.003 + 0.0093 * t));
            }
            lit = 1 - near * saturate(hidden);
        }
    }
    float2 about = nearShadow(input.position.xy);
    Surface s;
    s.position = p;
    s.normal = normalize(float3(-slope.x - fine.x / e, 1, -slope.y - fine.y / e));
    s.base_color = pack.look.rgb;
    s.metallic = 0;
    s.roughness = pack.look.w;
    s.foliage = false;
    s.veined = false;
    s.cloth = false;
    s.through = 1;
    s.geo = n;
    s.round = n;
    s.bend = 0;
    // In a hollow the sun on its other walls lights it too.
    uint cascade;
    float3 thrown = 0;
    if (open < 0.98 && sun.y > 0 && shadow.show < SHOW_COLOUR) thrown = s.base_color * s.base_color / PI * sky.sun_illuminance.rgb * ((1 - open) * 0.45 * about.x * sunVisibility(p, n, cascade));
    return shaded(shade(s, view.eye.xyz, float2(lit, open) * about, 1) + thrown);
}
