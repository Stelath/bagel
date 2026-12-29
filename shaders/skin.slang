// Light under skin, after the resolve. `fs_light` takes from each pixel of skin its shine and its colour, which leaves the
// light that fell on it; `fs_spread` gathers that light from about each pixel as far as skin carries it, further the redder,
// and adds what this changes. A pixel is skin where the scene's alpha is 1/2 and less, by its shine (shaders/people.slang).
// The profile is Burley's (Christensen and Burley 2015), gathered over distances in space, not on the picture.
import shared;
import fromdepth;

ConstantBuffer<View> view;
Texture2D<float4> picture; // the scene, for `fs_spread` `fs_light`'s: rgb the light, a the share of `REACH` the red goes, 0 off the skin
Texture2D<float> depth;
Texture2D<uint> ids;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<Material> materials;
Texture2DArray<float4> b0, b1, b2, b3;
SamplerState material_sampler;

/// Metres `d` of the profile has for a colour that goes as far as `Finish.skin` can say. Light comes out 2.5 of them away on
/// average: by half of it 1 mm in red, 0.35 in green and 0.18 in blue, near what d'Eon and Luebke (2007) measured.
static const float REACH = 0.0008;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// The colour of the skin at a pixel that shows some, and in a how far light goes in it, as `Finish.skin` has red's.
float4 skinAt(float2 position) {
    uint id = ids.Load(int3(int2(position), 0));
    Pair p = draws[id >> 7];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    Instance inst = instances[p.instance];
    uint first = cl.index_offset + (id & 127) * 3;
    Material m = materials[materialIndex(cl)];
    float4 c[3];
    float2 uv[3];
    for (int k = 0; k < 3; k++) {
        Vertex v = standing(cl, vertices[indices[first + k]]);
        c[k] = projectRelative(view, (inst.position - view.eye.xyz) + rotate(inst.rotation, v.position) * inst.scale);
        uv[k] = float2(v.u, v.v);
    }
    float2 ndc = float2(position.x / view.size.x * 2 - 1, 1 - position.y / view.size.y * 2);
    Barycentrics b = barycentrics(c[0], c[1], c[2], ndc, view.size);
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, b.at.x * uv[0] + b.at.y * uv[1] + b.at.z * uv[2],
        b.dx.x * uv[0] + b.dx.y * uv[1] + b.dx.z * uv[2], b.dy.x * uv[0] + b.dy.y * uv[1] + b.dy.z * uv[2]) * m.base_color_factor;
    return float4(max(base.rgb, 0.004), m.skin.r);
}

[shader("fragment")]
float4 fs_light(float4 position : SV_Position) : SV_Target {
    float4 s = picture.Load(int3(int2(position.xy), 0));
    if (s.a <= 0 || s.a > 0.5) discard;
    float4 skin = skinAt(position.xy);
    return float4(max(s.rgb - (1 / s.a - 2), 0) / skin.rgb, skin.a);
}

static const uint TAPS = 20;

[shader("fragment")]
float4 fs_spread(float4 position : SV_Position) : SV_Target {
    int2 at = int2(position.xy);
    float4 own = picture.Load(int3(at, 0));
    if (own.a <= 0) discard;
    float3 here = relativeAt(view, at, depth.Load(int3(at, 0)));
    float pixel = length(here) / view.proj_px;
    float3 d = REACH * own.a * float3(1, 0.35, 0.18);
    if (3 * d.x < pixel) discard;
    float3 out = facingAt(at, here);
    // A spiral turned at random, which the anti-aliasing evens out, its rings as thick as red's profile puts light there.
    float turn = 2 * PI * frac(52.9829189 * frac(dot(position.xy + 5.588238 * float(view.frame & 63u), float2(0.06711056, 0.00583715))));
    float3 sum = 0;
    float3 weight = 0;
    for (uint i = 0; i < TAPS; i++) {
        // The profile's distribution the other way round (Golubev 2019), `u` the share of light further out.
        float u = 1 - (float(i) + 0.5) / float(TAPS);
        float g = 1 + 4 * u * (2 * u + sqrt(1 + 4 * u * u));
        float r = 3 * d.x * log((1 + pow(g, -1.0 / 3) + pow(g, 1.0 / 3)) / (4 * u));
        float angle = turn + 2.399963 * float(i);
        int2 q = clamp(at + int2(round(r / pixel * float2(cos(angle), sin(angle)))), int2(0), int2(view.size) - 1);
        float4 there = picture.Load(int3(q, 0));
        if (there.a <= 0) continue;
        float3 to = relativeAt(view, q, depth.Load(int3(q, 0))) - here;
        float far = sqrt(dot(to, to) + 0.04 * pixel * pixel);
        // Its light by the profile where it really is, over how often a tap falls there.
        float3 w = profile(far, d) / profile(max(r, 0.2 * pixel), d.xxx).x;
        // What lies far off this place's plane is the other side of a fold, or of a lip: no skin joins them that way.
        w *= saturate(1.5 - 2.5 * abs(dot(to, out)) / far);
        sum += w * there.rgb;
        weight += w;
    }
    if (weight.x <= 0) discard;
    float3 spread = sum / max(weight, 1e-6);
    // The additive blend keeps the larger alpha.
    return float4(skinAt(position.xy).rgb * (spread - own.rgb), 0);
}

/// Which way the surface at `at` faces, from the nearer of its neighbours each way.
float3 facingAt(int2 at, float3 here) {
    int2 last = int2(view.size) - 1;
    float3 e[4];
    for (int i = 0; i < 4; i++) {
        int2 q = clamp(at + int2(i == 0 ? 1 : i == 1 ? -1 : 0, i == 2 ? 1 : i == 3 ? -1 : 0), int2(0), last);
        e[i] = (relativeAt(view, q, depth.Load(int3(q, 0))) - here) * ((i & 1) == 0 ? 1 : -1);
    }
    float3 x = dot(e[0], e[0]) < dot(e[1], e[1]) ? e[0] : e[1];
    float3 y = dot(e[2], e[2]) < dot(e[3], e[3]) ? e[2] : e[3];
    return normalize(cross(x, y) + 1e-12);
}

/// Burley's, to a constant.
float3 profile(float r, float3 d) {
    return (exp(-r / d) + exp(-r / (3 * d))) / (d * r);
}
