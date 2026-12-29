// The falling water at half the picture's size, through another of every four pixels each frame, which shaders/cascadesettle.slang
// puts together: a body of water and air marched through along each sightline, whose
// lumps fall with it and shade one another. The simulated liquid fills it along the near part of the rim, the river
// strip's sheet along the rest. It is lit as white water is: by the way its folds face the sun and the open sky, and the
// more often light is thrown on between the bubbles, the more it takes the water's colour.
import shared;
import sky;
import cascade;
import parcels;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture3D<float4> liquid;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture2D<float4> river;
Texture2D<float> depth;
Texture2D<float> grid;
Texture3D<float4> light;
[format("rgba16f")] WTexture2D<float4> body; // its light, and how much is seen through it
[format("rgba16f")] WTexture2D<float4> far; // x how many metres away it is, yzw how far it has come since the last frame, in metres
Texture2D<float4> heaps;
#ifdef PARCELS
Texture3D<float2> cloth; // how much of each cell is water, and what a metre of the drops in it dims that the air has torn off, from shaders/cascadeweave.slang
Texture3D<float4> veer; // and in cells twice as large
// What dims the light more than 0.375 metres off, in cells four times as large, from this file with SHINE: on four ways to the open sky, and on
// the fifth and to the sun.
#ifdef SHINE
[format("rgba16f")] WTexture3D<float4> ways;
[format("rgba16f")] WTexture3D<float4> rest;
#else
Texture3D<float4> ways;
Texture3D<float4> rest;
#endif
#endif
float heap(float3 p) { return billow(heaps,linearClamp,p); }

#ifndef REST
#define REST 0
#endif
#ifndef OUT
#define OUT 0.17
#endif
#ifndef NEAR
#define NEAR 0 // 1: the first two stretches at once
#endif
#ifndef SHARE
#define SHARE 0.06
#endif
/// What one metre of water that fills its place dims.
#ifdef PARCELS
static const float THICK=7;
#else
static const float THICK=6;
#endif

/// Metres across that a pixel covers at this distance.
static float covers=0;
/// How much of what is `across` metres wide a pixel can show: all from four pixels on, nothing of a single one.
float shown(float across) { return saturate(across/(3*max(covers,1e-4))-0.33); }

/// Rounded lumps that fall with the water, a third of `size` metres wide with smaller ones on them, and `tall` times as high where it falls at
/// 8 m/s: what left the lip together stays together, so a lump is drawn out as it speeds up. `up` looks that far above `q`.
float lumps(float3 q,float size,float tall,float up=0) {
    float age=fallen(q);
    // Slow across the sheet, so that a lump stays itself while the water about it stirs.
    float2 at=float2(q.x,(b.pool.z-age)*8/tall+up);
    // Aslant, or the table's rows show as tiers along the rim.
    return heap(float3(0.83*at.x+0.56*at.y,0.83*at.y-0.56*at.x,0.35*(q.z-b.pool.y*age))/size);
}

