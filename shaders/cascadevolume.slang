// The falling water at half the picture's size, through another of every four pixels each frame, which shaders/cascadesettle.slang
// puts together: a body of water and air marched through along each sightline, whose
// lumps fall with it and shade one another. The simulated liquid fills it along the near part of the rim, the river
// strip's sheet along the rest. It is lit as white water is: by the way its folds face the sun and the open sky, and the
// more often light is thrown on between the bubbles, the more it takes the water's colour.
import shared;
import sky;
import cascade;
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

/// What one metre of water that fills its place dims.
static const float THICK=6;

/// Metres across that a pixel covers at this distance.
static float covers=0;
/// How much of what is `across` metres wide a pixel can show: all from four pixels on, nothing of a single one.
float shown(float across) { return saturate(across/(3*max(covers,1e-4))-0.33); }

/// Seconds since the water at `q` left the lip.
float fallen(float3 q) { return sqrt(max(q.y,0)/4.905); }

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

/// Rounded lumps that fall with the water, a third of `size` metres wide with smaller ones on them, and `tall` times as high where it falls at
/// 8 m/s: what left the lip together stays together, so a lump is drawn out as it speeds up. `up` looks that far above `q`.
float lumps(float3 q,float size,float tall,float up=0) {
    float age=fallen(q);
    // Slow across the sheet, so that a lump stays itself while the water about it stirs.
    float2 at=float2(q.x,(b.pool.z-age)*8/tall+up);
    // Aslant, or the table's rows show as tiers along the rim.
    return billow(float3(0.83*at.x+0.56*at.y,0.83*at.y-0.56*at.x,0.35*(q.z-b.pool.y*age))/size);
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

/// A direction of the world's in the jet's own: along the lip, down and inwards, `n` being out from the middle. And back.
float3 toSheet(float3 v,float2 n) { return float3(dot(v.xz,float2(n.y,-n.x)),-v.y,-dot(v.xz,n)); }
float3 fromSheet(float3 v,float2 n) { float2 xz=v.x*float2(n.y,-n.x)-v.z*n; return float3(xz.x,-v.y,xz.y); }

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint2 size=(uint2(view.size)+1)/2;
    uint2 c=uint2(id.x%size.x,id.x/size.x);
    if(c.y>=size.y) return;
    float2 pixel=min(2*float2(c)+b.turn.xy+0.5,view.size-0.5);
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
    float seen=0, tr=1, lump, other, air=0;
    float3 total=0, lit=0;
    bool anew=true;
    // The sky's half of what is about, and what the bright mist and the fall across the pool throw back, in their colour.
    float3 sunlight=sky.sun_illuminance.rgb/PI, skylight=0.65*skyIrradiance(float3(0,1,0))/PI+0.09*b.foam.rgb*sunlight;
    float3 pale=b.foam.rgb*(0.2*sunlight+skylight);
    t+=max(0.07,0.004*t)*frac(52.982*frac(dot(float2(c),float2(0.06711,0.00584)))+0.618*(view.frame&63));
    [loop] for(int i=0;i<160 && t<end && tr>0.02;i++) {
        float3 p=origin+t*ray;
        float3 q=toJet(b,p);
        // Clear of all that falls: on to where some could begin.
        float clear=max(q.z-1.25*b.pool.y*fallen(q)-2.5,-q.y-1.6);
        if(clear>0.3) { anew=true; air=0.7*clear; t+=air; continue; }
        if(q.z<-2.5) { if(t>3) break; t+=0.5; continue; }
        // Little of what lies deeper in is seen: longer steps do.
        float step=max(0.07,0.004*t)*(tr>0.4 ? 1 : 2);
        covers=t/view.proj_px;
        float here=dense(q,lump);
        if(here<0.004) {
            anew=true;
            air=2*step;
            // There is spray between the streams, so that nothing behind them shows dark.
            if(q.z<b.pool.y*fallen(q)) {
                float between=1-exp(-0.25*air*saturate(2*fallen(q)-0.4));
                total+=tr*between*pale;
                seen+=tr*between*t;
                tr*=1-between;
            }
            t+=air;
            continue;
        }
        if(air>0) {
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
        if(anew || tr>0.4) {
            anew=false;
            float2 n=normalize(p.xz-b.rim.xy);
            float3 sun=toSheet(b.sun.xyz,n);
            // Where the rim slants, so does the sheet: `across` is the sun's way through it.
            float u=alongJet(b,q.x), slant=(lipAt(b,u+0.01)-lipAt(b,u-0.01))/(0.02*b.arc.y*b.rim.z);
            float3 across=sun+float3(0,0,slant*sun.x);
            // How far the water here faces the sun: thinner and lower towards it than away from it, over what a pixel shows.
            float3 beside=(1+0.011*t)*across;
            float low, high;
            float towards=dense(q+beside,low);
            float facing=0.42+0.35*(dense(q-beside,high)-towards)+0.7*(high-low);
            // And its folds, as finely as a pixel shows them: how they turn its surface from the way the whole sheet faces.
            float3 down=normalize(float3(0,9.81*fallen(q),b.pool.y)), out_=float3(0,-down.z,down.y);
            float e=max(0.03,1.5*covers);
            float2 fold=pushed(q)*(float2(raised(q+float3(e,0,0)),raised(q+e*down))-lump)/e;
            float3 face=normalize(out_-float3(fold.x-slant,0,0)-fold.y*down);
            facing=saturate(facing+0.5*dot(face-out_,sun));
            // What dims the light is further off: without the smallest lumps.
            covers=max(covers,0.51);
            float shade=0.6*towards+1.3*dense(q+1.5*across,other)+2.5*dense(q+4*across,other);
            // Below the crest the ground behind it stands before a sun on that side, and the bank of spray before any.
            float2 crossing=p.xz-b.rim.xy+b.sun.xz*max(q.y,0)/max(b.sun.y,0.02);
            float reached=smoothstep(-0.03,0.03,(lipAt(b,alongRim(b,crossing))-length(crossing))/b.rim.z);
            float3 dims=airUv(b,p);
            if(all(dims>0) && all(dims<1)) shade+=0.06*light.SampleLevel(linearClamp,dims,0).y;
            float3 sunny=sunlight*reached*(0.22*facing*exp(-1.1*shade)+0.16*exp(-0.15*shade));
            // The open sky is on its pool's side only.
            float open=exp(-1.1*dense(q+float3(0,-0.5,0.7),other)-1.3*dense(q+float3(0,-1,2),other)-dense(q+float3(0,-1.5,4.5),other));
            covers=t/view.proj_px;
            open*=lerp(0.3,1,smoothstep(0.2,0.65,lump))*saturate(1+0.7*dot(face-out_,float3(0,-0.82,0.57)));
            // Out of a hollow light has been thrown on more often, and keeps more of the water's colour, and in the shade, which
            // looks at what stands in the sun, all has come through some of it. So does the thin water between the streams, which beats less air into itself.
            float full=stream(q), age=fallen(q);
            float white=smoothstep(0.1,1.1,age+0.8*full)*smoothstep(-0.35,0.35,1.1*full+0.7*(lump-0.5)+0.14*(age-1.2)-0.12*(1-reached));
            float3 keeps=lerp(lerp(b.clear.rgb,b.foam.rgb,0.8*smoothstep(0.3,1.6,age)),b.foam.rgb,white);
            // Before the fullest streams hangs what they throw off, nearly white.
            keeps=lerp(keeps,0.5+0.5*b.foam.rgb,0.8*smoothstep(-0.05,0.35,full+0.5*(lump-0.5))*smoothstep(0.3,1,age));
            // In the shade its ridges, full of air, stand out white from dark water.
            keeps=lerp(keeps,1,0.7*(1-reached)*smoothstep(0.6,0.95,lump+0.3*full));
            lit=pow(keeps,lerp(1.35,1+0.8*(1-open*facing),reached))*(sunny+(skylight+0.09*(1-reached)*b.foam.rgb*sunlight)*(0.3+0.7*open));
            // While it is still whole and clear it is glass: the sky lies on it, and the sun on its folds.
            float glass=1-white;
            if(glass>0.02) {
                float3 at=toSheet(ray,n);
                float3 back=reflect(at,face), half_=normalize(sun-at);
                float grazing=0.02+0.98*pow(1-saturate(-dot(at,face)),5), nh=saturate(dot(half_,face)), den=1-0.96*nh*nh;
                lit+=0.35*glass*(grazing*open*skyDiffuse(fromSheet(back,n))+reached*exp(-shade)*sky.sun_illuminance.rgb*saturate(dot(sun,face))
                    *(0.02+0.98*pow(1-saturate(-dot(at,half_)),5))*0.04/(PI*den*den)/(4*max(0.15,-dot(at,face))));
            }
        }
        float alpha=1-exp(-THICK*here*step);
        total+=tr*alpha*lit;
        seen+=tr*alpha*t;
        tr*=1-alpha;
        t+=step;
    }
    body.Store(c,float4(total,tr));
    if(tr>=0.995) { far.Store(c,0); return; }
    float3 p=origin+seen/(1-tr)*ray;
    float2 n=normalize(p.xz-b.rim.xy);
    // Only where it is most of what is seen.
    far.Store(c,float4(seen/(1-tr),tr<0.5 ? b.pool.w*float3(-n.x*b.pool.y,-9.81*fallen(toJet(b,p)),-n.y*b.pool.y) : 0));
}
