// A volume sweep for each additional scattering order. Each cell gathers incident light from its six neighbours.
import cascade;
Texture3D<float4> source;
[format("rgba16f")] WTexture3D<float4> dest;
[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    int3 c=int3(id.x%128,(id.x/128)%40,id.x/5120);
    float4 here=source.Load(int4(c,0));
    float irradiance=0;
    [unroll] for(int i=0;i<3;i++) {
        int3 d=int3(i==0,i==1,i==2)*2;
        [unroll] for(int side=-1;side<=1;side+=2) {
            int3 n=clamp(c+d*side,int3(0),int3(BOX)-1);
            float4 v=source.Load(int4(n,0));
            irradiance+=(v.y+v.w)*(1-exp(-3*v.x));
        }
    }
    here.w=irradiance*(0.88/6);
    dest.Store(uint3(c),here);
}
