// Integrate extinction and incident sunlight only as far as the first visible surface. The normal camera
// history resolves the jittered, half-size march. The fourth channel is transmittance.
// With DIMS it is how thick the spray is, in cells half as large as the grid's: what stands between a place and the light is read there. And
// what the grid itself holds, spread out a little.
import shared;
import sky;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture3D<float4> light;
SamplerState linearClamp;
Texture2D<float> depth;
Texture2D<float4> body;
Texture2D<float4> far;
Texture3D<float4> glow;
Texture3D<float4> air;
[format("rgba16f")] WTexture2D<float4> fog;
[format("rgba16f")] WTexture2D<float4> away; // x how far off the spray is that is seen, in metres
StructuredBuffer<Shot> shots;
#ifdef DIMS
[format("rgba16f")] WTexture3D<float4> dims;
#else
Texture3D<float4> dims;
#endif
Texture2D<float4> heaps;
float heap(float3 p) { return billow(heaps,linearClamp,p); }

#ifndef DEEP
#define DEEP 0
#endif
/// What one metre of the thickest spray dims.
static const float THICK=0.2;

/// Whether the finest billows count: not for what stands between a place and the light, metres off.
#ifdef DIMS
static const bool fine=false;
#else
static const bool fine=true;
#endif

/// Seconds that a billow goes with the air before another takes over: longer, and the gusts draw it out.
static const float LASTS=2.5;

/// How deep in the body that the grid holds a place lies, 0 at its edge, where it is `plain` thick.
float within(float plain) { return 1-exp(-1.5*plain); }

/// Billows about `p`, 0.5 on the mean, which the air carries along at `speed`; `size` is the fall's height over 54 m.
float billows(float3 p,float3 speed,float size) {
    float sum=0, all=0;
    [unroll] for(int i=0;i<2;i++) {
        float turn=b.pool.z/LASTS+0.5*i, age=frac(turn), share=1-abs(2*age-1);
        float3 q=(p-speed*(age-0.5)*LASTS)/(1.6*size)+float3(17.3,41.9,29.1)*(floor(turn)%64)+53.7*i;
        sum+=share*(0.68*heap(q/30)+0.28*heap(q.zxy/12)+0.04*(fine ? heap(q.yzx/5) : 0.5)-0.5);
        all+=share*share;
    }
    return min(0.5+sum*rsqrt(all),0.8); // or a billow would stand where there is no spray
}

/// The same by the foot, `foot` out from where the water lands: they come up beside it and go out over the pool with what is thrown
/// there. None begins elsewhere.
float thrown(float3 p,float foot,float size) {
    float3 q=float3(alongRim(b,p.xz-b.rim.xy)*b.arc.y*b.rim.z/size,(p.y-b.pool.x)/size-6*(1-exp(-max(foot,0)/8)),foot-10*b.pool.z/sqrt(size))/1.6;
    return min(0.68*heap(q/30)+0.28*heap(q.zxy/12)+0.04*(fine ? heap(q.yzx/5) : 0.5),0.8);
}

/// What is shot up at `p`: x how deep in its body that lies, 0 outside to 1, y the billows on it, z metres to where its face may be.
float3 shotUp(float3 p,float size) {
    float2 off=p.xz-b.rim.xy;
    float u=alongRim(b,off), many=b.weft_was.z, all=0, sum=0;
    float3 o=float3(0,0.5,99);
    if(u>1 || p.y>b.pool.x+36*size) return o;
    int at=int(u*many);
    [loop] for(int i=max(at-2,0)*int(ALIVE);i<(min(at+2,int(many)-1)+1)*int(ALIVE);i++) {
        if(shots[i].thick<=0) { i|=int(ALIVE)-1; continue; } // those that live come first
        Shot s=shots[i];
        float3 x=p-s.head, stem=s.root-s.head;
        float low=saturate(dot(x,stem)/max(dot(stem,stem),0.001)), far=length(x-low*stem);
        // Pointed while it goes up, round once the air has it; the stem under it is what comes after it, ever less of it.
        float tip=1-0.6*s.young*saturate(x.y/s.wide), round=s.wide*tip, neck=s.wide*lerp(0.8,0.4,low);
        float head=1-length(x)/round, below=(1-far/neck)*lerp(1,0.6,low)*(1-smoothstep(0.2,1.2,s.since)*saturate(3*low));
        float deep=max(head,below);
        o.z=min(o.z,max(min(length(x)-1.6*s.wide,far-1.6*neck),0));
        if(deep<-0.6) continue;
        float held=min(saturate(0.5+0.8*deep),0.95)*s.thick;
        // Its form stays with it from its birth and swells with it: fingers along its way at first, then ever larger round heads.
        float3 way=normalize(-stem), q=x/s.wide+s.seed*float3(1,1.7,0.6);
        float n=0.5+lerp(0.55,0.75,s.young)*(lerp(heap(q/2.2),heap((q-0.75*dot(x/s.wide,way)*way)/0.8),0.6*s.young)-0.5);
        if(fine) n+=0.4*(0.65*heap(q.zxy/0.7)+0.35*heap(q.yzx/0.3)-0.5);
        float share=held*held;
        o.x=1-(1-o.x)*(1-held);
        sum+=share*n; all+=share;
    }
    if(all>0) o.y=sum/all;
    return o;
}

