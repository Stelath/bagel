// Integrate extinction and incident sunlight only as far as the first visible surface. The normal camera
// history resolves the jittered, half-size march. The fourth channel is transmittance.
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

/// What one metre of the thickest spray dims.
static const float THICK=0.2;

/// The spray at `p`: how much of it there is in the grid's cells, with its edges worn into billows that go with it.
float spray(float3 p,float3 drift) {
    float3 uv=airUv(b,p);
    if(any(uv<0) || any(uv>1)) return 0;
    float2 held=light.SampleLevel(linearClamp,uv,0).xw;
    float3 q=p+drift;
    // Fine spray before the falling water, in wisps: the rolls of the bank would cut it off at their edge.
    float wisps=held.y<0.01 ? 0 : 0.75*held.y*saturate(2.8*billow(q*float3(1,0.35,1)/21)-0.75);
    float body=saturate(2.6*held.x);
    if(body<0.01) return wisps;
    float lumps=0.83*billow(q/97)+0.17*billow(q.zxy/37);
    // Rolls in a haze that thins out far beyond them.
    return wisps+lerp(body*body,saturate((body-0.85*(1-lumps))/0.95),0.95);
}

[shader("vertex")]
float4 vs_main(uint vid:SV_VertexID):SV_Position { return fullScreen(vid); }

[shader("fragment")]
float4 fs_main(float4 screen:SV_Position):SV_Target {
    float2 pixel=min(2*screen.xy,view.size-0.5);
    float3 ray=viewRay(view,pixel);
    float3 origin=view.eye.xyz;
    int3 px=int3(int2(pixel),0);
    float end=min(2.4*b.rim.z,view.near/max(1e-6,depth.Load(px)*dot(ray,view.ray_z.xyz)));
    // As far as the falling water, where that hides what is behind it.
    int3 near=int3(int2(screen.xy),0);
    float at=far.Load(near).x;
    if(at>0) end=lerp(min(end,at),end,smoothstep(0.3,0.9,body.Load(near).a));
    float plane=ray.y<0 ? b.pool.x : b.rim.w+6;
    end=min(end,(plane-origin.y)/(ray.y<0 ? min(ray.y,-0.0001) : max(ray.y,0.0001)));
    if(end<=0) return float4(0,0,0,1);
    float step=min(1.65,max(0.23,end/86));
    float j=0.5+0.26*(frac(52.982*frac(dot(screen.xy,float2(0.06711,0.00584)))+frac(13*b.pool.z))-0.5);
    float tr=1;
    float3 total=0;
    float3 drift=drifting(b)*b.pool.z;
    // From all about: the sky, and what the pool and the falls throw back of the sun.
    float3 sunlight=sky.sun_illuminance.rgb/PI, open=3.4*skyIrradiance(float3(0,1,0))/PI, thrown=float3(0.03,0.1,0.13)*sunlight;
    // Drops throw light on mostly ahead: the bank is brightest towards the sun, the less so the more often it was thrown.
    float towards=dot(ray,b.sun.xyz);
    float4 bend=float4(0.6,0.3,0.15,0.07);
    float4 phase=min((1-bend*bend)/pow(1+bend*bend-2*bend*towards,1.5),3);
    [loop] for(float distance=j*step;distance<end && tr>0.01;distance+=step) {
        float3 p=origin+distance*ray;
        float here=spray(p,drift);
        if(here<0.003) continue;
        float4 data=light.SampleLevel(linearClamp,airUv(b,p),0);
        // Its own billows dim the sun first, then the bank as the grid has it.
        float behind=spray(p+13*b.sun.xyz,drift);
        float shade=THICK*(2*here+6*spray(p+4*b.sun.xyz,drift)+11*behind+0.9*data.y+12*(1-data.z));
        // The sky's light comes from over it, and little of it reaches the foot.
        float above=THICK*(12*spray(p+float3(0,8,0),drift)+20*(1-data.z));
        float3 lit=0;
        float share=0.26, through=1;
        [unroll] for(int k=0;k<4;k++) {
            lit+=share*(phase[k]*sunlight*exp(-through*shade)+open*exp(-through*above)+thrown);
            // Spray takes next to nothing of the light it throws on, so that much of it comes through a deep bank.
            share*=0.6; through*=0.35;
        }
        // However often it was thrown, more light leaves a billow on the sun's side. The nearer the falling water, the more of
        // its light came through that.
        lit*=lerp(0.4,1.75,saturate(0.5+1.5*(here-behind)))*lerp(1,b.foam.rgb,exp(-0.06*max(0,b.rim.z-b.grid.y*b.pool.y-length(p.xz-b.rim.xy))));
        float alpha=1-exp(-THICK*here*step);
        total+=tr*alpha*lit;
        tr*=1-alpha;
    }
    // Fine spray carried clear of the bank hangs over all of it, thinner upwards.
    float veil=1-exp(-0.0003*min(end,250)*exp(-9*max(ray.y,0)));
    total+=tr*veil*(0.1*sunlight+open+thrown);
    return float4(total,tr*(1-veil));
}
