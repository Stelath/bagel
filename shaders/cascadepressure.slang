// Solve pressure only in occupied cells. Empty neighbours have zero pressure at the free surface.
// The uniform cell width cancels between divergence and gradient in this scaled pressure.
import cascade;
#ifdef APPLY
Texture3D<float4> before;
StructuredBuffer<float2> pressure;
[format("rgba16f")] WTexture3D<float4> after;
#else
StructuredBuffer<uint> active;
RWStructuredBuffer<float2> pressure;
#ifdef DIVERGENCE
Texture3D<float4> before;
float3 velocity(int3 c,float3 fallback) {
    float4 v=before.Load(int4(c,0));
    return v.w>0.12 ? v.xyz/v.w : fallback;
}
#endif
#endif

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
#ifdef APPLY
    uint i=id.x;
#else
    if(id.x>=active[0]) return;
    uint i=active[id.x+1];
#endif
    int3 c=int3(jetCell(i));
    bool edge=any(c<1)||any(c>=int3(JET)-1);
    uint y=JET.x, z=JET.x*JET.y;
#ifdef DIVERGENCE
    if(edge) return;
    float4 raw=before.Load(int4(c,0));
    float3 v=raw.xyz/raw.w;
    float divergence=0;
    [unroll] for(int k=0;k<3;k++) {
        int3 d=int3(k==0,k==1,k==2);
        divergence+=velocity(c+d,v)[k]-velocity(c-d,v)[k];
    }
    // Mild density correction at the lip, where particles would otherwise compress indefinitely.
    pressure[i]=float2(0,0.5*divergence-min(1.8,0.09*max(0,raw.w-18)));
#elif defined(APPLY)
    float4 v=before.Load(int4(c,0));
    if(!edge && v.w>0.27) {
        float3 grad=float3(pressure[i+1].x-pressure[i-1].x,pressure[i+y].x-pressure[i-y].x,pressure[i+z].x-pressure[i-z].x);
        v.xyz-=0.5*v.w*clamp(grad,-3,3);
    }
    after.Store(uint3(c),v);
#else
#ifdef BLACK
    const int parity=1;
#else
    const int parity=0;
#endif
    if(edge || ((c.x+c.y+c.z)&1)!=parity) return;
    float sum=pressure[i-1].x+pressure[i+1].x+pressure[i-y].x+pressure[i+y].x+pressure[i-z].x+pressure[i+z].x;
    float2 p=pressure[i];
    pressure[i].x=lerp(p.x,(sum-p.y)/6,1.44);
#endif
}
