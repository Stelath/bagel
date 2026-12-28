// The wind each instance stands in this frame (`windAt`), worked out once for all its vertices and pixels: `windStood` reads it.
// It lies in `instances` past the instances themselves, from `Wind.field.w` on, so whatever has those has it.
import shared;

ConstantBuffer<View> view;
RWStructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes;
StructuredBuffer<BakedMesh> meshes;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= view.instance_total) return;
    float4 mw = meshes[meshOf(instance_meshes[id.x])].wind;
    if (!any(mw > 0)) return;
    WindAt a = windAt(view.wind, instances[id.x].position, mw.x);
    Instance stood = { float3(a.lean, a.bob), mw.x > LIMP ? 1.0 : 0.0, float4(0) };
    instances[uint(view.wind.field.w) + id.x] = stood;
}
