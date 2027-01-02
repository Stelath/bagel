import cascade;
RWStructuredBuffer<uint4> mass;
#ifndef CLEAR
RWStructuredBuffer<Atomic<uint>> active;
RWStructuredBuffer<Atomic<uint>> args;
RWStructuredBuffer<float2> pressure;
[format("rgba16f")] WTexture3D<float4> before;
#endif

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
#ifndef CLEAR
    uint4 value=mass[id.x];
    float density=value.x/256.0;
    before.Store(jetCell(id.x),float4(float3(asint(value.yzw))/256,density));
    pressure[id.x]=0;
    if(density>0.27) {
        uint i=active[0].add(1);
        active[i+1].store(id.x);
        if((i&63)==0) args[0].add(1);
    }
#endif
    mass[id.x]=0;
}
