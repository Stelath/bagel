// Clustered LOD selection: the culling pass of shaders/cull.slang, grown. Each instance that passes the
// frustum test walks its mesh's clusters and appends the ones to draw to a draw list. The CPU reference
// is src/render/lod.zig; keep the two the same rule.
import shared;

ConstantBuffer<Camera> camera;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters; // sorted by parent_error, largest first
RWStructuredBuffer<Pair> draws;
RWStructuredBuffer<ClusterArgs> args;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= camera.instance_total) return;
    Instance inst = instances[id.x];
    float3 centre = inst.position + rotate(inst.rotation, camera.bounds.xyz) * inst.scale;
    float radius = camera.bounds.w * inst.scale;
    for (int i = 0; i < 6; i++)
        if (dot(camera.planes[i].xyz, centre) + camera.planes[i].w < -radius) return;
    // No cluster of this instance is nearer than this, so it bounds every projected error from above.
    float nearest = max(length(centre - camera.eye.xyz) - radius, camera.near);
    for (uint c = 0; c < camera.cluster_count; c++) {
        Cluster cl = clusters[c];
        // Tested apart: FLT_MAX times anything overflows, and WGSL lets implementations assume no infinities.
        bool terminal = cl.parent_error >= FLT_MAX;
        if (!terminal && cl.parent_error * inst.scale * camera.proj_px / nearest <= camera.threshold_px) break;
        if (!terminal && pixels(camera, inst, cl.parent_sphere, cl.parent_error) <= camera.threshold_px) continue;
        if (pixels(camera, inst, cl.self_sphere, cl.self_error) > camera.threshold_px) continue;
        uint slot = args[0].pairs.add(1);
        if (slot >= camera.capacity) continue; // dropped; `pairs` past `capacity` reports it
        draws[slot].instance = id.x;
        draws[slot].cluster = c;
        args[0].draw.instance_count.add(1);
        args[0].triangles.add(cl.triangle_count);
    }
}