/// What the grid holds, from four places about it: read once, thin haze would show the cells.
float2 spread(float3 uv) {
#ifdef DIMS
    float2 held=0;
    [unroll] for(int k=0;k<4;k++) held+=0.25*light.SampleLevel(linearClamp,uv+1.5*(float3(k==0||k==1,k==0||k==2,k==0||k==3)-0.5)/float3(BOX),0).xw;
    return held;
#else
    return dims.SampleLevel(linearClamp,uv,0).yz;
#endif
}

/// The spray at `p`: how much of it there is in the grid's cells, with its edges worn into billows that go with it. `shot` is `shotUp` there.
float spray(float3 p,float3 drift,out float3 shot) {
    shot=float3(0,0.5,99);
    float3 uv=airUv(b,p);
    if(any(uv<0) || any(uv>1)) return 0;
    float2 held=spread(uv);
    float3 q=p+drift;
    // Fine spray before the falling water, in wisps: the rolls of the bank would cut it off at their edge.
    float wisps=held.y<0.01 ? 0 : 0.45*held.y*saturate(2.8*heap(q*float3(1,0.35,1)/21)-0.75);
    // Where the air is left to itself: what the grid holds.
    float loose=b.clear.w, plain=3.4*held.x, size=(b.rim.w-b.pool.x)/54;
    if(loose>0) shot=shotUp(p,size);
    if(loose>0 && (plain>0.003 || shot.x>0)) {
        float2 off=p.xz-b.rim.xy;
        float n=billows(p,air.SampleLevel(linearClamp,uv,0).xyz,size);
        // Old spray tears where it is thin and keeps its form where it is thick.
        float whole=1-exp(-3*plain), least=0.6*(1-whole);
        float old=plain*lerp(1,saturate((n-least)/(1-least)*1.6),0.7*lerp(0.75,1,whole))*lerp(0.35,2,smoothstep(0.3,0.6,n));
        // Haze that is thin has no billows left: torn like that, it would hang there in single puffs.
        old=lerp(old,plain,0.7*(1-smoothstep(0.2,1,plain)));
        // Fresh by the foot it stands in bulges: they move the face of the whole body, not only its edge, and the face is crisp where it
        // is dense. What the body holds is drawn together in them, but for its thin edge, where they would be scraps.
        float foot=(lipAt(b,alongRim(b,off))-b.grid.y*b.pool.y-length(off))/size, fresh=(1-smoothstep(8,35,foot))*(1-smoothstep(0.45,0.75,(p.y-b.pool.x)/(54*size)));
        // Haze hangs low down, close to where the water lands: farther out it would fill the gaps between the bulges, and higher up the
        // falling water draws clear air along with it.
        float haze=min(old,0.3*(1-smoothstep(16,32,foot))*(1-smoothstep(0.25,0.55,(p.y-b.pool.x)/(54*size))));
        if(fresh>0) n=lerp(n,thrown(p,foot,size),saturate(5*fresh));
        // What is shot up is one body with the bank, and has one face with it: only its billows are its own.
        float bank=within(plain), share=shot.x/max(shot.x+bank,0.001), body=1-(1-bank)*(1-shot.x);
        n=lerp(n,shot.y,share);
        fresh=max(fresh,share);
        plain=-log(max(1-body,0.01))/1.5;
        // Thin spray has no face: cut into billows it would hang there in single puffs.
        plain=lerp(old,max(haze,smoothstep(0,lerp(0.3,0.1,smoothstep(1,6,plain)),body-(1-n))*6*plain*smoothstep(0.35,0.75,body)),fresh);
    }
    plain+=wisps;
    if(loose==1) return plain;
    float body=saturate(3.4*held.x);
    if(body<0.01) return lerp(wisps,plain,loose);
    float lumps=0.56*heap(q/67)+0.29*heap(q.zxy/29)+0.11*heap(q.yzx/11)+0.04*heap(q/4.3);
    // Rolls in a haze that thins out far beyond them.
    // What was thrown up last stands in crisp heads before the rest.
    float heads=smoothstep(0.62,0.85,heap(q.yzx/37+0.37))*smoothstep(0.25,0.7,body)*saturate(1.6-length(p-view.eye.xyz)/60);
    return lerp(wisps+lerp(body*body,smoothstep(0,lerp(0.85,0.18,heads),body-1.05*(1-lumps))*(1+5*heads),0.95),plain,loose);
}
float spray(float3 p,float3 drift) { float3 shot; return spray(p,drift,shot); }

