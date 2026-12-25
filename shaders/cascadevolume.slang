// The falling water at half the picture's size: a body of water and air marched through along each sightline, whose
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
[format("rgba16f")] WTexture2D<float4> body; // its light, and how much is seen through it
[format("rgba16f")] WTexture2D<float4> far; // x how many metres away it is, yzw how far it has come since the last frame, in metres

/// What one metre of water that fills its place dims.
static const float THICK=6;

/// How much of the smallest lumps a pixel can show at this distance.
static float fine=1;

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
        float u=frac((q.x/b.rim.z+b.arc.x-b.grid.w)/(2*PI))*2*PI/b.arc.y;
        if(u<1) {
            float4 field=river.SampleLevel(linearClamp,stripUv(u,clamp(32+127*age/b.grid.y,32,159)),0);
            float reach=0.5*field.x+0.35+0.55*age;
            strip=saturate(1.6-1.6*abs(q.z-age*field.y-field.z)/reach)*saturate(0.25+field.x)*step(-0.6,q.y);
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
    return 0.45*wide.x+0.55*rough(noise,wrap,float2(q.x/3.3+2*wide.y,1.7*left+40)).y;
}

/// The water's density at `q`, its surface pushed out and hollowed by the lumps it falls in, the more the longer it
/// has fallen; `lump` is how far out of the hollows it is, 0 to 1.
float dense(float3 q,out float lump) {
    float worn=smoothstep(0.1,1.5,fallen(q));
    float small=0.35;
    if(fine>0) {
        // Torn into strands as it falls, each many times longer than wide.
        float4 torn=rough(noise,wrap,float2(q.x/0.8,(b.pool.z-fallen(q))*1.1));
        float strands=0.5+torn.z+0.4*torn.x;
        // Clumps with a crisp top that trail off below, where the air takes from them.
        float clumps=smoothstep(0.25,1,max(lumps(q,1.45,4),0.8*lumps(q,1.45,4,0.3)));
        small=lerp(small,0.30*clumps+0.24*lumps(q,0.5,4)+0.20*strands,fine);
    }
    lump=saturate(0.5+1.5*(0.26*lumps(q,9.7,2)+small-0.5)+0.5*stream(q));
    float full=filled(q-float3(0,0,lerp(0.35,1.2,worn)*(lump-0.7)));
    return saturate((full-lerp(0.1,0.5,worn)*(1-lump))/0.5);
}

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint2 size=(uint2(view.size)+1)/2;
    uint2 c=uint2(id.x%size.x,id.x/size.x);
    if(c.y>=size.y) return;
    float2 pixel=min(2*float2(c)+1,view.size-0.5);
    float3 ray=viewRay(view,pixel), origin=view.eye.xyz;
    float along=dot(ray,view.ray_z.xyz);
    int3 px=int3(int2(pixel),0);
    float z=grid.Load(px);
    // Well before the sheet the river strip knows: seen along the fall, folds stand out far ahead of it.
    // Just above its edge that is where the sheet below starts, or a ray that grazes near water runs out of steps on its way.
    float first=z>0 ? z : grid.Load(int3(px.x,min(px.y+int(view.size.y)/20,int(view.size.y)-1),0));
    float t=first>0 ? max(0,view.near/(first*along)-(z>0 ? 20 : 5)) : 0;
    float end=min(2.4*b.rim.z,view.near/max(1e-6,depth.Load(px)*along));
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
        fine=saturate(1.5-0.01*t);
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
            float3 light=float3(dot(b.sun.xz,float2(n.y,-n.x)),-b.sun.y,-dot(b.sun.xz,n));
            // How far the water here faces the sun: thinner and lower towards it than away from it, over what a pixel shows.
            float3 beside=(1+0.011*t)*light;
            float low, high;
            float towards=dense(q+beside,low);
            float facing=saturate(0.42+0.35*(dense(q-beside,high)-towards)+0.7*(high-low));
            // What dims the light is further off: without the smallest lumps.
            float near=fine;
            fine=0;
            float shade=0.6*towards+1.3*dense(q+1.5*light,other)+2.5*dense(q+4*light,other);
            // Below the crest the ground behind it stands before a sun on that side.
            float over=q.z-light.z/min(light.y,-0.02)*max(q.y,0);
            float reached=smoothstep(-0.03,0.03,over/b.rim.z);
            float3 sunny=sunlight*reached*(0.22*facing*exp(-1.1*shade)+0.16*exp(-0.15*shade));
            // The open sky is on its pool's side only.
            float open=exp(-1.1*dense(q+float3(0,-0.5,0.7),other)-1.3*dense(q+float3(0,-1,2),other)-dense(q+float3(0,-1.5,4.5),other));
            fine=near;
            open*=lerp(0.3,1,smoothstep(0.2,0.65,lump));
            // Out of a hollow light has been thrown on more often, and keeps more of the water's colour, and in the shade, which
            // looks at what stands in the sun, all has come through some of it. So does the thin water between the streams, which beats less air into itself.
            float3 keeps=lerp(b.clear.rgb,b.foam.rgb,max(0.62*smoothstep(0.2,1.1,fallen(q)),smoothstep(0.1,1.5,0.15+0.75*fallen(q)-0.5*(1-reached)+1.4*(lump-0.5)+lerp(2.2,0.8,reached)*stream(q)+2*shelf(noise,wrap,q.x).y*exp(-1.5*fallen(q)))));
            // Before the fullest streams hangs what they throw off, nearly white.
            keeps=lerp(keeps,0.5+0.5*b.foam.rgb,0.6*smoothstep(0.05,0.3,stream(q))*smoothstep(0.3,1,fallen(q)));
            // In the shade a few strands full of air stand out white from dark water.
            if(reached<0.9) keeps=lerp(keeps,1,(1-reached)*smoothstep(0.12,0.3,rough(noise,wrap,float2(q.x/1.3,(b.pool.z-fallen(q))*0.5)).x+0.4*stream(q)));
            lit=pow(keeps,lerp(2.6,1+1.2*(1-open*facing),reached))*(sunny+(skylight+0.14*(1-reached)*b.foam.rgb*sunlight)*(0.3+0.7*open));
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
