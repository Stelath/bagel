// Draws the pairs of shaders/select.slang: each pair is one instance of `cluster_indices` indices that count
// from 0, and the vertex shader pulls the pair, its cluster, the index and the vertex from storage buffers.
import shared;

ConstantBuffer<Camera> camera;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;

struct VsOut {
    float4 position : SV_Position;
    float3 normal : NORMAL;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOut o;
    o.position = float4(0, 0, 0, 1);
    o.normal = float3(0, 1, 0);
    Pair pair = draws[iid];
    Cluster cl = clusters[pair.cluster];
    // Every pair draws the most indices a cluster can have; the unused tail collapses to one point.
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[pair.instance];
    Vertex v = vertices[indices[cl.index_offset + vid]];
    o.position = mul(camera.view_proj, float4(inst.position + rotate(inst.rotation, v.position) * inst.scale, 1.0));
    o.normal = rotate(inst.rotation, v.normal);
    return o;
}

// Drawn without back-face culling, so a back face shades with its normal flipped.
[shader("fragment")]
float4 fs_main(VsOut input, bool front : SV_IsFrontFace) : SV_Target {
    float3 normal = normalize(input.normal) * (front ? 1.0 : -1.0);
    float light = saturate(dot(normal, normalize(float3(0.4, 0.8, 0.3)))) * 0.8 + 0.2;
    return float4(light, light, light, 1.0);
}
