// Lagrangian parcels. Exchange momentum with the local grid and return small drops to the suspended phase.
import shared;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture2D<float4> river;
SamplerState linearClamp;
Texture3D<float4> air;
RWStructuredBuffer<Parcel> drops;
RWStructuredBuffer<Atomic<uint>> deposit;
Texture3D<float4> liquid;

/// Metres along the lip, to each side of the viewer, within which half of the drops by the viewer fall.
static const float NEAR=14;

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint i=id.x;
    float dt=b.pool.w;
    bool start=b.sun.w>0;
    // Where frames share a step of the air, drops leave the water and come to rest in the air once a step: the air would have more of them, and
    // be the hazier, the more frames there are.
    bool once=b.take.y==0;
    Parcel p = drops[i];
    uint2 seed = uint2(i,uint(b.pool.z*127));
    // Spread evenly along a lip some hundred metres long, few would fall where one can see them. So every other one falls near
    // the viewer, and the water and the air know nothing of it; the rest count double for them.
    bool shown=(i&1)==0;
    if(start || p.velocity.w<=0) {
        if(!start && !once) return;
        float u=hash01(seed,1);
        if(shown) {
            float2 off=view.eye.xz-b.rim.xy;
            float along=frac((b.arc.x-atan2(off.y,off.x))/6.283185)*6.283185, way=2*u-1;
            u=(along+NEAR*way/max(0.04,1-abs(way))/b.rim.z)/b.arc.y;
            // Past the lip's ends: anywhere.
            if(u<=0 || u>=1) u=hash01(seed,8);
        }
        float f=sqrt(hash01(seed,2));
        float age=f*b.grid.y;
        float row=32+127*f;
        float4 jet=start ? float4(1,b.pool.y,0,f) : river.SampleLevel(linearClamp,stripUv(u,row),0);
        float curvature = start ? 0 : abs(river.SampleLevel(linearClamp,stripUv(u+0.001,row),0).y-jet.y);
        float chance=saturate(0.12+jet.w+curvature+9.81*age*0.013);
        float3 pos=sheetPoint(b,u,age,jet);
        float3 uv=jetUv(b,toJet(b,pos));
        if(all(uv>0.01) && all(uv<0.99)) {
            float4 flow=liquid.SampleLevel(linearClamp,uv,0);
            if(flow.w>0.08) {
                float3 local=flow.xyz/flow.w;
                chance=saturate(chance*0.45+0.15*abs(local.x)+0.18*abs(local.z-jet.y)+0.3/(1+flow.w));
                jet.y=local.z;
                age=max(0,local.y/9.81);
            }
        }
        float size=clamp(-0.75*log(max(0.0001,hash01(seed,3))),0.02,5);
        float2 h=float2(hash01(seed,4),hash01(seed,5))-0.5;
        float2 v=-(jet.y+1.5*chance)*radial(b,u)+h*4;
        p.at=float4(pos,size);
        p.velocity=float4(v.x,-9.81*age+h.y*3,v.y,3);
        if(hash01(seed,6)>chance*clamp(75/max(1,length(pos-view.eye.xyz)),0.24,1)) p.velocity.w=0;
        drops[i]=p;
        return;
    }
    float3 pos=p.at.xyz;
    float3 flow=air.SampleLevel(linearClamp,airUv(b,pos),0).xyz;
    float3 v=p.velocity.xyz;
    float diameter=abs(p.at.w);
    p.velocity.w-=dt;
    if(p.at.w<0) {
        float rise=0.22+1.35*sqrt(diameter);
        v=lerp(v,flow+float3(0,rise,0),1-exp(-dt*5));
        if(pos.y+v.y*dt>b.pool.x) {
            // At the surface, bubbles drain and move with the surrounding foam until they burst.
            pos.y=b.pool.x-0.01;
            v.y=0;
            p.at.w*=(1-0.42*dt);
        }
        if(pos.y<b.pool.x-3.5*b.grid.z) p.velocity.w=0;
    } else {
        float3 dv=flow-v;
        v+=dv*(1-exp(-dt*0.4*length(dv)/diameter));
        v.y-=9.81*dt;
        float3 q=view.eye.xyz-pos;
        float nearHit=length(q-v*clamp(dot(q,v)/max(dot(v,v),0.001),0,dt));
        if(nearHit<0.055) {
            float2 hit=float2(dot(q,normalize(view.ray_x.xyz)),dot(q,normalize(view.ray_y.xyz)));
            uint2 xy=uint2(clamp((0.5+hit*float2(-9,9))*float2(128,64),0,float2(127,63)));
            deposit[GLASS+xy.x+128*xy.y].add(uint(700*diameter));
            p.velocity.w=0;
        }
        if(pos.y+v.y*dt<=b.pool.x) {
            if(hash01(seed,7)<0.35 && v.y< -3) {
                v.y=-v.y*0.48;
                v.xz-=radial(b,saturate((b.arc.x-atan2(pos.z-b.rim.y,pos.x-b.rim.x))/b.arc.y))*3;
                p.at.w*=0.65;
            } else {
                p.at.w=-diameter;
                p.velocity.w=shown ? 0 : 2.6; // a bubble, which no one sees
            }
        }
    }
    pos+=dt*v;
    float3 cell=(pos-corner(b))/b.grid.z;
    if(shown) {
        if(once && diameter<0.24 && p.at.w>0) p.velocity.w=0;
    } else if(once && all(cell>=0) && all(cell<float3(BOX))) {
        uint3 c=uint3(cell);
        uint j=5*(c.x+128*(c.y+40*c.z));
        float weight=2*clamp(diameter*diameter*diameter,0.02,16);
        deposit[j].add(uint(32*weight));
        int3 momentum=int3(v*weight*32);
        deposit[j+1].add(asuint(momentum.x));
        deposit[j+2].add(asuint(momentum.y));
        deposit[j+3].add(asuint(momentum.z));
        if(diameter<0.24 || p.at.w<0) {
            deposit[j+4].add(uint(256*max(0.04,diameter)));
            if(p.at.w>0) p.velocity.w=0;
        }
    }
    p.at.xyz=pos;
    p.velocity.xyz=v;
    drops[i]=p;
}
