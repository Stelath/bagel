// One step of the white water's parcels (src/render/surf.zig). A breaking crest sends them out ahead of itself, from the edge
// of the lip, while that is thrown (shaders/livelip.slang). Once it has landed they fill the roll that tumbles before the
// wave: a body as thick as the wave is high, which goes round as it runs. With LIST that roll is mapped and the cells of the
// live water that throw or roll are listed first; with MARK the bricks that the parcels lie in are noted, with COUNT the
// parcels are counted into them.
import shared;
import live;
import livelip;
import surf;
import parcels;

ConstantBuffer<Surf> surf;
ConstantBuffer<Live> live;
/// How long a roll takes to grow, in sqrt(height / g): a wave takes most of its air in between a quarter and half a period after it began to
/// break (Di Giorgio and others 2025, figure 3), which is 1.6 to 3 of them.
static const float GROWS=2;
/// Water that comes down this many times faster than the root of g times the wave's height splashes up again; water from its crest does at 1.4.
static const float LANDS=0.8;
/// Metres of roll that are too thin to fill: light goes through it long before.
static const float LEAST=0.004;
#ifdef LIST
StructuredBuffer<LiveCell> cells;
Texture2D<float4> shape; // shaders/liveshape.slang's
Texture2D<float4> beaten; // its fs_way's
Texture2D<float4> speed; // its fs_flow's
Texture2D<float4> shore_map;
SamplerState linearClamp;
RWStructuredBuffer<uint4> crests; // which cell; in halves how much water it throws a second, 1e-4 cubic metres, and how far the lip has fallen there; how much its roll takes in, and how far the lip's edge that it is thrown from is moved up, along x and along z: none if a roll throws it
RWStructuredBuffer<Atomic<uint>> tally;
[format("rgba16f")] WTexture2D<float4> rolls; // r metres the roll stands over the water, g how high the wave is, ba how its front runs along x and z
[format("rgba16f")] WTexture2D<float4> moves; // rg how what is seen there goes along x and z: the roll, or the water; b how many throws ago what goes over came by, a how much of it there is

/// White water that tumbles before a front `high` metres high fills 0.9 high^2 of each metre of crest (Svendsen 1984), most of
/// it air, and goes round once in about 4 sqrt(high / g): so much a second for each square metre of a front twice as long as high.
static const float ROLLS=0.03;
/// The white water a wave carries for each metre of its crest, in squares of its height: Svendsen's 0.9 (1984) less what goes under the face.
static const float ROLLER=0.9;
/// How far the roll reaches out before the wave's foot, in heights, over how much of the face it lies, and how thick it is at most, in heights.
/// Laid over more of the face, what rises at its upper end came down on the crest and lay there as a thick white band.
static const float AHEAD=0.6;
static const float FACE=0.55;
static const float MOST=0.9;
/// The share of the wave's height that the sheet is thick.
static const float SHEET=0.1;
/// Seconds in which an empty roll fills, and in which its lumps go by.
static const float FILLS=0.25;
static const float LUMPS=0.8;

float2 uvAt(float2 xz) { return liveUv(live,xz); }
/// How much of a straight line from height `a` to height `b` lies over `level`.
float2 over_(float a,float b,float2 level) { return saturate((max(a,b)-level)/max(abs(a-b),1e-5)); }
float topAt(float2 xz) { return shape.SampleLevel(linearClamp,uvAt(xz),0).r; }
uint cellAt(float2 xz) { return liveAt(clamp(int2((xz-live.corner)/live.cell),0,int(live.side)-1),live.side); }

