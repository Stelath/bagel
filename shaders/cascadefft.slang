// Separable 128² inverse FFT. Material-space coordinates stretch with the jet. The two complex
// spectra carry surface elevation and its time derivative for crest breakup.
import shared;
import cascade;
ConstantBuffer<Basin> b;
#ifdef COLUMN
Texture2D<float4> rows;
#endif
[format("rgba16f")] WTexture2D<float4> field;
groupshared float4 scratch[128];

float4 spectrum(uint2 c) {
#ifdef COLUMN
    return rows.Load(int3(c.yx,0))*clamp(b.pool.y/4.2,0.3,2);
#else
    float2 k=float2(int2((c+64)&127)-64)*(2*PI/5.0);
    float w=length(k);
    if(w<0.01) return 0;
    float omega=sqrt(9.81*w+0.000074*w*w*w);
    float phase=2*PI*hash01(c,17)-b.pool.z*omega;
    // Directional Phillips spectrum, rejecting both waves larger than the patch and sub-pixel modes.
    float gaussian=sqrt(-2*log(max(0.00001,hash01(c,38))));
    float amplitude=gaussian*exp(-29/(w*w)-0.00016*w*w)*(0.17+0.83*pow(saturate(k.y/w),2))/(w*w);
    float2 h=amplitude*float2(cos(phase),sin(phase));
    return float4(h,omega*float2(h.y,-h.x));
#endif
}

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint lane=id.x&63;
    uint row=id.x>>6;
    scratch[reversebits(lane)>>25]=spectrum(uint2(lane,row));
    scratch[reversebits(lane+64)>>25]=spectrum(uint2(lane+64,row));
    GroupMemoryBarrierWithGroupSync();
    [unroll] for(uint halfSize=1;halfSize<128;halfSize*=2) {
        uint j=lane%halfSize;
        uint i=2*(lane-j)+j;
        float phase=PI*float(j)/float(halfSize);
        float4 a=scratch[i];
        float4 v=scratch[i+halfSize];
        float4 t=cos(phase)*v+sin(phase)*v.yxwz*float4(-1,1,-1,1);
        scratch[i]=a+t;
        scratch[i+halfSize]=a-t;
        GroupMemoryBarrierWithGroupSync();
    }
#ifdef COLUMN
    field.Store(uint2(row,lane),scratch[lane]);
    field.Store(uint2(row,lane+64),scratch[lane+64]);
#else
    field.Store(uint2(lane,row),scratch[lane]);
    field.Store(uint2(lane+64,row),scratch[lane+64]);
#endif
}
