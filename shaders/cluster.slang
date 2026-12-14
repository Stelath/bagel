// Draws the pairs of shaders/select.slang: each pair is one instance of `cluster_indices` indices that count
// from 0, and the vertex shader pulls the pair, its cluster, the index and the vertex from storage buffers.
import shared;

ConstantBuffer<Camera> camera;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<Material> materials; // every baked mesh's, this mesh's from camera.material_base on
Texture2DArray<float4> base_colors; // sRGB
Texture2DArray<float4> normals;
Texture2DArray<float4> metallic_roughness;
SamplerState material_sampler;

struct VsOut {
    float4 position : SV_Position;
    float3 normal : NORMAL;
    float2 uv : TEXCOORD;
    nointerpolation uint material : MATERIAL;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOut o;
    o.position = float4(0, 0, 0, 1);
    o.normal = float3(0, 1, 0);
    o.uv = float2(0, 0);
    o.material = 0;
    Pair pair = draws[iid];
    Cluster cl = clusters[pair.cluster];
    // Every pair draws the most indices a cluster can have; the unused tail collapses to one point.
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[pair.instance];
    Vertex v = vertices[indices[cl.index_offset + vid]];
    o.position = mul(camera.view_proj, float4(inst.position + rotate(inst.rotation, v.position) * inst.scale, 1.0));
    o.normal = rotate(inst.rotation, v.normal);
    o.uv = float2(v.u, v.v);
    o.material = camera.material_base + materialIndex(cl);
    return o;
}

// Drawn without back-face culling; a back face of a two-sided material shades with its normal flipped.
[shader("fragment")]
float4 fs_main(VsOut input, bool front : SV_IsFrontFace) : SV_Target {
    Material m = materials[input.material];
    float4 base = base_colors.Sample(material_sampler, float3(input.uv, m.base_color_texture)) * m.base_color_factor;
    if (base.a < m.alpha_cutoff) discard;
    float3 normal = normalize(input.normal) * (front || m.two_sided == 0 ? 1.0 : -1.0);
    float light = saturate(dot(normal, normalize(float3(0.4, 0.8, 0.3)))) * 0.8 + 0.2;
    // WebGPU's automatic layout leaves out textures a shader never reads, so the two arrays part 2 shades
    // with are read at their 1x1 level until then. Both reads are at most 1, so the alpha stays 1.
    float unused = normals.SampleLevel(material_sampler, float3(0, 0, m.normal_texture), 16).a *
                   metallic_roughness.SampleLevel(material_sampler, float3(0, 0, m.metallic_roughness_texture), 16).a;
    return float4(base.rgb * light, max(unused, 1.0));
}
