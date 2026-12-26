// Integrate extinction and incident sunlight only as far as the first visible surface. The normal camera
// history resolves the jittered, half-size march. The fourth channel is transmittance.
import shared;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture3D<float4> light;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture2D<float> depth;
Texture2D<float> grid;
Texture2D<float4> front;
Texture3D<float4> velocity;

// Resolve folds below the grid spacing along both the view ray and the short path to sunlight.
float billow(float3 p) {
    float4 r=eddy(noise,wrap,p*0.16);
    float4 f=eddy(noise,wrap,p*0.37+r.xyz);
    float4 n=eddy(noise,wrap,p*0.91+f.xzw+0.42*r.zxy);
    float4 m=eddy(noise,wrap,p*2.2+1.3*n.zxy);
    return 0.54-abs(r.x)-0.58*abs(f.y)-0.33*abs(n.z)-0.18*abs(m.x)+0.57*r.w;
}

[shader("vertex")]
float4 vs_main(uint vid:SV_VertexID):SV_Position { return fullScreen(vid); }

[shader("fragment")]
float4 fs_main(float4 screen:SV_Position):SV_Target {
    float2 pixel=min(2*screen.xy,view.size-0.5);
    float3 ray=viewRay(view,pixel);
    float3 origin=view.eye.xyz;
    int3 px=int3(int2(pixel),0);
    float z=max(grid.Load(px),depth.Load(px));
    float end=min(205,view.near/max(1e-6,z*dot(ray,view.ray_z.xyz)));
    float4 surface=front.Load(int3(int2(screen.xy),0));
    if(surface.x>0) end=lerp(end,min(end,surface.x/max(surface.y,0.0001)),smoothstep(0.015,0.23,surface.y));
    float plane=ray.y<0 ? b.pool.x : b.rim.w+6;
    end=min(end,(plane-origin.y)/(ray.y<0 ? min(ray.y,-0.0001) : max(ray.y,0.0001)));
    if(end<=0) return float4(0,0,0,1);
    float step=min(1.65,max(0.23,end/86));
    float j=0.5+0.26*(frac(52.982*frac(dot(screen.xy,float2(0.06711,0.00584)))+frac(13*b.pool.z))-0.5);
    float tr=1;
    float3 total=0;
    float forward=pow(saturate(dot(ray,b.sun.xyz)),5);
    float3 drift=float3(-0.82,3.8,0.57)*b.pool.z;
    [loop] for(float distance=j*step;distance<end && tr>0.01;distance+=step) {
        float3 p=origin+distance*ray;
        float3 uv=airUv(b,p);
        if(any(uv<0) || any(uv>1)) continue;
        float4 roll=eddy(noise,wrap,(p+drift)*0.084);
        float3 offset=(roll.xyz*6)/float3(BOX)/b.grid.z;
        float4 data=light.SampleLevel(linearClamp,uv+offset,0);
        if(data.x<0.0002) continue;
        float3 flow=velocity.SampleLevel(linearClamp,uv,0).xyz;
        float3 samplePos=p+drift-0.13*flow;
        float shape=billow(samplePos);
        float density=data.x*(0.10+2.45*smoothstep(0.03,0.29,shape+1.41*data.x-0.20));
        float3 litUv=uv+offset+(b.sun.xyz*3)/float3(BOX)/b.grid.z;
        float incidence=light.SampleLevel(linearClamp,litUv,0).x;
        float side=billow(samplePos+1.2*b.sun.xyz);
        float gradient=saturate(0.52+2.8*(shape-side));
        float shade=exp(-9*incidence);
        float scatter=1-exp(-density*min(end-distance+step*0.5,step));
        float3 ambient=lerp(float3(0.15,0.26,0.32),float3(0.58,0.68,0.71),data.z);
        ambient*=0.28+0.80*shade+0.17*gradient;
        ambient+=data.w*float3(0.38,0.41,0.42);
        float3 sun=float3(1,0.85,0.76)*(0.57+forward*0.42)*sqrt(data.y*shade)*(0.28+1.39*gradient+0.32*roll.x);
        total+=tr*scatter*(ambient+sun);
        tr*=1-scatter;
    }
    // Diffuse spray carried clear of the ring still veils distant reflections.
    float low=saturate(-ray.y)*min(end,100);
    float veil=1-exp(-0.008*low);
    total+=tr*veil*float3(0.61,0.75,0.78);
    return float4(total,tr*(1-veil));
}