#ifdef DIMS
[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 lot:SV_GroupID,uint within:SV_GroupIndex) {
    uint3 c=blocked(lot.x,within,uint3(8,8,1),2*BOX);
    c.z=uint(b.take.x)*c.z+uint(b.take.y); // frames that share a step do every so many layers each
    float3 p=corner(b)+0.5*(float3(c)+0.5)*b.grid.z;
    dims.Store(c,p.y<b.pool.x-b.grid.z ? 0 : float4(spray(p,drifting(b)*b.pool.z),spread(airUv(b,p)),0));
}
#else
/// The same as the light meets it, metres off.
float dimmed(float3 p) { float3 uv=airUv(b,p); return any(uv<0) || any(uv>1) ? 0 : dims.SampleLevel(linearClamp,uv,0).x; }

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 lot:SV_GroupID,uint own:SV_GroupIndex) {
    uint2 size=(uint2(view.size)+1)/2;
    // Where some frames share the parcels' step they share this too, a quarter of it each, and shaders/cascadesettle.slang puts it together.
    uint each=b.take.x>1 ? 2 : 1;
    uint2 few=(size+each-1)/each, to=tiled(lot.x,own,few), c=min(each*to+(each>1 ? uint2(quarter(b)) : uint2(0)),size-1);
    if(any(to>=few)) return;
#ifdef GONEM
    if(to.x>0) return;
#endif
    float2 screen=float2(c)+0.5, pixel=min(2*screen,view.size-0.5);
    float3 ray=viewRay(view,pixel);
    float3 origin=view.eye.xyz;
    int3 px=int3(int2(pixel),0);
    float end=min(3*b.rim.z,view.near/max(1e-6,depth.Load(px)*dot(ray,view.ray_z.xyz)));
    // As far as the falling water, where that hides what is behind it. It is broken and metres deep, so spray sinks into it little by little:
    // what is shot up beside it would else be cut straight off where it is seen from the edge.
    // Where it is marched beside this, that is as the last frame left it (shaders/cascadesettle.slang), at half the picture's size.
    int3 near=int3(b.take.w>0 ? int2(c) : int2(2*c/uint(b.weft.w)),0);
    if(b.take.w>0) {
        float before=far.Load(near).x;
        float4 clip=mul(b.was,float4(origin+(before>0 ? before : 1e4)*ray,1));
        float2 uv=clip.xy/max(clip.w,1e-6)*float2(0.5,-0.5)+0.5;
        if(clip.w>0 && all(uv>=0) && all(uv<1)) near.xy=int2(uv*view.size/2);
    }
    float at=far.Load(near).x;
    float deep=14*(b.rim.w-b.pool.x)/54, open_way=at>0 ? smoothstep(0.3,0.9,b.take.w>0 ? far.Load(near).y : body.Load(near).a) : 1;
    if(at>0) end=lerp(min(end,at+deep),end,open_way);
    float plane=ray.y<0 ? b.pool.x : b.rim.w+lerp(6,0.6*(b.rim.w-b.pool.x),b.clear.w);
    end=min(end,(plane-origin.y)/(ray.y<0 ? min(ray.y,-0.0001) : max(ray.y,0.0001)));
    if(end<=0) { fog.Store(to,float4(0,0,0,1)); away.Store(to,0); return; }
    float step=min(1.65,max(0.23,end/86));
    float j=0.5+0.26*(frac(52.982*frac(dot(screen,float2(0.06711,0.00584)))+frac(13*b.pool.z))-0.5);
    float tr=1, seen=0;
    float3 total=0;
    float3 drift=drifting(b)*b.pool.z;
    float3 sunlight=sky.sun_illuminance.rgb/PI, open=skyIrradiance(float3(0,1,0))/PI;
    // Drops throw light on mostly ahead: the bank is brightest towards the sun, the less so the more often it was thrown.
    float towards=dot(ray,b.sun.xyz);
    float3 bend=float3(0.7,0.4,0.2);
    float3 phase=min((1-bend*bend)/pow(1+bend*bend-2*bend*towards,1.5),4);
    float least=min(0.35*(b.rim.w-b.pool.x)/54,step), goes=step;
    [loop] for(float distance=j*step;distance<end && tr>0.01;distance+=goes) {
        float3 p=origin+distance*ray, shot;
        float here=spray(p,drift,shot);
        goes=clamp(shot.z,tr>DEEP ? least : 2*least,step); // up to the face of what is shot up, or that would show the steps as bands
        here*=lerp(saturate(1-(distance-at)/deep),1,open_way);
        if(here<0.003) continue;
        float4 data=light.SampleLevel(linearClamp,airUv(b,p),0);
        // Its own billows dim the sun first, then the bank as the grid has it.
        float alpha=1-exp(-THICK*here*goes), behind=dimmed(p+13*b.sun.xyz), beside=dimmed(p+4*b.sun.xyz), above=dimmed(p+float3(0,8,0));
        // Where the air is left to itself, the grid holds all of it, its own way to the sun too.
        float loose=b.clear.w;
        float shade=THICK*lerp(2*here+6*beside+11*behind+0.9*data.y+12*(1-data.z),1.3*data.y+(2*here+6*beside+11*behind),loose);
        // The first throws keep to the sun's way. Spray takes next to nothing of the light it throws on, so that much of it
        // comes through a deep bank, from everywhere: that the grid has (shaders/cascadebounce.slang).
        float2 many=glow.SampleLevel(linearClamp,airUv(b,p),0).xy;
        // Where the air is left to itself, one lobe stands for all throws: only the turned share of the way dims it. What was turned so often
        // that it comes from all round fades as in diffusion, by one over the way: a deep bank is grey, never black.
        float sun=lerp(0.25*dot(phase,float3(1,0.7,0.5)*exp(-shade*float3(1,0.35,0.12)))+many.x,1.4*PI*hgPhase(0.7,towards)*exp(-0.15*shade)+0.6*(1/(1+0.11*shade)-exp(-0.15*shade)),loose);
        float3 lit=sunlight*sun+open*many.y;
        // However often it was thrown, more light leaves a billow on the sun's side. The nearer the falling water, the more of
        // its light came through that.
        // A hollow gets its light from the few sides that are open, much of it off water, and so does the foot of the bank.
        // Far off, where the bank is thickest, light from everywhere fills its hollows.
        float open_=lerp(exp(-0.8*beside-0.9*behind-0.9*above),0.85,0.65*saturate(distance/70-0.5));
        // The face of a hollow lies deep in the body, that of a bulge at its edge, and light from all round gets less far in (after
        // Schneider, "Nubis", 2017); what does comes more off water and sky than off the sun.
        float bank=within(3.4*data.x), share=shot.x/max(shot.x+bank,0.001);
        // A puff that is only some metres through is not deep, however thick.
        float inside=lerp(bank,0.9*saturate(1.25*shot.x-0.5),share)*saturate(data.y/12);
        lit*=lerp(1,pow(max(1-inside,0.05),float3(0.6,0.5,0.46)),loose);
        // Behind the falling water it has only the light that comes through that.
        float edge=lipAt(b,alongRim(b,p.xz-b.rim.xy)), off_=length(p.xz-b.rim.xy);
        // Over the crest none falls beside it.
        float beneath=lerp(1,smoothstep(0,0.06*(b.rim.w-b.pool.x),b.rim.w-p.y),loose);
        lit*=lerp(1,0.3,loose*beneath*(1-share)*smoothstep(-0.5,1.5,off_-edge+b.pool.y*fallen(float3(0,b.rim.w-p.y,0))));
        // Where it is thin, it is the sky that is seen in it.
        lit*=lerp(lerp(1,float3(0.5,0.9,1),beneath),1,smoothstep(0,0.1,here));
        lit*=lerp(0.92,1.12,open_)*lerp(float3(0.8,0.98,1.03),1,saturate(2*open_))*lerp(float3(0.88,0.92,0.92),1.12,smoothstep(0.35,1,data.z))*lerp(1,b.foam.rgg,beneath*exp(-0.15*max(0,edge-b.grid.y*b.pool.y-off_)));
        // The darker, the more often its light has been through the fall's water.
        lit*=lerp(float3(0.88,1,1.05),float3(1.05,0.98,1.02),smoothstep(0.1,0.45,lit.g/sunlight.g));
        total+=tr*alpha*lit;
        seen+=tr*alpha*distance;
        tr*=1-alpha;
    }
    // Fine spray carried clear of the bank hangs over all of it, thinner upwards.
    float met=tr<0.999 ? seen/(1-tr) : 0;
    // Only over the pool: from where the way comes inside the rim and under the crest to where it leaves.
    float2 from=origin.xz-b.rim.xy;
    float along=max(dot(ray.xz,ray.xz),1e-6), mid=-dot(from,ray.xz)/along, half_=sqrt(max(mid*mid-(dot(from,from)-b.rim.z*b.rim.z)/along,0));
    float over=max(min(end,mid+half_)-max(max(0,mid-half_),ray.y<0 ? (b.rim.w-origin.y)/ray.y : 0),0);
    float veil=1-exp(-lerp(0.0001,0.003,b.clear.w)*min(over,250)*exp(-9*max(ray.y,0)));
    total+=tr*veil*(0.12*sunlight*float3(0.7,1,1)+open);
    fog.Store(to,float4(total,tr*(1-veil)));
    away.Store(to,float4(met,0,0,0));
}
#endif
