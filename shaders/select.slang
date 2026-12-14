// Clustered LOD selection over the geometry stream: every baked instance, of every baked mesh, in one dispatch.
// Each instance that passes the frustum test walks its mesh's clusters and appends the ones to draw to the pair
// list of their material's kind (see `listOf`). The CPU reference is src/render/lod.zig; keep the two the same rule.
import shared;

ConstantBuffer<View> view;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes; // the mesh of each instance
StructuredBuffer<BakedMesh> meshes;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;
RWStructuredBuffer<Pair> draws; // four lists of `view.stride` pairs
RWStructuredBuffer<ClusterArgs> args; // one per list

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= view.instance_total) return;
    Instance inst = instances[id.x];
    BakedMesh mesh = meshes[instance_meshes[id.x]];
    float3 centre = inst.position + rotate(inst.rotation, mesh.bounds.xyz) * inst.scale;
    float radius = mesh.bounds.w * inst.scale;
    for (int i = 0; i < 6; i++)
        if (dot(view.planes[i].xyz, centre) + view.planes[i].w < -radius) return;
    // No cluster of this instance is nearer than this, so it bounds every projected error from above.
    float nearest = max(length(centre - view.eye.xyz) - radius, view.near);
    for (uint c = mesh.cluster_base; c < mesh.cluster_base + mesh.cluster_count; c++) {
        Cluster cl = clusters[c];
        // Tested apart: FLT_MAX times anything overflows, and WGSL lets implementations assume no infinities.
        bool terminal = cl.parent_error >= FLT_MAX;
        if (!terminal && cl.parent_error * inst.scale * view.proj_px / nearest <= view.threshold_px) break;
        if (!terminal && pixels(view, inst, cl.parent_sphere, cl.parent_error) <= view.threshold_px) continue;
        if (pixels(view, inst, cl.self_sphere, cl.self_error) > view.threshold_px) continue;
        uint list = listOf(materials[materialIndex(cl)]);
        uint slot = args[list].pairs.add(1);
        if (slot >= view.capacity) continue; // dropped; `pairs` past `capacity` reports it
        draws[list * view.stride + slot].instance = id.x;
        draws[list * view.stride + slot].cluster = c;
        args[list].draw.instance_count.add(1);
        args[list].triangles.add(triangleCount(cl));
    }
}
