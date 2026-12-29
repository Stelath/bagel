// Light thrown on many times in the spray, on the spray's own grid. Each frame hands it on once more between places a free
// path apart, short ways and long ones by turns, so that it has settled within half a second
// however many frames there are. x what reaches a place of the sun, y of the sky, as shares of what falls on the open pool.
import cascade;
ConstantBuffer<Basin> b;
Texture3D<float4> light;
Texture3D<float4> before;
SamplerState linearClamp;
[format("rgba16f")] WTexture3D<float4> after;

/// What a metre of the thickest spray turns back; most of what it throws on goes on nearly as it came.
static const float TURNS=0.05;
static const float3 WAYS[6]={float3(0,1,0),float3(0,-1,0),float3(1,0,0),float3(-1,0,0),float3(0,0,1),float3(0,0,-1)};

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint3 c=uint3(id.x%128,(id.x/128)%40,id.x/5120);
    if(c.y<4) { after.Store(c,0); return; }
    float3 p=corner(b)+(float3(c)+0.5)*b.grid.z;
    float4 here=light.Load(int4(int3(c),0));
    float2 old=before.Load(int4(int3(c),0)).xy;
    if(!all(old>=0 && old<4)) old=0; // before the first frame it holds anything
    float sun=exp(-TURNS*here.y);
    float reach=b.grid.z*(b.turn.x+b.turn.y==0 || b.take.x>1 ? 2 : (b.turn.x==b.turn.y ? 11 : 5));
    // Spray left to itself stands many times denser, and there light gets no further than about a free path between throws.
    float most=lerp(1,8,b.clear.w);
    if(b.clear.w>0) reach=min(reach,max(b.grid.z,1.5/(TURNS*max(2.6*here.x,1e-3))));
    float2 sum=0;
    [unroll] for(int k=0;k<6;k++) {
        float3 q=p+reach*WAYS[k];
        float3 uv=airUv(b,q);
        // Water throws back little, the falling water about half of what falls on it.
        if(q.y<b.pool.x) sum+=0.12*float2(sun,old.y);
        else if(q.y<b.rim.w && length(q.xz-b.rim.xy)>lipAt(b,alongRim(b,q.xz-b.rim.xy))-2) sum+=0.5*float2(sun,old.y);
        else {
            float2 open=float2(0.05,k==0 ? 1 : 0.5);
            if(all(uv>0) && all(uv<1)) {
                float4 there=light.SampleLevel(linearClamp,uv,0);
                float2 held=before.SampleLevel(linearClamp,uv,0).xy;
                if(!all(held>=0 && held<4)) held=0;
                float deep=TURNS*(0.5*reach*(min(2.6*here.x,most)+min(2.6*there.x,most))+12*min(2.6*there.x,most));
                open=lerp(open,held+float2(0.25*exp(-TURNS*there.y),0),1-exp(-deep));
            }
            sum+=open;
        }
    }
    after.Store(c,float4(lerp(old,min(sum/6,1.5),1-pow(0.75,1/b.take.x)),0,0));
}
