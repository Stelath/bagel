// The self-test's forward reference for the resolve: draws the same pair lists as shaders/visibility.slang, but
// shades every fragment as it is rasterised, with the hardware's derivatives. And the sky behind them.
import shared;
import lighting;
import shading;
import sky;

ConstantBuffer<View> view;
ConstantBuffer<List> list;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<Material> materials;
// Each kind's arrays by size class: base colours (sRGB), normal maps, metallic-roughness.
Texture2DArray<float4> b0, b1, b2, b3;
Texture2DArray<float4> n0, n1, n2, n3;
Texture2DArray<float4> r0, r1, r2, r3;
SamplerState material_sampler;

struct VsOut {
    float4 position : SV_Position;
    float3 world : POSITION;
    float3 place : PLACE;
    float3 normal : NORMAL;
    float2 uv : TEXCOORD;
    nointerpolation uint material : MATERIAL;
    nointerpolation uint dither : DITHER;
    nointerpolation float4 origin : ORIGIN;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOut o;
    o.position = float4(0, 0, 0, 1);
    o.world = 0;
    o.place = 0;
    o.normal = float3(0, 1, 0);
    o.uv = 0;
    o.origin = 0;
    Pair p = draws[list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid)];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    o.material = materialIndex(cl);
    o.dither = p.cluster >> 28;
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[p.instance];
    Vertex v = vertices[indices[cl.index_offset + vid]];
    o.origin = float4(inst.position, inst.scale);
    o.place = v.position * inst.scale;
    o.world = inst.position + rotate(inst.rotation, v.position) * inst.scale;
    o.position = mul(view.view_proj, float4(o.world, 1.0));
    o.normal = rotate(inst.rotation, v.normal);
    o.uv = float2(v.u, v.v);
    return o;
}

[shader("fragment")]
float4 fs_main(VsOut input, bool front : SV_IsFrontFace) : SV_Target {
    if (bayer(uint2(input.position.xy)) < input.dither) discard;
    Material m = materials[input.material];
    float2 uv_dx = ddx(input.uv);
    float2 uv_dy = ddy(input.uv);
    if (materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, input.uv, uv_dx, uv_dy).a * m.base_color_factor.a < m.alpha_cutoff) discard;
    Surface s = surfaceOf(m, input.place, input.world, input.normal, !front, input.uv, uv_dx, uv_dy, ddx(input.world), ddy(input.world),
                                b0, b1, b2, b3, n0, n1, n2, n3, r0, r1, r2, r3, material_sampler);
    if (s.foliage) s.base_color *= leafTint(input.origin.xyz);
    float crown = s.foliage ? crownExposure(s.position, input.origin) : 1;
    return float4(shade(s, view.eye.xyz, 1, 1, crown), 1);
}

[shader("vertex")]
float4 vs_sky(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_sky(float4 position : SV_Position) : SV_Target {
    return float4(skyBehind(viewRay(view, position.xy)), 1);
}
