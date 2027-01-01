import shared;
import cascade;
import parcels;
ConstantBuffer<Basin> b;
RWStructuredBuffer<Parcel> parcels;
Texture3D<float4> veer;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
RWStructuredBuffer<Atomic<uint>> water;
RWStructuredBuffer<Atomic<uint>> push;
RWStructuredBuffer<Atomic<uint>> torn;

static const float TURN=1.3;
float phased(uint i) {
    return frac((float(i%STRETCH_PARCELS)+256*hash01(uint2(i,0),1))/STRETCH_PARCELS+hash01(uint2(i/STRETCH_PARCELS,0),9));
}

float4 whirl(float along,float then,float wide,float row) { return rough(noise,wrap,float2(along/wide,then*b.pool.y/wide+row)); }

void born(inout Parcel p,uint i,float age,float now) {
    uint2 key=uint2(i,asuint(now));
    float cell=(float(i/STRETCH_PARCELS)+hash01(key,2))*STRETCH_PARCELS/b.weft.z*WEAVE.x-b.lap_weft.y;
    float along=b.lap_weft.x+FINEST*WIDENS*sinh(cell/WIDENS);
    float then=now-age, deep=hash01(key,3);
    float4 shelves, steps, rills;
    ledges(noise,wrap,along,shelves,steps,rills);
    float stirred=1-0.75*calm(shelves,steps,rills);
    float4 large=whirl(along,then,5.1,7), small=whirl(along-0.4*deep,then,0.7,31);
    float2 at=float2(along/1.7+0.4*deep,then*b.pool.y/0.6), by=float2(along/0.8-0.3*deep,then*b.pool.y/0.3);
    float4 broad=rough(noise,wrap,float2(0.83*at.x+0.56*at.y,0.83*at.y-0.56*at.x+113)), waves=rough(noise,wrap,float2(0.83*by.x-0.56*by.y,0.83*by.y+0.56*by.x+151));
    float much=max(0.2,1+0.9*shelves.y+2*steps.y+2*rills.y+1.2*large.w+stirred*(broad.w+1.5*waves.w));
    float3 v=b.pool.y*float3(0.28*shelves.z+0.38*steps.z+0.33*rills.z+0.19*large.x+stirred*(0.36*broad.x+0.43*waves.x+0.33*small.x),
        max(0.024,0.14+0.28*large.y+stirred*(0.1*broad.y+0.036*waves.y+0.048*small.y)),
        0.86+0.28*deep+0.06*shelves.x+0.07*steps.w+0.14*large.z+stirred*(0.33*broad.z+0.5*waves.z+0.33*small.z)
        )+0.083*b.pool.y*(float3(hash01(key,4),hash01(key,5),hash01(key,6))-0.5);
    float3 q=float3(along,(0.5-deep)*0.35-0.1,0.3*steps.x);
    p.at=float4(q+age*v+float3(0,4.905*age*age,0),b.foam.w*much*FINEST*cosh(cell/WIDENS)*TURN*b.grid.y*WEAVE.x/b.weft.z);
    p.velocity=float4(v+float3(0,9.81*age,0),age);
}

static const uint LIST=1024;
static const uint COARSE=256;
static const uint NONE=0xffffffff;
groupshared Atomic<uint> cells[LIST];
groupshared Atomic<uint> sums[LIST];
groupshared Atomic<uint> coarse[COARSE];
groupshared Atomic<uint> much[COARSE*4];
static const uint TORN_KEY=0x80000000;
uint placeOf(uint3 c) { return (c.x&7)|((c.y&7)<<3)|((c.z&15)<<6); }
bool summed(uint at,uint key,uint counts) {
    uint was=cells[at].compareExchange(NONE,key);
    if(was!=NONE && was!=key) return false;
    sums[at].add(counts);
    return true;
}
void addWater(uint3 c,uint counts) {
    uint i=weaveIndex(c);
    if(counts>0 && !summed(placeOf(c),i,counts)) water[i].add(counts);
}
void addTorn(uint3 c,uint counts) {
    uint3 size=WEAVE/4;
    uint i=c.x+size.x*(c.y+size.y*c.z);
    if(counts>0 && !summed(placeOf(c)^0x1a5,TORN_KEY|i,counts)) torn[i].add(counts);
}
void shove(uint3 c,uint counts,int3 momentum) {
    uint k=c.x+WEAVE.x/2*(c.y+WEAVE.y/2*c.z);
    uint4 all=uint4(counts,asuint(momentum));
    uint at=(c.x&3)|((c.y&3)<<2)|((c.z&15)<<4), was=coarse[at].compareExchange(NONE,k);
    if(was==NONE || was==k) { [unroll] for(uint n=0;n<4;n++) much[4*at+n].add(all[n]); return; }
    [unroll] for(uint n=0;n<4;n++) push[4*k+n].add(all[n]);
}

