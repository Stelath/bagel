// One step of the white water's parcels (src/render/surf.zig). A breaking crest sends them out ahead of itself: from the edge
// of the lip while that is thrown (shaders/livelip.slang), then all down the face, where they tumble: the water before the
// front lifts them again until it has taken them up. With LIST the cells of the live water that throw are listed first;
// with MARK the bricks that the parcels lie in are noted, with COUNT the parcels are counted into them.
import shared;
import live;
import livelip;
import surf;
import parcels;

ConstantBuffer<Surf> surf;
ConstantBuffer<Live> live;
#ifdef LIST
StructuredBuffer<LiveCell> cells;
StructuredBuffer<float> bed;
RWStructuredBuffer<uint4> crests; // which cell, how much water it throws a second (cubic metres, as a float), how high it stands, which way
RWStructuredBuffer<Atomic<uint>> tally;

/// White water that tumbles before a front `high` metres high fills 0.9 high^2 of each metre of crest (Svendsen 1984), most of
/// it air, and goes round once in about 4 sqrt(high / g): so much a second for each square metre of a front twice as long as high.
static const float ROLLS=0.03;

[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    LiveCell w=cells[id.x];
    if(w.air<0.05 || w.h<0.05) return;
    float2 flow=float2(w.qx,w.qz)/w.h;
    float fast=length(flow);
    if(fast<0.3) return;
    flow/=fast;
    int2 c=int2(id.x%live.side,id.x/live.side);
    float here=bed[id.x]+w.h, low=here, top=here, next=here;
    [unroll] for(int k=-4;k<=5;k++) {
        uint i=liveAt(clamp(c+int2(round(flow*(0.18*k)/live.cell)),0,int(live.side)-1),live.side);
        if(bed[i]>=LIVE_POST) continue;
        float there=bed[i]+cells[i].h;
        top=max(top,there);
        if(k>0) low=min(low,there);
        if(k==2) next=there;
    }
    float high=top-low;
    if(high<0.04) return;
    // From the upper half of the face, not from the level behind it.
    // In patches: a crest does not break alike all along.
    float patch=smoothstep(0.25,0.6,valueNoise((live.corner+(float2(c)+0.5)*live.cell)/(2.5*high+0.2)+live.shore.x*0.7,4096,141));
    float rate=ROLLS*patch*sqrt(9.81*high)*smoothstep(0.05,0.35,w.air)*smoothstep(0.04,0.12,high)*smoothstep(0.35,0.7,(here-low)/high)*smoothstep(0.08,0.25,(here-next)/0.36)*live.cell*live.cell;
    uint n;
    n=tally[CRESTS].add(1);
    if(n<live.cells/4) crests[n]=uint4(id.x,asuint(rate),asuint(high),0);
}
#else
RWStructuredBuffer<Flying> parcels;
RWStructuredBuffer<Atomic<uint>> bricks; // for each place in the window: with MARK 1 where one is wanted; then its number, from 1
#ifdef MARK
[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    Flying p=parcels[id.x];
    if(p.velocity.w<=0) return;
    float3 q=(p.at.xyz-surf.corner.xyz)/surf.corner.w-0.5;
    // A cell more all round, as filtered looks go there.
    int3 low=int3(floor((q-1)/BRICK)), high=int3(floor((q+2)/BRICK));
    uint side=live.side*FINER;
    if(any(low<0) || any(high>=int3(side,TALL,side))) return;
    [loop] for(int z=low.z;z<=high.z;z++) [loop] for(int y=low.y;y<=high.y;y++) [loop] for(int x=low.x;x<=high.x;x++) bricks[brickAt(uint3(x,y,z),side)].store(1);
}
#else
RWStructuredBuffer<Atomic<uint>> water; // of each cell of each brick
RWStructuredBuffer<Atomic<int>> push; // of eight cells together: how much, and that times how it goes
RWStructuredBuffer<Atomic<uint>> tally;
StructuredBuffer<uint4> crests;
StructuredBuffer<LiveCell> cells;
StructuredBuffer<float> bed;
Texture2D<float4> shape; // shaders/liveshape.slang's
Texture2D<float4> speed;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;

