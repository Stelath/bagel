import shared;

ConstantBuffer<Camera> camera;
StructuredBuffer<Instance> instances;
RWStructuredBuffer<uint> visible;
RWStructuredBuffer<DrawArgs> args;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= camera.instance_total) return;
    Instance inst = instances[id.x];
    if (inst.scale == 0) return;
    float3 centre = inst.position + rotate(inst.rotation, camera.bounds.xyz) * inst.scale;
    float radius = camera.bounds.w * inst.scale;
    for (int i = 0; i < 6; i++)
        if (dot(camera.planes[i].xyz, centre) + camera.planes[i].w < -radius) return;
    uint slot = args[0].instance_count.add(1);
    visible[slot] = id.x;
}