#ifdef PARCELS
/// Where `q` lies among the cells. They hold the water as it stood a moment ago, when the last of the frames that share a step had it whole
/// (src/render/cascade.zig, `sharers`): it has fallen on since.
float3 wovenAt(float3 q) {
#ifdef SHINE
    return weaveAt(b,b.weft,q)/WEAVE;
#endif
    float age=fallen(q), then=max(age-b.take.z,0);
    return weaveAt(b,b.weft,float3(q.x,q.y>0 ? 4.905*then*then : q.y,q.z-b.pool.y*(age-then)))/WEAVE;
}
/// How much of a place is water, and `about` it.
float wet(float3 q,out float about) {
    float3 uv=wovenAt(q);
    about=0;
    if(any(uv<0) || any(uv>1)) return 0;
    about=veer.SampleLevel(linearClamp,uv,0).w;
    return cloth.SampleLevel(linearClamp,uv,0).x;
}
/// How much the small lumps count about here: beaten to froth in some places, and smooth in others, no two stretches alike.
float beaten(float3 q) { return shown(0.4)<=0 ? 1 : 0.6+0.95*smoothstep(0.35,0.75,lumps(q,17,3)); }
/// That where the sightline is now: it is the same a hand's breadth on.
static float much=1;
/// Where the water is that small lumps have pushed out to `q`: they ride down with it, finer than its cells are.
float3 pushedBy(float3 q) {
    // From far off, and right at the lip, none of them shows.
    float sets=smoothstep(0.1,1,fallen(q));
    if(sets<=0 || shown(0.4)<=0) return q;
    float out_=0.33*shown(0.4)*(lumps(q,1.3,2.6)-0.5);
    if(covers<0.1) out_+=0.16*shown(0.15)*(lumps(q,0.5,3)-0.5);
    if(covers<0.05) out_+=0.09*shown(0.06)*(lumps(q,0.18,5)-0.5)+0.05*shown(0.03)*(lumps(q,0.08,6)-0.5);
    return q-float3(0,0,much*sets*out_);
}
float dense(float3 q,out float lump) {
    float about, here=wet(pushedBy(q),about);
    lump=saturate(0.5+0.3*log2((here+0.004)/(about+0.004)));
    return saturate(10*(here-0.008));
}
/// What a metre of those drops dims.
float veil(float3 q) {
    float3 uv=wovenAt(q);
    return any(uv<0) || any(uv>1) ? 0 : (0.4+fallen(q))*cloth.SampleLevel(linearClamp,uv,0).y;
}
/// What a metre there dims, water and drops, but for the small lumps on the water.
float dimmed(float3 q) {
    float3 uv=wovenAt(q);
    if(any(uv<0) || any(uv>1)) return 0;
    float2 here=cloth.SampleLevel(linearClamp,uv,0);
    return THICK*saturate(10*(here.x-0.008))+(0.4+fallen(q))*here.y;
}
/// What lies `reach` metres along `way`, looked at closer the nearer it is: the stretches from `first` to `end` of its six.
float before(float3 q,float3 way,float reach,int first,int end) {
    float sum=0, from=first==0 ? 0 : reach*float(1<<first)/64;
    [unroll] for(int k=first==0 ? NEAR : first;k<end;k++) {
        float to=reach*float(1<<k)/32;
        sum+=(to-from)*dimmed(q+0.5*(from+to)*way);
        from=to;
    }
    return sum;
}
/// The ways to the open sky.
static const float3 OPEN[5]={normalize(float3(0,-0.2,1)),normalize(float3(0,-1,0.5)),normalize(float3(1,-0.3,0.6)),normalize(float3(-1,-0.3,0.6)),normalize(float3(0,0.8,0.8))};
/// Whether more or less than the mean comes down about here, -0.5 to 0.5.
float stream(float3 q) {
    float about;
    wet(q,about);
    return clamp(0.25*log2((about+0.002)/(1.2/length(float2(b.pool.y,9.81*fallen(q)))/(1+fallen(q)))),-0.5,0.5);
}
float pushed(float3 q) { return 0.6; }
#else
/// How much of a place falling water fills, 0 to 1. It thins as it speeds up, and spreads.
float filled(float3 q) {
    float age=fallen(q);
    float3 uv=jetUv(b,q);
    float inside=smoothstep(0.004,0.06,min(uv.x,1-uv.x));
    float cells=0, strip=0;
    // Two samples a cell apart: the liquid's parcels are too few to fill every cell where it has thinned.
    float3 beside=float3(0.6/384,1.1/112,0);
    if(inside>0 && all(uv>0.004) && all(uv<0.996)) cells=0.5*(liquid.SampleLevel(linearClamp,uv+beside,0).w+liquid.SampleLevel(linearClamp,uv-beside,0).w)/(0.35+5*b.pool.y/length(float2(b.pool.y,9.81*age)));
    if(inside<1) {
        float u=alongJet(b,q.x);
        if(u<1) {
            float4 field=river.SampleLevel(linearClamp,stripUv(u,clamp(32+127*age/b.grid.y,32,159)),0);
            float reach=0.5*field.x+0.35+0.55*age;
            strip=saturate(1.6-1.6*abs(q.z-age*field.y-field.z)/reach)*saturate(0.6+0.6*field.x)*step(-0.6,q.y);
        }
    }
    return saturate(lerp(strip,cells,inside));
}