float4 rough(float2 q) { float2 f=frac(q); return noise.SampleLevel(wrap,(floor(q)+f*f*(3-2*f)+0.5)/256,0)-0.5; }
/// Turbulence of a metre in the three directions, which `q` is of a place and a time.
float4 eddy(float3 q) { float f=frac(q.z); float2 uv=q.xy+floor(q.z)*float2(37,17); return lerp(rough(uv),rough(uv+float2(37,17)),f*f*(3-2*f)); }

/// How fast a front runs over water `deep` metres deep that goes at `fast` in it (as shaders/livestep.slang takes its curl along).
float frontSpeed(float deep,float fast) { return min(sqrt(9.81*deep)+0.5*fast,2.5*fast); }

/// What the eight cells about `q` hold: how it goes there, and the share of the place that is water.
float4 thereAt(int3 q) {
    int3 b=q>>3;
    uint side=live.side*FINER;
    if(any(b<0) || any(b>=int3(side,TALL,side))) return 0;
    uint n=bricks[brickAt(uint3(b),side)].load();
    if(n==0) return 0;
    uint3 c=uint3(q%8)/2;
    uint k=4*((n-1)*HELD/8+c.x+4*(c.y+4*c.z));
    float much=float(push[k].load());
    float cell=surf.corner.w;
    return float4(much>0 ? float3(push[k+1].load(),push[k+2].load(),push[k+3].load())/much : 0,much/(COUNTED*8*cell*cell*cell));
}

