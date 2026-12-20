// The visibility pass: draws one pair list of shaders/select.slang, writing depth and one id per pixel (see
// NO_ID). Each pair is one instance of its list's most indices, counting from 0; the vertex shader pulls the pair, its
// cluster, the index and the vertex from storage buffers. Only the alpha-tested lists read a texture, and keep only
// their share of the ordered dither when the pair is in the band where the instance turns to voxels. Built again with
// WIND, whose vertex shader moves each vertex in the wind (`windOffset`) and reads the materials for it.
import shared;

ConstantBuffer<View> view;
ConstantBuffer<List> list;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
// Last, because only fs_alpha reads them: the opaque pipelines bind the bindings above alone, and the materials too with
// WIND.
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
    // Every pair draws the most indices a cluster of its list can have; the unused tail collapses to one point.
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[p.instance];
    Vertex v = vertices[indices[cl.index_offset + vid]];
#ifdef WIND
    float3 world = inst.position + rotate(inst.rotation, v.position) * inst.scale;
    if (windStrength(view.wind, inst.position) > 0) {
        float4 r = materials[o.material].wind;
        if (any(r > 0)) world += windOffset(view.wind, windAt(view.wind, inst.position), r, v.position * inst.scale);
    }
    o.position = mul(view.view_proj, float4(world, 1.0));
#else
    o.position = mul(view.view_proj, float4(inst.position + rotate(inst.rotation, v.position) * inst.scale, 1.0));
#endif
    o.uv = float2(v.u, v.v);
    return o;
}

/// The alpha test's cutoff at `pixel`: the material's, or with `view.frame` set, hashed by pixel and frame within half
/// its distance to 0 or 1 of it, so the edges of what passes resolve to coverage over frames (Wyman and McGuire 2017).
float cutoffAt(float cutoff, uint2 pixel) {
    if (view.frame == 0) return cutoff;
    uint h = pixel.x * 0x8da6b343u ^ pixel.y * 0xd8163841u ^ view.frame * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return cutoff + (float(h >> 8) / 16777216.0 - 0.5) * min(cutoff, 1 - cutoff);
}

[shader("fragment")]
uint fs_opaque(VsOut input) : SV_Target {
    return input.id;
}

[shader("fragment")]
uint fs_alpha(VsOut input) : SV_Target {
    if ((bayer(uint2(input.position.xy)) ^ view.dither) < input.dither) discard;
    Material m = materials[input.material];
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, input.uv, ddx(input.uv), ddy(input.uv));
    if (base.a * m.base_color_factor.a < cutoffAt(m.alpha_cutoff, uint2(input.position.xy))) discard;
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
