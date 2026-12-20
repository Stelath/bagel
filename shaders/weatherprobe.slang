// The self-test's probe of the fog (src/render/weathertest.zig): shaders/air.slang's `fogDepth` over given layers,
// eyes, directions and lengths.
import air;

struct Case {
    float4 layer; // density, base, falloff
    float4 eye; // w: the length, metres
    float4 dir;
}

StructuredBuffer<Case> cases; // a whole number of workgroups of them
RWStructuredBuffer<float> results;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    Case c = cases[id.x];
    results[id.x] = fogDepth(c.layer, c.eye.xyz, c.dir.xyz, c.eye.w);
}
