// FLIP/PIC transfer in the moving water band. The same particles that supply the free surface
// hand their momentum and entrained air to the basin when they land.
import shared;
import cascade;

ConstantBuffer<Basin> b;
Texture2D<float4> river;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture3D<float4> before;
Texture3D<float4> after;
RWStructuredBuffer<Parcel> parcels;
RWStructuredBuffer<Atomic<uint>> splat;
RWStructuredBuffer<Atomic<uint>> deposit;

void land(float3 q,float3 v,float mass) {
    float3 cell=airUv(b,fromJet(b,q))*float3(BOX);
    if(any(cell<0) || any(cell>=float3(BOX))) return;
    uint3 c=uint3(cell);
    float a=b.grid.w-q.x/b.rim.z;
    float2 dir=float2(cos(a),sin(a));
    float2 lateral=v.x*float2(dir.y,-dir.x)-v.z*dir;
    uint j=5*(c.x+128*(c.y+40*c.z));
    int3 momentum=int3(float3(lateral.x,-v.y,lateral.y)*mass);
    deposit[j].add(uint(mass));
    deposit[j+1].add(asuint(momentum.x));
    deposit[j+2].add(asuint(momentum.y));
    deposit[j+3].add(asuint(momentum.z));
    deposit[j+4].add(uint(0.6*mass*v.y));
}

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    float dt=b.lap_lasts;
    float cell=spacing(b);
    float height=b.rim.w-b.pool.x;
    bool fresh=b.sun.w>0;
    Parcel p=parcels[id.x];
    float3 q=p.at.xyz;
    float3 v=p.velocity.xyz;
    float mass=p.at.w;
    float age=p.velocity.w;
    float3 uv=jetUv(b,q);
    if(fresh || any(uv<0.01) || any(uv>0.99) || age>b.grid.y+0.5) {
        // Stratify the initial history so a cut does not have to wait a flight time to fill.
        uint2 key=uint2(id.x,uint(b.lap_ends*91));
        age=hash01(key,2)*(fresh ? b.grid.y : dt);
        float x=(float(id.x%384)+hash01(key,1))*cell;
        float arc=(b.arc.x-b.grid.w)*b.rim.z+x;
        float u=arc/(b.rim.z*b.arc.y);
        float release=b.lap_ends-age;
        float2 channel=shelf(noise,wrap,arc);
        float4 pulse=rough(noise,wrap,float2(arc*0.72,release*2.0));
        float4 inlet=fresh ? float4(1-channel.x,b.pool.y-0.65*channel.x,0,0) :
            river.SampleLevel(linearClamp,stripUv(u,31),0);
        float across=hash01(key,3)-0.5;
        float speed=inlet.y+0.92*channel.y+0.79*pulse.x+0.7*across;
        float top=(0.5+across)*inlet.x-0.66-0.24*pulse.y;
        v=float3(0.46*pulse.z+0.41*channel.y+0.28*inlet.z,0.32+0.5*pulse.y,max(1.0,speed));
        q=float3(x,top,0.25*channel.x)+v*age;
        q.y+=4.905*age*age;
        v.y+=9.81*age;
        mass=clamp(inlet.x*speed/b.pool.y,0.08,2.4);
    } else {
        float4 raw=before.SampleLevel(linearClamp,uv,0);
        float4 projected=after.SampleLevel(linearClamp,uv,0);
        // Apply the grid velocity change to each particle. A small PIC share damps cell-scale ringing.
        if(raw.w>0.005) {
            float3 flip=v+(projected.xyz-raw.xyz)/raw.w;
            v=lerp(flip,projected.xyz/raw.w,0.075);
        }
        v.y+=9.81*dt;
        float4 curl=eddy(noise,wrap,q*0.83+float3(0.2,-0.85,0.1)*b.lap_ends);
        v+=dt*float3(1.8*curl.y,0.55*curl.z,1.45*curl.x);
        // In thin streams the colour-field gradient pulls the free edge back toward connected liquid.
        if(raw.w<2.5) {
            float3 d=1.0/float3(JET);
            float3 grad=float3(
                before.SampleLevel(linearClamp,uv+float3(d.x,0,0),0).w-before.SampleLevel(linearClamp,uv-float3(d.x,0,0),0).w,
                before.SampleLevel(linearClamp,uv+float3(0,d.y,0),0).w-before.SampleLevel(linearClamp,uv-float3(0,d.y,0),0).w,
                before.SampleLevel(linearClamp,uv+float3(0,0,d.z),0).w-before.SampleLevel(linearClamp,uv-float3(0,0,d.z),0).w);
            v+=dt*0.32*grad/(1+length(grad));
        }
        v=clamp(v,float3(-4,-12,-5),float3(4,38,13));
        q+=dt*v;
        age+=dt;
        if(q.y>height && v.y>0) {
            land(q,v,2+6*mass);
            // Only the faster fragments rebound. Others join the submerged flow and are recycled upstream.
            if(v.y>12 && hash01(uint2(id.x,0),11)<0.23) {
                q.y=2*height-q.y;
                v.y*=-0.31;
                v.z+=1.1;
                mass*=0.46;
            } else age=b.grid.y+1;
        }
    }
    p.at=float4(q,mass);
    p.velocity=float4(v,age);
    parcels[id.x]=p;
    float3 centre=jetUv(b,q)*float3(JET)-0.5;
    if(any(centre<0) || any(centre>=float3(JET)-1) || age>b.grid.y+0.5) return;
    float3 f=frac(centre);
    [unroll] for(uint k=0;k<8;k++) {
        uint3 delta=uint3(k&1,(k>>1)&1,k>>2);
        float3 w=lerp(1-f,f,float3(delta));
        uint weight=uint(round(256*mass*w.x*w.y*w.z));
        if(weight==0) continue;
        uint j=4*jetIndex(uint3(centre)+delta);
        int3 mv=int3(round(v*weight));
        splat[j].add(weight);
        splat[j+1].add(asuint(mv.x));
        splat[j+2].add(asuint(mv.y));
        splat[j+3].add(asuint(mv.z));
    }
}
