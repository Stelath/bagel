// The falling water as matter: each parcel leaves the lip with the river's speed, more or less as the lip's shelves and the
// river's turbulence have it, and falls by itself. Faster ones run into slower ones; where they meet they go on together, so
// that strands and lumps of all sizes form, merge and part. Alone, the air slows them, and they trail behind as a veil.
import shared;
import cascade;
ConstantBuffer<Basin> b;
RWStructuredBuffer<Parcel> parcels; // at: in the jet's metres, and how much water, cubic metres; velocity, and seconds since the lip
Texture3D<float4> veer; // the last frame's velocity, and how much of a cell is water, in cells twice as large
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
RWStructuredBuffer<Atomic<uint>> water;
RWStructuredBuffer<Atomic<uint>> push;
RWStructuredBuffer<Atomic<uint>> torn; // of what flies alone, in cells four times as large

/// The water that goes over a metre of the lip each second, in cubic metres.
static const float FLOW=3;
/// How often each is sent over the lip anew, in the times that water takes to fall: longer than nearly all of them take, so
/// that as many leave in one moment as in the next.
static const float TURN=1.3;

/// Turbulence `wide` metres across that comes down the river to the lip at `along` it, `then` seconds.
float4 whirl(float along,float then,float wide,float row) { return rough(noise,wrap,float2(along/wide,then*b.pool.y/wide+row)); }

void born(inout Parcel p,uint i,float age,float now) {
    uint2 key=uint2(i,asuint(now));
    float cell=hash01(key,2)*WEAVE.x-b.weft.y;
    float along=b.weft.x+FINEST*WIDENS*sinh(cell/WIDENS);
    float then=now-age, deep=hash01(key,3);
    // Shelves of rock stay; what the river brings goes by, the smaller the sooner, and the sheet breaks across into waves
    // that come many times a second: drawn out by the fall, they are what is as high as wide further down.
    float4 shelves, steps, rills;
    ledges(noise,wrap,along,shelves,steps,rills);
    float stirred=1-0.75*calm(shelves,steps,rills);
    float4 large=whirl(along,then,5.1,7), small=whirl(along-0.4*deep,then,0.7,31);
    // Aslant, or the table's rows show as level creases.
    float2 at=float2(along/1.7+0.4*deep,then*7), by=float2(along/0.8-0.3*deep,then*14);
    float4 broad=rough(noise,wrap,float2(0.83*at.x+0.56*at.y,0.83*at.y-0.56*at.x+113)), waves=rough(noise,wrap,float2(0.83*by.x-0.56*by.y,0.83*by.y+0.56*by.x+151));
    float much=max(0.2,1+0.9*shelves.y+2*steps.y+2*rills.y+1.2*large.w+stirred*(broad.w+1.5*waves.w));
    float3 v=float3(1.2*shelves.z+1.6*steps.z+1.4*rills.z+0.8*large.x+stirred*(1.5*broad.x+1.8*waves.x+1.4*small.x),
        // Never gaining on what left before by more than gravity draws them apart, or it would pile up in level lines.
        max(0.1,0.6+1.2*large.y+stirred*(0.4*broad.y+0.15*waves.y+0.2*small.y)),
        b.pool.y*(0.86+0.28*deep)+0.25*shelves.x+0.3*steps.w+0.6*large.z+stirred*(1.6*broad.z+2.6*waves.z+1.6*small.z));
    // And each a little its own way, or they would meet in creases.
    v+=0.35*(float3(hash01(key,4),hash01(key,5),hash01(key,6))-0.5);
    float3 q=float3(along,(0.5-deep)*0.35-0.1,0.3*steps.x);
    p.at=float4(q+age*v+float3(0,4.905*age*age,0),FLOW*much*FINEST*cosh(cell/WIDENS)*TURN*b.grid.y*WEAVE.x/b.weft.z);
    p.velocity=float4(v+float3(0,9.81*age,0),age);
}

