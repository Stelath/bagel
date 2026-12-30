import air;

struct Case {
    float4 layer;
    float4 eye;
    float4 dir;
}

StructuredBuffer<Case> cases;
RWStructuredBuffer<float> results;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    Case c = cases[id.x];
    results[id.x] = fogDepth(c.layer, c.eye.xyz, c.dir.xyz, c.eye.w);
}