[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint2 c=uint2(id.x%live.side,id.x/live.side);
    if(id.x>=live.cells) return;
    float2 xz=live.corner+(float2(c)+0.5)*live.cell;
    // The way waves run here: at the foot of one the water itself runs back.
    float4 shore=shore_map.SampleLevel(linearClamp,(xz-live.map.x)*live.map.y,0);
    float2 way=-shore.ba;
    float here=topAt(xz), top=here, low=here;
    float2 foot=xz;
    int lowest=0;
    // Felt out in steps that grow, from less than a front is long to all of a wave's face: it steepens at its foot, metres before the crest that
    // goes over, and seen from there alone the white came out of the water at the foot. A crest beyond a dip is another wave's.
    float stride=max(0.09,0.25*live.shore.z), behind[13], before[13], off[13];
    behind[0]=before[0]=here;
    off[0]=0;
    float same=1;
    [unroll] for(int k=1;k<=12;k++) {
        off[k]=stride*k*(1+0.12*k);
        float2 f=xz+off[k]*way;
        before[k]=topAt(f);
        behind[k]=topAt(xz-off[k]*way);
        same*=1-smoothstep(LIP_DIP,3*LIP_DIP,top-behind[k]);
        behind[k]=lerp(min(behind[k],top),behind[k],same);
        top=max(top,behind[k]);
        if(before[k]<low) { low=before[k]; foot=f; lowest=k; }
    }
    float high=top-low;
    float2 flow=speed.SampleLevel(linearClamp,uvAt(xz),0).rg;
    if(high<0.03) {
        rolls.Store(c,0);
        moves.Store(c,float4(flow,0,0));
        return;
    }
    // A front takes in air where it is steepest, low on its face, but it is its crest that goes over: all of the front has got as far as the place
    // on it that began first. What lies behind the crest is past it, and what lies before the foot is old: with its age a front that ran over
    // foam had its roll at once. Weighed, not picked, or the crest would jump from place to place.
    float3 peak=0;
    [unroll] for(int k=0;k<=12;k++) peak+=exp((behind[k]-top)/0.012)*float3(k,off[k],1);
    peak/=peak.z;
    float2 age=0, aired=0;
    [unroll] for(int k=-12;k<=12;k++) {
        float along=k<0 ? -off[-k] : off[k];
        float2 b=beaten.SampleLevel(linearClamp,uvAt(xz+along*way),0).ba;
        float air=(k>0 ? float(k<=lowest) : saturate(peak.x+1+k))*smoothstep(0.15,0.35,((k>0 ? before[k] : behind[-k])-low)/high)*smoothstep(0.15,0.5,b.x);
        age=max(age,air*float2(1,b.y));
        aired+=air*float2(along,1);
    }
    // Where along the face the air is, and the crest.
    float2 broken=xz+aired.x/max(aired.y,1e-3)*way, crest=xz-peak.y*way;
    // A front takes in what the water it runs over does not bring.
    LiveCell full=cells[cellAt(crest)], thin=cells[cellAt(foot)];
    float front=clamp(dot(float2(full.qx-thin.qx,full.qz-thin.qz),way)/max(full.h-thin.h,0.03),0,3*sqrt(9.81*max(full.h,0.01)));
    // The water that has gone over lies on the face, from the crest down to a blunt toe. That is where the lip's edge comes down, and runs on from
    // there as fast as it was thrown: begun at the wave's foot, the roll rose out of clear water before the wave.
    Lip lip=lipAt<true>(live,shape,beaten,linearClamp,xz,way,shore.g,0);
    // The air goes in where the front runs onto the water before it: there the roll lies, blunt ahead and thinning up the face, clear water
    // above it. How far this place is behind where the face goes through a fifth of its height, its foot, and through four, for a crest may be
    // flat for metres: measured along straight lines from sample to sample, as a front may be no longer than two or three of them.
    float2 edges=low+float2(0.2,0.8)*high, ahead=0, back=0, up=1, down=1;
    [unroll] for(int k=0;k<12;k++) {
        float2 a=over_(before[k],before[k+1],edges), b=1-over_(behind[k],behind[k+1],edges);
        ahead+=up*a*(off[k+1]-off[k]);
        back+=down*b*(off[k+1]-off[k]);
        up*=a;
        down*=b;
    }
    // In lumps, which run with it and come and go. Their size is one for all of the sea, or neighbours would read other noise.
    float size=0.8*live.shore.z+0.1, lumps=0;
    [unroll] for(int k=0;k<2;k++) {
        float turn=live.shore.x/LUMPS+0.5*k, f=frac(turn);
        float2 rides=xz-way*front*LUMPS*(f-0.5)+17*size*fmod(floor(turn),200);
        lumps+=(1-abs(2*f-1))*(0.55*valueNoise(rides/size,4096,151+k)+0.45*valueNoise(rides/(0.42*size)+7.3,4096,157+k));
    }
    // Its foot runs ahead in lobes.
    float2 behind_=ahead-back+high*(lumps-0.5);
    float wide=max((behind_.x-behind_.y)/0.6,0.6*high), toe=min(0.8*wide+AHEAD*high,LIP_SLIDES*live.shore.z*age.y);
    float reach=max(min(AHEAD*high+FACE*wide,toe),1e-3), u=(behind_.x-0.8*wide+toe)/reach, nose=saturate(u/0.4), tail=saturate((u-0.4)/0.6);
    float holds=ROLLER*saturate(age.y*throwLasts(live)/(GROWS*sqrt(high/9.81)));
    float over=u>=1 ? 0 : age.x*high*min(holds*high/(0.8*reach),min(MOST,0.25*toe/high))*sqrt(nose*(2-nose))*(1-tail)*(1-tail)*smoothstep(0.05,0.3,age.y);
    over*=smoothstep(0.03,0.08,high)*lerp(0.55,1.4,smoothstep(0.2,0.8,lumps));
    // Toward the ends of the stretch that breaks it grows lower, or it would stop like a cut-off log.
    float ends=0;
    [unroll] for(int k=0;k<4;k++) ends+=0.25*smoothstep(0.05,0.35,beaten.SampleLevel(linearClamp,uvAt(broken+(k<2 ? 0.6 : 1.3)*((k&1)!=0 ? high : -high)*float2(-way.y,way.x)),0).b);
    // It lies where the water stands steep, or just before or after that, felt over some steps, not from ripple to ripple. The long slope between two
    // waves had a rope of it, and a wave that never broke had a roll by the age of the wash before it.
    float steep=max(max((here-before[3])/off[3],(behind[3]-here)/off[3]),max(before[3]-before[5],behind[5]-behind[3])/(off[5]-off[3]));
    ends=smoothstep(0.4,1,ends)*smoothstep(0.14,0.26,steep);
    // The roll is there only where the white has come by, counted from the crest itself too: a step in the face that is nearly as high was one for
    // some frames, white flashed up on it, and the roll came out of clear water at the foot.
    float below=0.8*wide-behind_.x, since=age.y-max(below,peak.y)/(LIP_SLIDES*live.shore.z);
    over*=ends*smoothstep(0,0.3,since);
    LiveCell w=cells[id.x];
    // In patches: a crest does not break alike all along.
    float patch=smoothstep(0.25,0.6,valueNoise(xz/(4*live.shore.z+0.2)+live.shore.x*0.7,4096,141));
    // A steep crest spills in patches above the toe while water still shows between them.
    float face=(here-low)/high, falling=smoothstep(0.08,0.25,(here-topAt(xz+0.36*way))/0.36);
    float spill=smoothstep(0.6,0.9,face)*falling;
    rolls.Store(c,float4(over,high,front*way));
    // What the crest let go slides down the face, and is the wave's own water turned white.
    float white=age.x*ends*smoothstep(0.03,0.08,high)*smoothstep(-0.4*high,0,below)*(1-smoothstep(0.8*wide,0.8*wide+AHEAD*high,below));
    moves.Store(c,float4(lerp(flow,front*way,smoothstep(0,0.05,over)),since,white));

    float most=w.h<0.05 ? 0 : ROLLS*patch*sqrt(9.81*high)*smoothstep(0.05,0.35,w.air)*smoothstep(0.04,0.12,high)*live.cell*live.cell;
    // It splashes up mostly where the roll lies, for there the water goes in; a little comes off the crest.
    float splash=0.1*most*rolledOver(w.curl)*(smoothstep(0.02,0.08,over)+0.3*spill);
    // Where a lip is drawn it comes apart as it falls, from its edge back: all that is white before the wave has come over with it.
    float edge=SHEET*sqrt(9.81*high)*live.cell*live.cell*tornOff(lip)*(1-smoothstep(LIP_EDGE,LIP_EDGE+0.1,lip.along)), fallen=max(0,top-here-lip.raised);
    float rate=max(splash,edge);
    float3 from_lip=edge>splash ? float3(lip.moved.x,lip.raised,lip.moved.y) : 0;
    if(over<LEAST && rate<=0) return;
    uint n;
    n=tally[CRESTS].add(1);
    if(n<live.cells/4) crests[n]=uint4(id.x,f32tof16(1e4*rate)|f32tof16(fallen)<<16,f32tof16(over<LEAST ? 0 : over*live.cell*live.cell*FILLED/FILLS*smoothstep(0.4,1.9,age.y))|f32tof16(from_lip.y)<<16,f32tof16(from_lip.x)|f32tof16(from_lip.z)<<16);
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
    uint side=uint(surf.eye.w);
    if(any(low<0) || any(high>=int3(side,TALL,side))) return;
    [loop] for(int z=low.z;z<=high.z;z++) [loop] for(int y=low.y;y<=high.y;y++) [loop] for(int x=low.x;x<=high.x;x++) bricks[brickAt(uint3(x,y,z),side)].store(1);
    low/=int(BLOCK);
    high/=int(BLOCK);
    [loop] for(int z=low.z;z<=high.z;z++) [loop] for(int y=low.y;y<=high.y;y++) [loop] for(int x=low.x;x<=high.x;x++) bricks[blockOf(uint3(x,y,z)*BLOCK,side)].store(1);
}
#else
RWStructuredBuffer<Atomic<uint>> water; // of each cell of each brick
RWStructuredBuffer<Atomic<int>> push; // of eight cells together: how much, and that times how it goes
RWStructuredBuffer<Atomic<uint>> tally;
StructuredBuffer<uint4> crests; // LIST's
StructuredBuffer<LiveCell> cells;
Texture2D<float4> shape; // shaders/liveshape.slang's
Texture2D<float4> speed;
Texture2D<float4> rolls; // LIST's
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture2D<float4> beaten; // fs_way's lean, air and curl