/// How much more water than the mean comes down here, -0.5 to 0.5: the lip's shelves part it into streams metres wide,
/// which wander slowly, with thin water between them.
float stream(float3 q) {
    float left=0.12*(b.pool.z-fallen(q));
    float4 wide=rough(noise,wrap,float2(q.x/8.3,left));
    float strands=0.4*wide.x+0.45*rough(noise,wrap,float2(q.x/3.3+2*wide.y,1.7*left+40)).y+0.3*shown(0.9)*rough(noise,wrap,float2(q.x/1.3+wide.z,2.3*left+80)).x;
    return clamp(2*strands,-0.5,0.5);
}

/// How far out of the hollows the water at `q` is, 0 to 1: lumps on lumps, and the strands it is torn into as it falls, each
/// many times longer than wide, down to the finest a pixel shows. Each is as often over as under its mean, so that the
/// water is as thick from far off as from near.
float raised(float3 q) {
    float left=b.pool.z-fallen(q);
    float sum=0.12*(lumps(q,9.7,1.6)-0.5);
    float much=shown(1.3);
    if(much>0) sum+=0.15*much*(lumps(q,3.9,2)-0.5);
    much=shown(0.5);
    if(much>0) {
        // Clumps with a crisp top that trail off below, where the air takes from them.
        float clumps=smoothstep(0.25,1,max(lumps(q,1.45,1.7),0.8*lumps(q,1.45,1.7,0.3)));
        float4 torn=rough(noise,wrap,float2(q.x/0.8,left*1.1));
        sum+=much*(0.28*(clumps-0.45)+0.05*(torn.z+0.4*torn.x));
    }
    much=shown(0.17);
    if(much>0) sum+=much*(0.09*(lumps(q,0.5,2.6)-0.5)+0.03*rough(noise,wrap,float2(q.x/0.21,left*2.3+7)).y);
    // Threads, which the shutter leaves standing where all else runs together along the fall.
    much=shown(0.06);
    if(much>0) sum+=much*(0.04*(lumps(q,0.18,3)-0.5)+0.02*rough(noise,wrap,float2(q.x/0.07,left*4.1+19)).x);
    return saturate(0.55+1.5*sum+0.8*stream(q));
}

/// How far its lumps push the water's surface out, metres.
float pushed(float3 q) { return lerp(0.25,1.9,smoothstep(0.1,1.5,fallen(q))); }

/// The water's density at `q`, its surface pushed out and hollowed by the lumps it falls in, the more the longer it
/// has fallen; `lump` is `raised` there.
float dense(float3 q,out float lump) {
    float worn=smoothstep(0.1,1.5,fallen(q));
    lump=raised(q);
    float full=filled(q-float3(0,0,pushed(q)*(lump-0.7)));
    return saturate((full-lerp(0.1,0.4,worn)*(1-lump))/lerp(0.2,0.5,worn));
}

#endif
/// A direction of the world's in the jet's own: along the lip, down and inwards, `n` being out from the middle. And back.
float3 toSheet(float3 v,float2 n) { return float3(dot(v.xz,float2(n.y,-n.x)),-v.y,-dot(v.xz,n)); }
float3 fromSheet(float3 v,float2 n) { float2 xz=v.x*float2(n.y,-n.x)-v.z*n; return float3(xz.x,-v.y,xz.y); }

/// The sun's way through the sheet at `q`, where the rim slants and so does the sheet.
float3 through(float3 q,float2 n,out float slant) {
    float3 sun=toSheet(b.sun.xyz,n);
    float u=alongJet(b,q.x);
    slant=(lipAt(b,u+0.01)-lipAt(b,u-0.01))/(0.02*b.arc.y*b.rim.z);
    return sun+float3(0,0,slant*sun.x);
}