bool step(uint i,out Parcel p,out float loose) {
    loose=0;
    p=(Parcel)0;
    if(i>=uint(b.weft.z)) return false;
    float dt=b.lap_lasts, turn=TURN*b.grid.y, phase=b.lap_ends/turn+phased(i);
    p=parcels[i];
    float3 q=p.at.xyz, v=p.velocity.xyz;
#ifdef START
    float before=dt*ceil(1.2*b.grid.y/dt);
    born(p,i,turn*frac(phase-before/turn),b.lap_ends-before);
    bool falls=false;
#else
    float since=p.velocity.w+dt;
    bool falls=since<turn;
    if(!falls) { since-=turn; born(p,i,since,b.lap_ends-turn*(frac(phase-since/turn+1e-3)-1e-3)); }
    else if(q.y>b.rim.w-b.pool.x) { parcels[i].velocity.w=since; return false; }
#endif
    if(falls) {
        float3 uv=weaveAt(b,b.weft_was,q)/WEAVE, e=2.0/WEAVE, size=2*weaveSize(b,b.weft_was,q);
        float4 there=veer.SampleLevel(linearClamp,uv,0);
        float4 right=veer.SampleLevel(linearClamp,uv+float3(e.x,0,0),0), left=veer.SampleLevel(linearClamp,uv-float3(e.x,0,0),0);
        float4 below=veer.SampleLevel(linearClamp,uv+float3(0,e.y,0),0), above=veer.SampleLevel(linearClamp,uv-float3(0,e.y,0),0);
        float4 inner=veer.SampleLevel(linearClamp,uv+float3(0,0,e.z),0), outer=veer.SampleLevel(linearClamp,uv-float3(0,0,e.z),0);
        float3 slope=float3(right.w-left.w,below.w-above.w,inner.w-outer.w)/(2*size);
        float meet=-(right.x-left.x)/(2*size.x)-(inner.z-outer.z)/(2*size.z);
        float sets=smoothstep(0.03,0.25,p.velocity.w);
        v=among(v,there,float3(1,0,0.6)*slope,meet,sets,dt);
        float flies=alone(there,sets);
        loose=flies*flies;
        v-=dragged(v-0.5*float3(0,9.81*p.velocity.w,b.pool.y),flies,dt);
        v+=dt*5*flies*eddy(noise,wrap,float3(q.x,q.y-5*b.lap_ends,q.z)*0.9).xyz;
        q+=dt*v;
        q.y+=4.905*dt*dt;
        v.y+=9.81*dt;
        p.at.xyz=q;
        p.velocity=float4(v,p.velocity.w+dt);
    }
    parcels[i]=p;
    return true;
}

[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 lot:SV_GroupID,uint within:SV_GroupIndex) {
    uint n;
    for(n=within;n<LIST;n+=256) { cells[n].store(NONE); sums[n].store(0); }
    coarse[within].store(NONE);
    for(n=within;n<COARSE*4;n+=256) much[n].store(0);
    GroupMemoryBarrierWithGroupSync();
    Parcel p;
    float loose;
    uint i=256*(lot.x+begun(uint(b.weft.z)/256,uint(b.take),uint(b.takes)))+within;
    if(step(i,p,loose)) {
        float3 at=weaveAt(b,b.lap_weft,p.at.xyz);
        if(all(at>=1) && all(at<float3(WEAVE)-1)) {
            float counts=p.at.w*COUNTED;
            shove(uint3(at)/2,uint(4*counts),int3(4*counts*p.velocity.xyz));
            bool seen=at.x>=b.sight_counted.x && at.x<=b.sight_counted.y;
            float3 centre=at-0.5, f=frac(centre);
            if(seen) [unroll] for(uint k=0;k<8;k++) {
                uint3 delta=uint3(k&1,(k>>1)&1,k>>2);
                float3 w=lerp(1-f,f,float3(delta));
                addWater(uint3(centre)+delta,uint(counts*w.x*w.y*w.z+0.5));
            }
            float3 large=at/4-0.5;
            if(seen && loose>0) addTorn(min(uint3(max(large,0)+float3(hash01(uint2(i,0),11),hash01(uint2(i,0),12),hash01(uint2(i,0),13))),WEAVE/4-1),uint(counts*loose+0.5));
        }
    }
    GroupMemoryBarrierWithGroupSync();
    for(n=within;n<LIST;n+=256) if(sums[n].load()>0) { uint i=cells[n].load(); if(i>=TORN_KEY) torn[i^TORN_KEY].add(sums[n].load()); else water[i].add(sums[n].load()); }
    if(coarse[within].load()!=NONE) [unroll] for(uint k=0;k<4;k++) push[4*coarse[within].load()+k].add(much[4*within+k].load());
}