float4 rough(float2 q) { float2 f=frac(q); return noise.SampleLevel(wrap,(floor(q)+f*f*(3-2*f)+0.5)/256,0)-0.5; }
/// Turbulence of a metre in the three directions, which `q` is of a place and a time.
float4 eddy(float3 q) { float f=frac(q.z); float2 uv=q.xy+floor(q.z)*float2(37,17); return lerp(rough(uv),rough(uv+float2(37,17)),f*f*(3-2*f)); }

/// How fast a front runs over water `deep` metres deep that goes at `fast` in it (as shaders/livestep.slang takes its curl along).
float frontSpeed(float deep,float fast) { return min(sqrt(9.81*deep)+0.5*fast,2.5*fast); }

/// New parcels enter the same circulation as the ones already on the face.
float3 rollMotion(float2 uv,float4 roll,float y,float2 rise,float3 churn) {
    float2 way=roll.ba/max(length(roll.ba),1e-3), along=way*live.cell/LIVE_WINDOW;
    float thins=(rolls.SampleLevel(linearClamp,uv+along,0).r-rolls.SampleLevel(linearClamp,uv-along,0).r)/(2*live.cell);
    return float3(roll.b,0,roll.a)+rollTurn(roll.rg,way,y,dot(rise,way),thins,churn);
}