[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    Flying p=parcels[id.x];
    float cell=surf.corner.w;
#ifdef COUNT
    if(p.velocity.w<=0) return;
    float3 q=(p.at.xyz-surf.corner.xyz)/cell-0.5;
    int3 from=int3(floor(q));
    uint side=live.side*FINER;
    if(any(from<0) || any(from>=int3(side,TALL,side)*BRICK-1)) return;
    float3 f=q-from;
    float counts=p.at.w*COUNTED;
    [unroll] for(uint n=0;n<8;n++) {
        uint3 delta=uint3(n&1,(n>>1)&1,n>>2), c=uint3(from)+delta;
        float3 w=lerp(1-f,f,float3(delta));
        uint brick=bricks[brickAt(c/BRICK,side)].load();
        if(brick>0) water[(brick-1)*HELD+withinBrick(c)].add(uint(counts*w.x*w.y*w.z+0.5));
    }
    uint3 own=uint3(from)+uint3(f>0.5);
    uint brick=bricks[brickAt(own/BRICK,side)].load();
    if(brick==0) return;
    uint3 c=own%8/2;
    uint k=4*((brick-1)*HELD/8+c.x+4*(c.y+4*c.z));
    float4 all=counts*float4(1,p.velocity.xyz);
    [unroll] for(uint n=0;n<4;n++) push[k+n].add(int(all[n]));
#else
    float now=surf.clock.x, dt=surf.clock.y;
    uint2 key=uint2(id.x,asuint(now));
    if(p.velocity.w>0) {
        float3 v=p.velocity.xyz, at=p.at.xyz;
        // Among the cells about it by chance, or the cells would show.
        int3 q=int3(floor((at-surf.corner.xyz)/cell+2*(float3(hash01(key,11),hash01(key,12),hash01(key,13))-0.5)));
        float4 there=thereAt(q), r=thereAt(q+int3(2,0,0)), l=thereAt(q-int3(2,0,0)), u=thereAt(q+int3(0,2,0)), d=thereAt(q-int3(0,2,0)), n=thereAt(q+int3(0,0,2)), s=thereAt(q-int3(0,0,2));
        float3 slope=float3(r.w-l.w,u.w-d.w,n.w-s.w)/(4*cell);
        float meet=-(r.x-l.x+u.y-d.y+n.z-s.z)/(4*cell);
        float sets=smoothstep(0,0.08,p.velocity.w);
        v=among(v,there,slope,meet,sets,dt);
        float flies=alone(there,sets);
        v-=dragged(v-0.4*float3(live.wind.x,0,live.wind.y),flies,dt);
        v.y-=9.81*dt;
        at+=dt*v;
        // Water under it lifts it, and takes it along at the front's own speed.
        float2 uv=liveUv(live,at.xz);
        float top=shape.SampleLevel(linearClamp,uv,0).r+live.map.z;
        float age=p.velocity.w+dt, goes=0;
        if(at.y<top) {
            float2 flow=speed.SampleLevel(linearClamp,uv,0).rg;
            int2 c=int2((at.xz-live.corner)/live.cell);
            LiveCell under=cells[liveAt(clamp(c,0,int(live.side)-1),live.side)];
            // On a front that breaks it goes on as fast as that does, and so stays before it; behind, with the water.
            float breaks=smoothstep(0.08,0.4,under.air), fast=length(flow);
            float runs=min(frontSpeed(under.h,fast)/max(fast,1e-3),2.5);
            // So it does on the steep face below, which has no air of its own, until it lies at its foot.
            float2 down=-shape.SampleLevel(linearClamp,uv,0).gb;
            float lean=length(down), face=dot(down,v.xz)>0 ? smoothstep(0.08,0.25,lean) : 0;
            flow=lerp(flow*lerp(1,runs,breaks),down/max(lean,1e-3)*(sqrt(9.81*under.h)+0.5*fast),face);
            breaks=max(breaks,face);
            float3 stir=eddy(float3(at.xz*3.1,now*2.3)).xyz;
            float3 with=float3(flow.x,0.1,flow.y)+fast*breaks*(float3(1.1,1.6,1.1)*stir);
            // And down the face.
            with.xz+=1.2*breaks*down;
            v=lerp(with,v,exp(-14*dt));
            at.y=lerp(top,at.y,exp(-20*dt));
            // Where nothing breaks any more it is foam, which shaders/livefoam.slang carries on.
            goes=dt*surf.drops.y*lerp(8,1,breaks);
        }
        if(age>4 || p.at.w*exp(-goes)<0.1*parcelAt(surf,length(at-surf.eye.xyz)) || any(uv<=0) || any(uv>=1) || at.y<surf.corner.y) age=0;
        // What flies alone comes apart into drops too fine to see.
        p.at=float4(at,p.at.w*exp(-3*flies*dt-goes));
        p.velocity=float4(v,age);
        parcels[id.x]=p;
        if(age<=0) tally[IDLE].add(1);
        return;
    }
    tally[IDLE].add(1);
    uint many=min(tally[CRESTS].load(),live.cells/4), idle=tally[IDLE_WAS].load();
    if(many==0) return;
    uint4 crest=crests[min(uint(hash01(key,1)*many),many-1)];
    uint2 c=uint2(crest.x%live.side,crest.x/live.side);
    LiveCell w=cells[crest.x];
    float2 at=live.corner+(float2(c)+float2(hash01(key,2),hash01(key,3)))*live.cell;
    float here=bed[crest.x]+w.h, high=asfloat(crest.z);
    float much=parcelAt(surf,length(float3(at.x,here,at.y)-surf.eye.xyz));
    if(hash01(key,4)*max(idle,1)>=asfloat(crest.y)*dt/much*many) return;
    float2 flow=float2(w.qx,w.qz)/w.h;
    float fast=length(flow), front=frontSpeed(w.h,fast);
    flow/=max(fast,1e-3);
    float phase=lipPhase(live,at), thrown=1-smoothstep(0.8,1.1,phase);
    float then=hash01(key,5)*dt;
    // Bursts as large as half the wave is high, and finer ones in them.
    float4 large=eddy(float3(at/(0.6*high+0.1),(now-then)*2.5)), small=eddy(float3(at/(0.18*high+0.03)+31,(now-then)*7));
    // In strands and lumps of all sizes with air between them.
    float fine=eddy(float3(at/(0.05*high+0.015)+67,(now-then)*13)).w;
    if(hash01(key,7)>smoothstep(0.02,0.1,0.35*fine+0.4*small.w+0.35*large.w)+0.01) return;
    float2 across=float2(-flow.y,flow.x);
    float up=sqrt(2*9.81*high);
    float2 ahead=flow*(front*(1+0.5*large.x+0.25*small.x)+thrown*1.4*high/LIVE_THROW)+across*up*(0.7*large.y+0.4*small.y);
    float rises=up*lerp(max(0,1.9*large.z+0.7*small.z),-1.1*phase,thrown);
    p.velocity=float4(ahead.x,rises,ahead.y,then+1e-4);
    p.at.xz=at+flow*(1.4*high*min(phase,1)*thrown)+then*ahead;
    p.at.y=here-0.8*high*phase*phase*thrown+0.12*high*(hash01(key,6)-0.3)+then*rises;
    p.at.w=much;
    parcels[id.x]=p;
#endif
}
#endif
#endif
