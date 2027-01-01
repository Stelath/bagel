import shared;

ConstantBuffer<View> view;
ConstantBuffer<Wind> last;
RWStructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes;
StructuredBuffer<BakedMesh> meshes;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint first = uint(view.wind.field.w);
    if (id.x < BEAT_KINDS * BEATS) {
        float4 now = beatOf(view.wind, id.x / BEATS, id.x % BEATS);
        Instance beat = { now.xyz, now.w, beatOf(last, id.x / BEATS, id.x % BEATS) };
        instances[2 * first + id.x] = beat;
    }
    if (id.x >= view.instance_total) return;
    float4 mw = meshes[meshOf(instance_meshes[id.x])].wind;
    if (!any(mw > 0)) return;
    WindAt a = windAt(view.wind, instances[id.x].position, mw.x);
    WindAt was = windAt(last, instances[id.x].position, mw.x);
    Instance stood = { float3(a.lean, a.bob), mw.x > LIMP ? 1.0 : 0.0, float4(was.lean, was.bob, 0) };
    instances[first + id.x] = stood;
}
