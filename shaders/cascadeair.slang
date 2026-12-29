// xyz velocity; w suspended mist above the water and entrained air below. The lower four slices form the
// local particle-in-cell impact layer. flowpress projects both velocities before the next step.
import cascade;
ConstantBuffer<Basin> b;
Texture3D<float4> air;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
RWStructuredBuffer<uint> deposit;
[format("rgba16f")] WTexture3D<float4> next;
[format("rgba16f")] WTexture3D<float4> light;
StructuredBuffer<Shot> shots;

float4 was(float3 p) {
    return air.SampleLevel(linearClamp,airUv(b,p),0);
}

/// What lay at `back` is at the cell `c` now, without the blur that reading between cells adds (MacCormack), held between the eight about it.
float4 carried(int3 c, float3 back) {
    float3 from=(back-corner(b))/b.grid.z-0.5;
    float3 gone=float3(c)-from, whole=floor(gone), part=gone-whole;
    float4 again=0, least=1e9, most=-1e9;
    float held=0, free=0;
    [unroll] for(int k=0;k<8;k++) {
        int3 side=int3(k&1,(k>>1)&1,k>>2);
        float3 share=lerp(1-part,part,float3(side)), q=from+whole+float3(side);
        q.y=max(q.y,4);
        again+=share.x*share.y*share.z*air.SampleLevel(linearClamp,(q+0.5)/float3(BOX),0);
        float4 near=air.Load(int4(clamp(int3(floor(from))+side,int3(0,4,0),int3(BOX)-1),0));
        least=min(least,near);
        most=max(most,near);
        float3 of=lerp(1-frac(from),frac(from),float3(side));
        if(near.w>=0) { held+=of.x*of.y*of.z*near.w; free+=of.x*of.y*of.z; }
    }
    float4 now=clamp(was(back)+0.5*(air.Load(int4(c,0))-again),least,most);
    // Rock is marked by a number below 0 (flowpress.slang): mixed in, it would eat the spray before it cell by cell.
    if(least.w<0) now.w=held/max(free,0.05);
    return now;
}

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint3 c = uint3(id.x%128,(id.x/128)%40,id.x/5120);
    float3 p = corner(b)+(float3(c)+0.5)*b.grid.z;
    float2 offset = p.xz-b.rim.xy;
    float radius=length(offset);
    float2 dir = offset/max(radius,0.01);
    float lip=lipAt(b,alongRim(b,offset));
    float d=lip-b.grid.y*b.pool.y-radius;
    float h=p.y-b.pool.x;
    float high=b.rim.w-b.pool.x;
    bool start=b.sun.w>0;
    float dt=b.round_.w; // the frames that share the parcels' step share the air's: made oftener, it would blur the spray sooner
    // Where the rim ends, so does its spray.
    float along=frac((b.arc.x-atan2(dir.y,dir.x))/6.283185)*6.283185;
    float wall=1-smoothstep(0,0.3,along>b.arc.y ? min(along-b.arc.y,6.283185-along) : 0);
    float hit=exp(-d*d/28)*wall;
    float t=b.round_.z;
    float3 q=p+drifting(b)*t;
    float4 n=eddy(noise,wrap,q*0.096);
    float4 m=eddy(noise,wrap,q*0.205+1.2*n.xyz);
    // Entrain air down the face, turn it outwards at the pool and roll the margins around that jet.
    float fall=max(high-h,0);
    float gap=lip-radius-b.pool.y*sqrt(2*fall/9.81);
    float core=exp(-0.027*gap*gap);
    float turn=exp(-0.13*max(0,h));
    float2 inward=-(1.4+5*turn+1.6*n.x)*dir;
    float up=-(2.7+6.2*core+2.2*m.y)*(1-turn)+1.2*turn;
    float3 target=float3(inward.x,up,inward.y)+3*n.yzw+1.8*m.xyz;
    // Spray stands before the fall as a bank and thins out over the pool. The grid carries it on, and what lands
    // replenishes it. The wind heaps it up on the far side, and leaves the near half of a wide pool open.
    float4 roll=eddy(noise,wrap,0.024*q+0.3*n.yzw);
    float heap=heaped(b,offset);
    float away=saturate((d+6+24*roll.w)/(40+28*heap));
    float top=high*(0.98+0.4*roll.x+0.22*n.x+0.1*m.z)*(1-away*away)*(1+0.12*heap);
    float source=0.33*(1-0.5*away)*wall*smoothstep(0,0.3+0.05*heap,1-max(h,0)/max(top,1))*smoothstep(-9,-2,d)*(1-smoothstep(0.6,1,away));
    // What is fine enough hangs over all of the pool.
    source=max(source,0.022*wall*smoothstep(-9,-2,d)*(1-smoothstep(0.5,1,h/high)));
    // The foot itself is never clear of it.
    source=max(source,0.2*wall*smoothstep(-9,-2,d)*(1-smoothstep(16,37,d))*(1-smoothstep(0.2,0.55,h/high)));
    source=max(source,0.3*hit*smoothstep(0,5,10+6*m.y-h));
    // What the air tears off the falling water, most where the wind blows away from it: a thin veil before all of it, and
    // tongues that begin at different depths.
    float from=lerp(0.2,0.55,saturate(0.5+1.6*roll.y+0.6*n.y));
    float torn=wall*saturate(-0.15-0.15*dot(dir,b.arc.zw))*exp(-gap*gap/120)*(0.3*smoothstep(0.14,0.4,fall/high)+0.7*smoothstep(from,from+0.4,fall/high));
    if(c.y<4) {
        float2 turn=dir*(c.y<2 ? 3 : -3)*exp(-0.006*d*d);
        target=float3(turn.x,2*exp(-0.012*(d-9)*(d-9))-6*hit,turn.y)+n.xyz;
        source=hit*0.6;
    }
    // Left to itself, the air starts from that bank and the grid holds all there is of the spray.
    float loose=c.y<4 ? 0 : b.clear.w;
    bool rock=b.clear.w>0 && c.y>=4 && h<high && radius>lip+1 && along<=b.arc.y;
    float4 state=float4(target*(1-loose),source);
    float shadow=0;
    if(!start) {
        float3 previous=was(p).xyz;
        float3 back=p-dt*was(p-0.5*dt*previous).xyz;
        back.y=b.pool.x+(c.y<4 ? min(-0.5*b.grid.z,back.y-b.pool.x) : max(0.5*b.grid.z,back.y-b.pool.x));
        state=was(back);
        // By how much the fall is higher than the 54 m that what follows is told for.
        float size=high/54, quick=sqrt(size);
        if(loose>0) state=lerp(state,float4(carried(int3(c),back).xyz,carried(int3(c),back+float3(0,0.7*smoothstep(0.03,0.3,state.w)*quick*dt,0)).w),loose);
        // Turbulent shear at the edge of the descending jet feeds the rolling eddies.
        float3 dx=was(p+float3(b.grid.z,0,0)).xyz-was(p-float3(b.grid.z,0,0)).xyz;
        float3 dy=was(p+float3(0,b.grid.z,0)).xyz-was(p-float3(0,b.grid.z,0)).xyz;
        float3 dz=was(p+float3(0,0,b.grid.z)).xyz-was(p-float3(0,0,b.grid.z)).xyz;
        float3 curl=float3(dy.z-dz.y,dz.x-dx.z,dx.y-dy.x)/(2*b.grid.z);
        float3 stirring=cross(n.xyz,curl);
        state.xyz=lerp(state.xyz,target,saturate(dt*2.4)*(1-loose))+(1-loose)*dt*clamp(stirring,-2,2);
        state.w=lerp(state.w,source,saturate(dt*(0.62+hit+0.64*core))*(1-loose));
        if(loose>0) {
            // The falling water drags the air down with it, and pushes none away: that would keep the spray off it.
            float cell=0.75*b.grid.z, fast=sqrt(19.62*fall), thick=gap/max(2.5*size,cell);
            state.xyz=lerp(state.xyz,float3(0,-0.15*fast,0),loose*(1-exp(-3*dt*exp(-thick*thick))));
            // Where it lands, torn water shoots up and out over the pool in bursts, here and there along the rim, each many times denser than
            // what is left of those before: old mist would drown them.
            float2 rim=float2(along*b.rim.z/max(16*size,cell),t*quick/2);
            float4 burst=rough(noise,wrap,rim+float2(3,0))+0.6*rough(noise,wrap,rim*float2(2.3,2)+float2(50,9));
            float strong=clamp(0.5+1.7*burst.x,0,1.6), out_=(d-3*size)/max(8*size,cell);
            float foot=loose*wall*(1-exp(-5*dt*exp(-out_*out_)*(1-smoothstep(2,6,h/max(size,b.grid.z/6)))));
            float2 throws=-(0.5+4*strong)*dir+8*burst.z*float2(-dir.y,dir.x);
            if(strong>0.2) state.y=lerp(state.y,14*quick*strong,foot);
            state.xz=lerp(state.xz,quick*throws,foot);
            state.w=max(lerp(state.w,0.06+3*strong*strong,foot),state.w);
            // What is shot up there takes the air along, out over the pool, and leaves a little of its water in it: the rest falls back.
            if(h<42*size && d>-6*size && d<42*size && wall>0) {
                int at=int(alongRim(b,offset)*b.weft_was.z);
                [loop] for(int i=max(at-2,0)*int(ALIVE);i<(min(at+2,int(b.weft_was.z)-1)+1)*int(ALIVE);i++) {
                    if(shots[i].thick<=0) { i|=int(ALIVE)-1; continue; } // those that live come first
                    Shot s=risen(shots[i],size);
                    if(s.since>1.2) continue;
                    float3 x=p-s.head, stem=s.root-s.head;
                    float low=saturate(dot(x,stem)/max(dot(stem,stem),0.001)), deep=s.wide*lerp(1,0.5,low)-length(x-low*stem);
                    float has=wall*smoothstep(-0.5*b.grid.z,0.5*b.grid.z,deep), takes=has*(1-exp(-15*dt));
                    state.xz-=dir*takes*(quick*lerp(12,5,s.young)+dot(state.xz,dir));
                    state.w=max(state.w,0.05*has*s.thick);
                }
            }
            // Heavy with drops it stays low, until they have fallen out.
            state.y-=loose*dt*clamp(state.w-0.5,0,3);
            // The wind has what stands over the rim. Drops fall out within seconds, and what is fine enough stays for a minute, so that the
            // wind takes it across the pool. What touches the water stays in it: that empties the lowest cells only.
            float high_=h/size;
            float3 blown=1-exp(-dt*(float3(0.15,0.05,0.15)+0.6*smoothstep(45,60,high_)));
            state.xyz=lerp(state.xyz,float3(b.arc.z,0,b.arc.w)*(0.6+0.4*smoothstep(25,75,high_)),loose*blown);
            state.w*=lerp(1,exp(-dt*(lerp(0.05,1,smoothstep(0.03,0.3,state.w))/(1.8*quick)+(c.y==4 ? 0.8/b.grid.z : 0))),loose);
            // The dry air it is mixed with takes up so much of it a second, however much there is: thin haze is gone soon, a dense body stays.
            // The wind brings that air in dry on one side and takes it away moist on the other, where the haze lasts.
            // Over the crest it is the open wind, dry all along.
            float down=dot(offset,b.arc.zw)/(max(length(b.arc.zw),0.1)*b.rim.z);
            state.w=max(state.w-loose*dt*0.025*lerp(lerp(0.75,0.03,smoothstep(-0.5,0.5,down)),3,smoothstep(0.85,1.15,h/high))/quick,0);
        }
        uint j=id.x*5;
        float mass=float(deposit[j])/32;
        float3 impulse=float3(asint(uint3(deposit[j+1],deposit[j+2],deposit[j+3])))/32;
        float mixMass = c.y<4 ? 85 : 150;
        state.xyz=(mixMass*state.xyz+impulse)/(mixMass+mass);
        state.w+=dt*float(deposit[j+4])*(c.y<4 ? 0.001 : 0.0003);
        // How much dims the sun on its way here, for all sightlines: as many metres of the thickest spray.
        float reach=0;
        [loop] for(int k=0;k<(loose>0 ? 9 : 5);k++) {
            float further=4.5*(k+1)+1.4*k*k;
            shadow+=min(2.6*was(p+b.sun.xyz*0.5*(reach+further)).w,lerp(1,8,loose))*(further-reach);
            reach=further;
        }
    } else shadow=30*source;
    [unroll] for(uint k=0;k<5;k++) deposit[id.x*5+k]=0;
    state.w=clamp(state.w,0,c.y<4 ? 2 : lerp(0.45,8,loose));
    if(rock) state=float4(0,0,0,state.w*(1-loose));
    float2 crossing=offset+b.sun.xz*max(b.rim.w-p.y,0)/max(b.sun.y,0.05);
    float over=length(crossing)-lipAt(b,alongRim(b,crossing));
    float shade=smoothstep(-3,1,over);
    next.Store(c,rock ? float4(0,0,0,-1-state.w) : state);
    // In the rock's face stands what is before it, or the spray would end there in the steps of the cells; no deeper, and not right under
    // the ground: it would show there.
    float seen=rock ? step(h,high-b.grid.z)*step(radius,lip+1+2*b.grid.z)*max(was(p-(radius-lip+1.5*b.grid.z)*float3(dir.x,0,dir.y)).w,0) : state.w;
    light.Store(c,float4(c.y<4 ? 0 : seen,shadow+3.5*shade,saturate(h/high),torn));
}
