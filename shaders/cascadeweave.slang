// What the parcels of falling water (shaders/cascadeparcel.slang) come to in each cell: how much of it is water. With VEER
// in cells twice as large, with how fast it goes on the whole; with VEIL of what the air has torn off, in cells
// four times as large; with CLEAR the counts are taken away before the next.
import shared;
import cascade;
#ifdef CLEAR
RWStructuredBuffer<uint4> counts;
[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) { counts[id.x]=0; }
#else
ConstantBuffer<Basin> b;
StructuredBuffer<uint> counts;
#ifdef VEER
[format("rgba16f")] WTexture3D<float4> veer;
[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint3 size=WEAVE/2, c=uint3(id.x%size.x,id.x/size.x%size.y,id.x/(size.x*size.y));
    float much=float(counts[4*id.x]);
    float3 way=float3(asint(uint3(counts[4*id.x+1],counts[4*id.x+2],counts[4*id.x+3])));
    float off=(2*c.x+1-b.weft.y)/WIDENS, row=(2*c.y+1)*weaveRow(b)+sqrt(ABOVE);
    float3 cell=weaveSize(b,b.weft,float3(b.weft.x+FINEST*WIDENS*sinh(off),row*row-2*ABOVE,0));
    veer.Store(c,float4(much>0 ? way/much : 0,much/(4*COUNTED*8*cell.x*cell.y*cell.z)));
}
#else
#ifdef VEIL
static const uint WIDE=4;
[format("r32f")] RWTexture3D<float> cloth;
#else
static const uint WIDE=1;
[format("rg16f")] WTexture3D<float2> cloth; // and what the air has torn off, as VEIL has it, for both to be read at once
Texture3D<float> torn;
SamplerState linearClamp;
#endif
static const uint3 SIZE=WEAVE/WIDE;
float at(int3 c) { c=clamp(c,0,int3(SIZE)-1); return float(counts[c.x+SIZE.x*(c.y+SIZE.y*c.z)]); }
[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    int3 c=int3(id.x%SIZE.x,id.x/SIZE.x%SIZE.y,id.x/(SIZE.x*SIZE.y));
    if((c.x+1)*int(WIDE)<b.sight.z || c.x*int(WIDE)>b.sight.w) return;
    // Smoother along the fall and through it: a surface that slants across the rows would show them as steps.
    float sum=0.07*(at(c+int3(1,0,0))+at(c-int3(1,0,0))-2*at(c));
    [unroll] for(int k=0;k<9;k++) { int2 to=int2(k%3,k/3)-1; sum+=(to.x==0 ? 0.5 : 0.25)*(to.y==0 ? 0.5 : 0.25)*at(c+int3(0,to)); }
    float off=((c.x+0.5)*WIDE-b.weft.y)/WIDENS, row=(c.y+0.5)*WIDE*weaveRow(b)+sqrt(ABOVE);
    float3 cell=WIDE*weaveSize(b,b.weft,float3(b.weft.x+FINEST*WIDENS*sinh(off),row*row-2*ABOVE,0));
    float here=sum/(COUNTED*cell.x*cell.y*cell.z);
#ifdef VEIL
    cloth[uint3(c)]=here;
#else
    cloth.Store(uint3(c),float2(here,TORN*torn.SampleLevel(linearClamp,(float3(c)+0.5)/float3(SIZE),0)));
#endif
}
#endif
#endif