/// How much thicker than its map says the roll is at `xz`, whose front goes at `runs`: lumps smaller than the live water's cells, which come and
/// go as they ride along with it.
float heaped(float2 xz,float2 runs,float now) {
    float size=0.45*live.shore.z+0.03, o=0;
    [unroll] for(int k=0;k<2;k++) {
        float turn=now/0.6+0.5*k, f=frac(turn);
        float2 q=(xz-runs*0.6*(f-0.5))/size+17*fmod(floor(turn),200);
        o+=(1-abs(2*f-1))*(0.9*rough(q).x+0.8*rough(3*q+31).y);
    }
    return max(0.2,1+1.3*o);
}

/// What the eight cells about `q` hold: how it goes there, and the share of the place that is water.
float4 thereAt(int3 q) {
    int3 b=q>>3;
    uint side=uint(surf.eye.w);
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
    uint side=uint(surf.eye.w);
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
        // Parcels fly in world space. Undo the grid's lean to meet the same face they left.
        float2 place=liveUv(live,at.xz), uv=place;
        float scale=liveShare(live,at.xz)/LIVE_WINDOW;
        // Opposing currents at the toe need more than one correction.
        [loop] for(int j=0;j<5;j++) {
            float2 previous=uv;
            uv=place-scale*beaten.SampleLevel(linearClamp,uv,0).rg;
            if(all(abs(uv-previous)<LEAST/(8*LIVE_WINDOW))) break;
        }
        float top=shape.SampleLevel(linearClamp,uv,0).r+live.map.z;
        float age=p.velocity.w+dt, goes=0;
        float4 roll=rolls.SampleLevel(linearClamp,uv,0);
        if(roll.r>0) roll.r*=heaped(at.xz,roll.ba,now);
        bool above=p.at.y>top+roll.r;
        if(at.y<top+roll.r) {
            float2 flow=speed.SampleLevel(linearClamp,uv,0).rg;
            int2 c=int2(uv*live.side);
            LiveCell under=cells[liveAt(clamp(c,0,int(live.side)-1),live.side)];
            // On a front that breaks it goes on as fast as that does, and so stays before it; behind, with the water.
            float breaks=smoothstep(0.08,0.4,under.air), fast=length(flow);
            float runs=min(frontSpeed(under.h,fast)/max(fast,1e-3),2.5);
            float2 rise=shape.SampleLevel(linearClamp,uv,0).gb;
            // The front takes along what lies in its roll. What has come out of that stays behind with the water.
            breaks*=smoothstep(0,2*LEAST,roll.r);
            flow*=lerp(1,runs,breaks);
            float3 stir=eddy(float3(at.xz*3.1,now*2.3)).xyz;
            float3 with=float3(flow.x,0.1,flow.y)+fast*breaks*(float3(1.1,1.6,1.1)*stir);
            // And down the face.
            with.xz-=1.2*breaks*rise;
            // In the roll it goes round: on ahead above, back below, up at the crest and down at the toe, as the two surfaces lead
            // it, and none is lost on the way. It is borne up there.
            float inside=smoothstep(0,2*LEAST,roll.r);
            if(inside>0) {
                float y=saturate((at.y-top)/roll.r);
                float3 churn=0;
                float size=0.5*live.shore.z+0.05;
                [unroll] for(int k=0;k<2;k++) {
                    float f=frac(now/0.8+0.5*k);
                    churn+=(1-abs(2*f-1))*eddy(float3((at.xz-roll.ba*0.8*(f-0.5))/size,at.y/size+now*2.5+31*k)).xyz;
                }
                churn=float3(0.8,1.6,0.8)*churn+0.6*stir;
                with=lerp(with,rollMotion(uv,roll,y,rise,churn)+float3(0,9.81/14,0),inside);
            }
            v=lerp(with,v,exp(-14*dt));
            at.y=max(at.y,lerp(top,at.y,exp(-20*dt)));
            // A sheet that comes down hard does not stop there: it throws up the water that it lands on, and itself, ahead of the wave, higher here than
            // there (Peregrine 1983, "Breaking Waves on Beaches"; Erinin and others 2023).
            float hits=with.y-p.velocity.y;
            if(above && hits>LANDS*sqrt(9.81*roll.g) && roll.g>0 && hash01(key,14)<1-flies) {
                float wide=1.3*live.shore.z+0.15;
                float4 plume=eddy(float3(at.xz/wide,now*1.5)), burst=eddy(float3(at.xz/(0.3*wide)+41,now*4));
                // Never much higher than the wave, and what comes down a second time has lost its force.
                // Water at one place goes up at many speeds, or it would stand as a column: a heap is dense at its foot and thins out upward.
                float throws=min(hits*max(0,1.2+1.3*plume.w+0.8*burst.w),sqrt(2.6*9.81*roll.g))*lerp(0.3,1.1,sqrt(hash01(key,17)))*exp(-max(p.velocity.w-0.5,0)/0.3);
                float2 way=normalize(roll.ba+1e-5), across=float2(-way.y,way.x);
                float2 out_=way*(throws*(0.45+0.9*burst.x+0.5*(hash01(key,19)-0.5))+0.3*hits*plume.x)+across*throws*(0.9*plume.y+0.8*burst.y+1.0*(hash01(key,18)-0.5));
                v=float3(roll.b+out_.x,throws,roll.a+out_.y);
                at.y=max(at.y,top);
            }
            // Where it lies on water and no roll holds it, it is foam, which shaders/livefoam.slang carries on.
            else goes=dt*surf.drops.y*lerp(8,0.2,inside);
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
    if(many==0 || dt<=0) return;
    uint4 crest=crests[min(uint(hash01(key,1)*many),many-1)];
    uint2 c=uint2(crest.x%live.side,crest.x/live.side);
    LiveCell w=cells[crest.x];
    float2 at=live.corner+(float2(c)+float2(hash01(key,2),hash01(key,3)))*live.cell;
    float2 uv=liveUv(live,at);
    float3 localShape=shape.SampleLevel(linearClamp,uv,0).rgb;
    float here=localShape.r+live.map.z;
    float4 roll=rolls.SampleLevel(linearClamp,uv,0);
    at+=liveShare(live,at)*beaten.SampleLevel(linearClamp,uv,0).rg;
    if(roll.r>0) roll.r*=heaped(at,roll.ba,now);
    float high=roll.g;
    float much=parcelAt(surf,length(float3(at.x,here,at.y)-surf.eye.xyz));
    // Either the roll takes it in, where it still has room, or it is thrown.
    float chance=hash01(key,4)*max(idle,1)*much/(dt*many)-f16tof32(crest.z&0xffff);
    if(chance>=1e-4*f16tof32(crest.y&0xffff)) return;
    if(chance<0) {
        float y=hash01(key,6);
        p.at=float4(at.x,here+y*roll.r,at.y,much);
        if(thereAt(int3(floor((p.at.xyz-surf.corner.xyz)/cell))).w>=FILLED) return;
        p.velocity=float4(rollMotion(uv,roll,y,localShape.gb,float3(0)),1e-4);
        parcels[id.x]=p;
        return;
    }
    float2 flow=float2(w.qx,w.qz)/w.h;
    float fast=length(flow), front=length(roll.ba);
    flow/=max(fast,1e-3);
    float3 edge=float3(f16tof32(crest.w&0xffff),f16tof32(crest.z>>16),f16tof32(crest.w>>16));
    float thrown=any(edge!=0) ? 1 : 0;
    float then=hash01(key,5)*dt;
    // Bursts as large as half a wave is high, and finer ones in them; of one size for all of the sea, or neighbours would read
    // other noise.
    float tall=1.6*live.shore.z+0.05;
    float4 large=eddy(float3(at/(0.6*tall+0.1),(now-then)*2.5)), small=eddy(float3(at/(0.18*tall+0.03)+31,(now-then)*7));
    // In strands and lumps of all sizes with air between them.
    float fine=eddy(float3(at/(0.05*tall+0.015)+67,(now-then)*13)).w;
    if(hash01(key,7)>smoothstep(0.02,0.1,0.35*fine+0.4*small.w+0.35*large.w)+0.01) return;
    float2 across=float2(-flow.y,flow.x);
    float up=sqrt(2*9.81*high);
    float2 ahead=flow*(front*(1+0.5*large.x+0.25*small.x)+thrown*LIP_OUT*high/throwLasts(live))+across*up*(0.7*large.y+0.4*small.y+0.4*(1-thrown)*(hash01(key,8)-0.5));
    // At many speeds from one place, or it would stand there as a post.
    float rises=lerp(up*max(0,0.15+1.3*large.z+0.7*small.z)*lerp(0.3,1.1,sqrt(hash01(key,9))),-sqrt(2*9.81*f16tof32(crest.y>>16)),thrown);
    p.velocity=float4(ahead.x,rises,ahead.y,then+1e-4);
    p.at.xz=at+edge.xz+then*ahead;
    p.at.y=here+roll.r*(1-thrown)+edge.y+0.12*high*(hash01(key,6)-0.3)*(1-0.8*thrown)+then*rises;
    p.at.w=much;
    parcels[id.x]=p;
#endif
}
#endif
#endif
