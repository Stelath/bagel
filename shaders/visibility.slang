// The visibility pass: draws one pair list of shaders/select.slang, writing depth and one id per pixel (see
// NO_ID). Each pair is one instance of 384 indices that count from 0; the vertex shader pulls the pair, its
// cluster, the index and the vertex from storage buffers. Only the alpha-tested lists read a texture, and keep only
// their share of the ordered dither when the pair is in the band where the instance turns to voxels.
import shared;

ConstantBuffer<View> view;
ConstantBuffer<List> list;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
// Last, because only fs_alpha reads them: the opaque pipelines bind the bindings above alone.
StructuredBuffer<Material> materials;
// The base colours' arrays by size class (sRGB).
Texture2DArray<float4> b0, b1, b2, b3;
SamplerState material_sampler;

struct VsOut {
    float4 position : SV_Position;
    float2 uv : TEXCOORD;
    nointerpolation uint id : ID;
    nointerpolation uint material : MATERIAL;
    nointerpolation uint dither : DITHER;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOut o;
    o.position = float4(0, 0, 0, 1);
    o.uv = float2(0, 0);
    uint pair = list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid);
    o.id = pair << 7 | vid / 3;
    Pair p = draws[pair];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    o.material = materialIndex(cl);
    o.dither = p.cluster >> 28;
    // Every pair draws the most indices a cluster can have; the unused tail collapses to one point.
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[p.instance];
    Vertex v = vertices[indices[cl.index_offset + vid]];
    o.position = mul(view.view_proj, float4(inst.position + rotate(inst.rotation, v.position) * inst.scale, 1.0));
    o.uv = float2(v.u, v.v);
    return o;
}

[shader("fragment")]
uint fs_opaque(VsOut input) : SV_Target {
    return input.id;
}

[shader("fragment")]
uint fs_alpha(VsOut input) : SV_Target {
    if (bayer(uint2(input.position.xy)) < input.dither) discard;
    Material m = materials[input.material];
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, input.uv, ddx(input.uv), ddy(input.uv));
    if (base.a * m.base_color_factor.a < m.alpha_cutoff) discard;
    return input.id;
}

/// The sun's shadow maps (src/render/shadow.zig): depth only.
[shader("fragment")]
void fs_shadow(VsOut input) {}

[shader("fragment")]
void fs_shadow_alpha(VsOut input) {
    if (bayer(uint2(input.position.xy)) < input.dither) discard;
    Material m = materials[input.material];
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, input.uv, ddx(input.uv), ddy(input.uv));
    if (base.a * m.base_color_factor.a < m.alpha_cutoff) discard;
}