#ifdef SHINE
[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 lot:SV_GroupID,uint within:SV_GroupIndex) {
    uint3 c=blocked(lot.x,within,uint3(8,2,4),WEAVE/4);
    float3 at=4*(float3(c)+0.5);
    if(at.x+4<b.sight.z || at.x-4>b.sight.w) return;
    float row=at.y*weaveRow(b)+sqrt(ABOVE), slant;
    float3 q=float3(b.weft.x+FINEST*WIDENS*sinh((at.x-b.weft.y)/WIDENS),row*row-2*ABOVE,0);
    q.z=(at.z-BEFORE)*weaveDeep(q)+b.pool.y*fallen(q);
    float3 across=through(q,normalize(fromJet(b,q).xz-b.rim.xy),slant);
    float4 four;
    [unroll] for(int k=0;k<4;k++) four[k]=before(q,OPEN[k],3,3,6);
    ways.Store(c,four);
    rest.Store(c,float4(before(q,OPEN[4],3,3,6),before(q,across,6,2,6),0,0));
}
#else
[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 lot:SV_GroupID,uint within:SV_GroupIndex) {
    uint each=uint(b.weft.w);
    uint2 size=(uint2(view.size)+each-1)/each;
    uint2 c=tiled(lot.x,within,size);
    if(any(c>=size)) return;
#ifdef GONEW
    if(c.x>0) return;
#endif
    float2 pixel=min(each*float2(c)+b.turn.xy+0.5,view.size-0.5);
    float3 ray=viewRay(view,pixel), origin=view.eye.xyz;
    float along=dot(ray,view.ray_z.xyz);
    int3 px=int3(int2(pixel),0);
    float z=grid.Load(px);
    // Well before the sheet the river strip knows: seen along the fall, folds stand out far ahead of it.
    // Just above its edge that is where the sheet below starts, or a ray that grazes near water runs out of steps on its way.
    float first=z>0 ? z : grid.Load(int3(px.x,min(px.y+int(view.size.y)/20,int(view.size.y)-1),0));
    float t=first>0 ? max(0,view.near/(first*along)-(z>0 ? 20 : 5)) : 0;
    float end=min(3*b.rim.z,view.near/max(1e-6,depth.Load(px)*along));
    if(z>0) end=min(end,view.near/(z*along)+14.5);
    if(ray.y!=0) end=min(end,((ray.y>0 ? b.rim.w+1.4 : b.pool.x)-origin.y)/ray.y);
    float seen=0, tr=1, lump, other, air=0, since=0;
    float3 total=0, lit=0;
    bool anew=true;
    // The sky's half of what is about, and what the bright mist and the fall across the pool throw back, in their colour.
    float3 sunlight=sky.sun_illuminance.rgb/PI, skylight=0.65*skyIrradiance(float3(0,1,0))/PI+0.09*b.foam.rgb*sunlight;
    float3 pale=b.foam.rgb*(0.2*sunlight+skylight);
    t+=max(0.07,0.004*t)*frac(52.982*frac(dot(float2(c),float2(0.06711,0.00584)))+0.618*(view.frame&63));
#ifdef PARCELS
    // The strip's sheet says little of where the parcels are.
    t=max(0.07,0.004*max(t,20))*frac(52.982*frac(dot(float2(c),float2(0.06711,0.00584)))+0.618*(view.frame&63));
    end=min(3*b.rim.z,view.near/max(1e-6,depth.Load(px)*along));
    if(ray.y!=0) end=min(end,((ray.y>0 ? b.rim.w+1.4 : b.pool.x)-origin.y)/ray.y);
    const int most=400;
#else
    const int most=160;
#endif
    [loop] for(int i=0;i<most && t<end && tr>max(0.02,REST);i++) {
        float3 p=origin+t*ray;
        float3 q=toJet(b,p);
        // Clear of all that falls: on to where some could begin.
        #ifdef PARCELS
        float clear=max(q.z-b.pool.y*fallen(q)-47*weaveDeep(q),-q.y-1.5);
#else
        float clear=max(q.z-1.25*b.pool.y*fallen(q)-2.5,-q.y-1.6);
#endif
        if(clear>0.3) { anew=true; air=0.7*clear; t+=air; continue; }
#ifdef PARCELS
        // Behind what is thrown clear, water runs down the rock, in deep shade.
        if(q.z<-0.8 && q.y>0.8) { covers=t/view.proj_px; total+=tr*lerp(b.clear.rgb,b.foam.rgb,0.6*lumps(q,1.1,4))*pale; seen+=tr*t; tr=0; break; }
#endif
        if(q.z<-2.5) { if(t>3) break; t+=0.5; continue; }
        // Little of what lies deeper in is seen: longer steps do.
        float step=max(0.07,0.004*t)*(tr>0.4 ? 1 : 2);
        covers=t/view.proj_px;
#if defined(PARCELS) && defined(CHEAP)
        float3 raw=wovenAt(q);
        float2 held=any(raw<0) || any(raw>1) ? 0 : cloth.SampleLevel(linearClamp,raw,0);
        float here=0;
        if(held.x>=0.0005*CHEAP) { much=beaten(q); here=dense(q,other); }
#elif defined(PARCELS)
        much=beaten(q);
        float here=dense(q,other); // what is about it, only where it is lit
#else
        float here=dense(q,lump);
#endif
#if defined(PARCELS) && defined(CHEAP)
        float thin=(0.4+fallen(q))*held.y;
#elif defined(PARCELS)
        float thin=veil(q);
#else
        const float thin=0;
#endif
        if(here<0.004 && thin<0.02) {
            anew=true;
            air=2*step;
            // There is spray between the streams, so that nothing behind them shows dark.
#ifndef PARCELS
            if(q.z<b.pool.y*fallen(q)) {
                float between=1-exp(-0.25*air*saturate(2*fallen(q)-0.4));
                total+=tr*between*pale;
                seen+=tr*between*t;
                tr*=1-between;
            }
#endif
            t+=air;
            continue;
        }
        if(air>0 && here>=0.004) {
            // Out of the air into water: back to its very edge, or where the steps happen to fall shows as dots.
            float from=t-air;
            [unroll] for(int k=0;k<4;k++) { float mid=0.5*(from+t); if(dense(toJet(b,origin+mid*ray),other)<0.004) from=mid; else t=mid; }
            air=0;
            t+=0.35*step;
            p=origin+t*ray;
            q=toJet(b,p);
            here=dense(q,lump);
        }
        // Deeper in, where little of it is still seen, it is lit as just before.
        // Lit anew once what has been seen since, this step with it, counts for something.
        float alpha=1-exp(-(THICK*here+thin)*step);
        bool due=anew || (tr>0.4 && since+tr*alpha>=SHARE);
#ifdef ALONG
        due=due || (tr>0.4 && since+tr*alpha>=ALONG*SHARE && WaveActiveAnyTrue(due));
#endif
        if(due) {
            since=0;
            anew=false;
#ifdef PARCELS
            dense(q,lump);
#endif
            float2 n=normalize(p.xz-b.rim.xy);
            float3 sun=toSheet(b.sun.xyz,n);
            float slant;
            float3 across=through(q,n,slant);
            // How far the water here faces the sun: thinner and lower towards it than away from it, over what a pixel shows.
            float3 beside=(1+0.011*t)*across;
            float low, high;
            float towards=dense(q+beside,low);
            float facing=0.42+0.35*(dense(q-beside,high)-towards)+0.7*(high-low);
            // And its folds, as finely as a pixel shows them: how they turn its surface from the way the whole sheet faces.
            float3 down=normalize(float3(0,9.81*fallen(q),b.pool.y)), out_=float3(0,-down.z,down.y);
            float e=max(0.03,1.5*covers);
#ifdef PARCELS
            e=max(0.09,2*covers);
#ifdef FOUR
            // From the corners of a tetrahedron.
            float3 rise=0;
            [unroll] for(int k=0;k<4;k++) {
                float3 to=float3(k==0||k==1 ? 1 : -1,k==0||k==2 ? 1 : -1,k==0||k==3 ? 1 : -1);
                rise+=to*wet(pushedBy(q+0.7*to*float3(e,2*e,e)),other);
            }
            rise*=0.5/0.7;
#else
            float3 rise=float3(wet(pushedBy(q+float3(e,0,0)),other)-wet(pushedBy(q-float3(e,0,0)),other),wet(pushedBy(q+float3(0,2*e,0)),other)-wet(pushedBy(q-float3(0,2*e,0)),other),wet(pushedBy(q+float3(0,0,e)),other)-wet(pushedBy(q-float3(0,0,e)),other));
#endif
            float3 face=normalize(0.6*(out_+float3(slant,0,0))-rise/(length(rise)+0.02));
#else
            float2 fold=pushed(q)*(float2(raised(q+float3(e,0,0)),raised(q+e*down))-lump)/e;
            float3 face=normalize(out_-float3(fold.x-slant,0,0)-fold.y*down);
#endif
            facing=saturate(facing+0.5*dot(face-out_,sun));
#ifdef PARCELS
            facing=saturate(0.35+0.65*dot(face,sun));
#endif
            // What dims the light is further off: without the smallest lumps.
            covers=max(covers,0.51);
            float shade=0.6*towards+1.3*dense(q+1.5*across,other)+2.5*dense(q+4*across,other);
            // Below the crest the ground behind it stands before a sun on that side, and the bank of spray before any.
            float2 crossing=p.xz-b.rim.xy+b.sun.xz*max(q.y,0)/max(b.sun.y,0.02);
            float reached=smoothstep(-0.03,0.03,(lipAt(b,alongRim(b,crossing))-length(crossing))/b.rim.z);
            float3 dims=airUv(b,p);
            if(all(dims>0) && all(dims<1)) shade+=0.06*light.SampleLevel(linearClamp,dims,0).y;
            float3 sunny=sunlight*reached*(0.22*facing*exp(-1.1*shade)+0.16*exp(-0.15*shade));
#ifdef PARCELS
            // Thrown on from drop to drop, light gets deeper than it came straight.
            // From a little before the water: a cell holds what lies deeper in as well.
            float3 cell=wovenAt(q)+float3(0,0,OUT/20.0);
            float4 four=ways.SampleLevel(linearClamp,cell,0), last=rest.SampleLevel(linearClamp,cell,0);
#ifdef WHOLE
            four=float4(before(q,OPEN[0],3,3,6),before(q,OPEN[1],3,3,6),before(q,OPEN[2],3,3,6),before(q,OPEN[3],3,3,6)); last=float4(before(q,OPEN[4],3,3,6),before(q,across,6,2,6),0,0);
#endif
            shade=before(q,across,6,0,2)+last.y;
            if(all(dims>0) && all(dims<1)) shade+=0.06*light.SampleLevel(linearClamp,dims,0).y;
            // The more aslant it comes to the whole sheet, the less of it there is for a metre of that.
            float slanting=smoothstep(0.1,0.5,dot(normalize(out_+float3(slant,0,0)),sun));
            sunny=sunlight*reached*(lerp(0.4,1,slanting)*0.24*facing*exp(-shade)+slanting*thrownOn(shade,0));
#endif
            // The open sky is on its pool's side only.
            float open=exp(-1.1*dense(q+float3(0,-0.5,0.7),other)-1.3*dense(q+float3(0,-1,2),other)-dense(q+float3(0,-1.5,4.5),other));
#ifdef PARCELS
            open=0;
            [unroll] for(int k=0;k<5;k++) open+=0.2*exp(-0.3*(before(q,OPEN[k],3,0,3)+(k<4 ? four[k] : last.x)));
#endif
            covers=t/view.proj_px;
            open*=lerp(0.3,1,smoothstep(0.2,0.65,lump))*saturate(1+0.7*dot(face-out_,float3(0,-0.82,0.57)));
            // Out of a hollow light has been thrown on more often, and keeps more of the water's colour, and in the shade, which
            // looks at what stands in the sun, all has come through some of it. So does the thin water between the streams, which beats less air into itself.
            float full=stream(q), age=fallen(q);
#ifdef PARCELS
            float4 shelves, steps, rills;
            ledges(noise,wrap,q.x,shelves,steps,rills);
            // In the shade little of the foam shows yet, but for the thickest streams, white from the lip on.
            float whole=calm(shelves,steps,rills)*lerp(0.6,1,reached*slanting)+0.6*(1-reached*slanting);
            float white=smoothstep(whole,whole+lerp(0.4,0.6,reached*slanting),lerp(0.6,1,reached*slanting)*age+1.4*(lump-0.5)+lerp(4,0.5,reached*slanting)*full);
#else
            float white=smoothstep(0.1,1.1,age+0.8*full)*smoothstep(-0.35,0.35,1.1*full+0.7*(lump-0.5)+0.14*(age-1.2)-0.12*(1-reached));
#endif
#ifdef PARCELS
            float3 keeps=lerp(lerp(b.clear.rgb,b.foam.rgb,lerp(0.1,0.8,reached*slanting)*smoothstep(0.3,1.6,age)),b.foam.rgb,white);
#else
            float3 keeps=lerp(lerp(b.clear.rgb,b.foam.rgb,0.8*smoothstep(0.3,1.6,age)),b.foam.rgb,white);
#endif
#ifndef PARCELS
            // Before the fullest streams hangs what they throw off, nearly white.
            keeps=lerp(keeps,0.5+0.5*b.foam.rgb,0.8*smoothstep(-0.05,0.35,full+0.5*(lump-0.5))*smoothstep(0.3,1,age));
            // In the shade its ridges, full of air, stand out white from dark water.
            keeps=lerp(keeps,1,0.7*(1-reached)*smoothstep(0.6,0.95,lump+0.3*full));
#endif
            float often=lerp(1.35,1+0.8*(1-open*facing),reached);
#ifdef PARCELS
            often=lerp(1.8,0.75,0.5*open+0.5*exp(-0.3*shade))+0.3*(1-white);
            // On the side away from the sun only what stands out of the hollows sees the sky.
            reached*=slanting;
            // Much of its light comes off the bright bank before it.
            // So does the foam of the thick streams, though they stand in their own shade.
            float stands=max(smoothstep(0.45,0.85,open),0.6*white);
            often=lerp(lerp(2,0.7,stands)+0.3*(1-white),often,reached);
            open=lerp(lerp(0.45,1,stands),open,reached);
            float3 about_=lerp(0.4*skylight+0.13*b.foam.rgg*sunlight,0.45*skylight+0.09*b.foam.rgg*sunlight,reached);
            // What the open sky does not reach is lit by the white water about it.
            lit=pow(keeps,often)*(sunny+about_*open+lerp(0.012,0.1,reached)*(1-open)*b.foam.rgg*sunlight);
            // Without air in it, it is lit through from the sky behind the crest as well.
            lit*=lerp(lerp(1,2.1,white),1,reached);
#else
            lit=pow(keeps,often)*(sunny+(skylight+0.09*(1-reached)*b.foam.rgb*sunlight)*(0.3+0.7*open));
#endif
            // While it is still whole and clear it is glass: the sky lies on it, and the sun on its folds.
            float glass=1-white;
            if(glass>0.02) {
                float3 at=toSheet(ray,n);
                float3 back=reflect(at,face), half_=normalize(sun-at);
#ifdef PARCELS
                back.y=-abs(back.y); // below lies the bank of spray, as bright as the sky
#endif
                float grazing=0.02+0.98*pow(1-saturate(-dot(at,face)),5), nh=saturate(dot(half_,face)), den=1-0.96*nh*nh;
#ifdef PARCELS
                glass*=0.4;
#endif
                lit+=0.35*glass*(grazing*open*skyDiffuse(fromSheet(back,n))+reached*exp(-shade)*sky.sun_illuminance.rgb*saturate(dot(sun,face))
                    *(0.02+0.98*pow(1-saturate(-dot(at,half_)),5))*0.04/(PI*den*den)/(4*max(0.15,-dot(at,face))));
            }
        }
        total+=tr*alpha*lit;
        seen+=tr*alpha*t;
        since+=tr*alpha;
        tr*=1-alpha;
        t+=step;
    }
    if(tr>0 && tr<=REST) { total/=1-tr; seen/=1-tr; tr=0; } // what little is behind looks as what is before it
    body.Store(c,float4(total,tr));
    if(tr>=0.995) { far.Store(c,0); return; }
    float3 p=origin+seen/(1-tr)*ray;
    float2 n=normalize(p.xz-b.rim.xy);
    // Only where it is most of what is seen.
    far.Store(c,float4(seen/(1-tr),tr<0.5 ? b.pool.w*float3(-n.x*b.pool.y,-9.81*fallen(toJet(b,p)),-n.y*b.pool.y) : 0));
}
#endif
