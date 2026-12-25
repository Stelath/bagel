// The falling water at half the picture's size: a body of water and air marched through along each sightline, whose
// lumps fall with it and shade one another. The simulated liquid fills it along the near part of the rim, the river
// strip's sheet along the rest. Light thrown on again and again between the bubbles goes in deeper and takes the
// water's colour: orders of scattering as shares of one sum (Wrenninge et al. 2013, "Oz: The Great and Volumetric").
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
[format("rgba16f")] WTexture2D<float4> far; // x how many metres away it is

/// What one metre of water that fills its place dims.
static const float THICK=7;
/// What light keeps of itself each time it is thrown on: in water full of air, and where the fall has beaten none into it yet.
static const float3 WHITE=float3(0.74,0.95,0.94);
static const float3 CLEAR=float3(0.10,0.52,0.50);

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
    if(inside>0 && all(uv>0.004) && all(uv<0.996)) cells=liquid.SampleLevel(linearClamp,uv,0).w/(0.35+5*b.pool.y/length(float2(b.pool.y,9.81*age)));
    if(inside<1) {
        float u=frac((q.x/b.rim.z+1.832596-b.grid.w)/(2*PI))*2*PI/ARC;
        if(u<1) {
            float4 field=river.SampleLevel(linearClamp,stripUv(u,clamp(32+127*age/b.grid.y,32,159)),0);
            float reach=0.5*field.x+0.35+0.55*age;
            strip=saturate(1.6-1.6*abs(q.z-age*field.y-field.z)/reach)*saturate(0.25+field.x)*step(-0.6,q.y);
        }
    }
    return saturate(lerp(strip,cells,inside));
}

/// Rounded lumps that fall with the water, `size` metres to the largest three. What left the lip together stays together,
/// so a lump is drawn out as it speeds up; twice as fast, and two have taken its place.
float lumps(float3 q,float size) {
    float age=fallen(q);
    float k=log2(length(float2(b.pool.y,9.81*age)));
    float octave=floor(k), f=smoothstep(0,1,k-octave);
    float3 p=float3(q.x/size+0.37*octave,(b.pool.z-age)*exp2(octave)/(3.4*size),(q.z-b.pool.y*age)/size);
    float a=billow(p), c=billow(float3(p.x+0.37,2*p.y,p.z));
    // Two that do not agree average out: their contrast given back.
    return saturate(0.5+(lerp(a,c,f)-0.5)/sqrt(f*f+(1-f)*(1-f)));
}

/// The water's density at `q`, its surface pushed out and hollowed by the lumps it falls in, the more the longer it
/// has fallen; `lump` is how far out of the hollows it is, 0 to 1.
float dense(float3 q,out float lump) {
    float worn=smoothstep(0.1,1.5,fallen(q));
    lump=saturate(0.5+1.6*(0.42*lumps(q,11)+0.36*lumps(q,4.1)+(fine>0 ? 0.22*lerp(0.5,lumps(q,1.35),fine) : 0.11)-0.5));
    float full=filled(q-float3(0,0,lerp(0.6,3.2,worn)*(lump-0.7)));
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
    float t=z>0 ? max(0,view.near/(z*along)-3.5) : 0;
    float end=min(2.4*b.rim.z,view.near/max(1e-6,depth.Load(px)*along));
    if(z>0) end=min(end,t+18);
    if(ray.y!=0) end=min(end,((ray.y>0 ? b.rim.w+1.4 : b.pool.x)-origin.y)/ray.y);
    float seen=0, tr=1, lump, other;
    float3 total=0;
    // The sky's half of what is about, and what the bright mist and the fall across the pool throw back.
    float3 sunlight=sky.sun_illuminance.rgb/PI, skylight=0.36*skyIrradiance(float3(0,1,0))/PI+0.02*sunlight;
    t+=max(0.07,0.004*t)*frac(52.982*frac(dot(float2(c),float2(0.06711,0.00584)))+0.618*(view.frame&63));
    [loop] for(int i=0;i<160 && t<end && tr>0.02;i++) {
        float3 p=origin+t*ray;
        float3 q=toJet(b,p);
        // Clear of all that falls: on to where some could begin.
        float clear=max(q.z-1.25*b.pool.y*fallen(q)-2.5,-q.y-1.6);
        if(clear>0.3) { t+=0.7*clear; continue; }
        if(q.z<-2.5) { if(t>3) break; t+=0.5; continue; }
        float step=max(0.07,0.004*t);
        fine=saturate(1.7-0.014*t);
        float here=dense(q,lump);
        if(here<0.004) { t+=2*step; continue; }
        float2 n=normalize(p.xz-b.rim.xy);
        float3 light=float3(dot(b.sun.xz,float2(n.y,-n.x)),-b.sun.y,-dot(b.sun.xz,n));
        // The same water dims the sun. As much as dims the eye's view dims the sun's, by the slant it comes in at.
        float shade=0.1*here+0.35*dense(q+0.25*light,other)+0.8*dense(q+0.8*light,other)+1.2*dense(q+2*light,other)+1.8*dense(q+5*light,other);
        shade=0.5*THICK*shade+0.7/max(0.15,-light.z);
        // Below the crest the ground behind it stands before a sun on that side.
        float over=q.z-light.z/min(light.y,-0.02)*max(q.y,0);
        float3 sunny=sunlight*smoothstep(-0.03,0.03,over/b.rim.z);
        // The open sky is on its pool's side only.
        float open=exp(-1.3*dense(q+float3(0,-0.3,0.6),other)-1.3*dense(q+float3(0,-0.6,1.8),other)-dense(q+float3(0,-1,4),other));
        open*=lerp(0.35,1,smoothstep(0.2,0.65,lump));
        float3 keeps=lerp(CLEAR,WHITE,smoothstep(0.1,1.5,0.2+0.6*fallen(q)+1.8*(lump-0.5)+2*shelf(noise,wrap,q.x).y));
        float3 lit=0, colour=keeps;
        float share=0.36, through=1;
        [unroll] for(int k=0;k<4;k++) {
            lit+=share*colour*(sunny*exp(-through*shade)+skylight*pow(open,through));
            share*=0.62; through*=0.32; colour*=keeps;
        }
        float alpha=1-exp(-THICK*here*step);
        total+=tr*alpha*lit;
        seen+=tr*alpha*t;
        tr*=1-alpha;
        t+=step;
    }
    body.Store(c,float4(total,tr));
    far.Store(c,float4(tr<0.995 ? seen/(1-tr) : 0,0,0,0));
}