[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    float dt=b.pool.w, turn=TURN*b.grid.y, phase=b.pool.z/turn+hash01(uint2(id.x,0),1);
    Parcel p=parcels[id.x];
    float loose=0;
    float3 q=p.at.xyz, v=p.velocity.xyz;
#ifdef START
    // After a cut: as they would fall without meeting, one fall ago. The steps up to now follow at once (src/render/weave.zig).
    float before=dt*ceil(1.2*b.grid.y/dt);
    born(p,id.x,turn*frac(phase-before/turn),b.pool.z-before);
    bool falls=false;
#else
    // Its own age is its clock, so that many steps can be made in one frame.
    float since=p.velocity.w+dt;
    bool falls=since<turn;
    if(!falls) { since-=turn; born(p,id.x,since,b.pool.z-turn*(frac(phase-since/turn+1e-3)-1e-3)); }
    else if(q.y>b.rim.w-b.pool.x) { parcels[id.x].velocity.w=since; return; } // waits for its turn
#endif
    if(falls) {
        float3 uv=weaveAt(b,b.weft_was,q)/WEAVE, e=2.0/WEAVE, size=2*weaveSize(b,b.weft_was,q);
        float4 there=veer.SampleLevel(linearClamp,uv,0);
        float4 right=veer.SampleLevel(linearClamp,uv+float3(e.x,0,0),0), left=veer.SampleLevel(linearClamp,uv-float3(e.x,0,0),0);
        float4 below=veer.SampleLevel(linearClamp,uv+float3(0,e.y,0),0), above=veer.SampleLevel(linearClamp,uv-float3(0,e.y,0),0);
        float4 inner=veer.SampleLevel(linearClamp,uv+float3(0,0,e.z),0), outer=veer.SampleLevel(linearClamp,uv-float3(0,0,e.z),0);
        float3 slope=float3(right.w-left.w,below.w-above.w,inner.w-outer.w)/(2*size);
        // Sticks to the others where they run into each other, and a little wherever there are many.
        // Across the fall only: along it they would pile up in level lines.
        float meet=-(right.x-left.x)/(2*size.x)-(inner.z-outer.z)/(2*size.z);
        // Not at once, or what left the lip in one frame would part from what left in the next.
        float sets=smoothstep(0.03,0.25,p.velocity.w);
        if(there.w>1e-5) v=lerp(there.xyz,v,exp(-sets*dt*(60*there.w+4*max(0,meet))));
        // Draws towards the thicker water, and keeps off where there is no more room.
        // Along the fall it is drawn out faster than it could draw together.
        float3 pull=float3(1,0,0.6)*slope/(there.w+0.01);
        v+=sets*dt*(there.w>0.35 ? -8 : 1.2)*pull/(1+0.4*length(pull));
        // The air goes along with the sheet at some way of its speed; what is alone in it is held back.
        float3 past=v-0.5*float3(0,9.81*p.velocity.w,b.pool.y);
        float alone=sets/(1+there.w/0.025);
        loose=alone*alone;
        v-=past*min(0.5,dt*alone*9.81*length(past)/64);
        v+=dt*5*alone*eddy(noise,wrap,float3(q.x,q.y-5*b.pool.z,q.z)*0.9).xyz;
        q+=dt*v;
        q.y+=4.905*dt*dt;
        v.y+=9.81*dt;
        p.at.xyz=q;
        p.velocity=float4(v,p.velocity.w+dt);
    }
    parcels[id.x]=p;
    float3 at=weaveAt(b,b.weft,p.at.xyz);
    if(any(at<1) || any(at>=float3(WEAVE)-1)) return;
    uint k=uint(at.x)/2+WEAVE.x/2*(uint(at.y)/2+WEAVE.y/2*(uint(at.z)/2));
    float counts=p.at.w*COUNTED;
    int3 momentum=int3(4*counts*p.velocity.xyz);
    push[4*k].add(uint(4*counts));
    push[4*k+1].add(asuint(momentum.x));
    push[4*k+2].add(asuint(momentum.y));
    push[4*k+3].add(asuint(momentum.z));
    float3 centre=at-0.5, f=frac(centre);
    [unroll] for(uint n=0;n<8;n++) {
        uint3 delta=uint3(n&1,(n>>1)&1,n>>2);
        float3 w=lerp(1-f,f,float3(delta));
        water[weaveIndex(uint3(centre)+delta)].add(uint(counts*w.x*w.y*w.z+0.5));
    }
    if(loose<=0) return;
    float3 large=at/4-0.5, g=frac(large);
    uint3 size=WEAVE/4;
    [unroll] for(uint n=0;n<8;n++) {
        uint3 delta=uint3(n&1,(n>>1)&1,n>>2), to=min(uint3(max(large,0))+delta,size-1);
        float3 w=lerp(1-g,g,float3(delta));
        torn[to.x+size.x*(to.y+size.y*to.z)].add(uint(counts*loose*w.x*w.y*w.z+0.5));
    }
}
