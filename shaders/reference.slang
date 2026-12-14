// The self-test's forward reference for the resolve: draws the same pair lists as shaders/visibility.slang, but
// shades every fragment as it is rasterised, with the hardware's derivatives. And the sky behind them.
import shared;
import lighting;
import sky;

ConstantBuffer<View> view;
ConstantBuffer<List> list;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<Material> materials;
Texture2DArray<float4> base_colors; // sRGB
Texture2DArray<float4> normals;
Texture2DArray<float4> metallic_roughness;
SamplerState material_sampler;

struct VsOut {
    float4 position : SV_Position;
    float3 world : POSITION;
    float3 normal : NORMAL;
    float2 uv : TEXCOORD;
    nointerpolation uint material : MATERIAL;
    nointerpolation uint dither : DITHER;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOut o;
    o.position = float4(0, 0, 0, 1);
    o.world = 0;
    o.normal = float3(0, 1, 0);
    o.uv = 0;
    Pair p = draws[list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid)];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    o.material = materialIndex(cl);
    o.dither = p.cluster >> 28;
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[p.instance];
    Vertex v = vertices[indices[cl.index_offset + vid]];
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
    if (base_colors.Sample(material_sampler, float3(input.uv, m.base_color_texture)).a * m.base_color_factor.a < m.alpha_cutoff) discard;
    Surface s = materialSurface(m, input.world, input.normal, !front, input.uv, ddx(input.uv), ddy(input.uv), ddx(input.world), ddy(input.world),
                                base_colors, normals, metallic_roughness, material_sampler);
    return float4(shade(s, view.eye.xyz), 1);
}

[shader("vertex")]
float4 vs_sky(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_sky(float4 position : SV_Position) : SV_Target {
    return float4(skyRadiance(viewRay(view, position.xy)), 1);
}
