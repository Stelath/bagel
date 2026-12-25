// Reconstruct liquid along each sightline, including disconnected fragments in front of the continuous core.
import shared;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture3D<float4> liquid;
SamplerState linearClamp;
Texture2D<float> grid;
Texture2D<float> depth;

float3 localDir(float2 n,float3 ray) {
    return float3(dot(ray.xz,float2(n.y,-n.x)),-ray.y,-dot(ray.xz,n));
}

[shader("vertex")]
float4 vs_main(uint v:SV_VertexID):SV_Position { return fullScreen(v); }

[shader("fragment")]
float4 fs_main(float4 screen:SV_Position):SV_Target {
    float2 pixel=min(2*screen.xy,view.size-0.5);
    float3 ray=viewRay(view,pixel);
    int3 px=int3(int2(pixel),0);
    float base=grid.Load(px);
    float forward=dot(ray,view.ray_z.xyz);
    float nearClip=view.near/max(1e-6,forward*depth.Load(px));
    float cell=spacing(b);
    float3 origin=view.eye.xyz;
    float stop=min(nearClip,view.near/max(1e-6,forward*base)+3.5);
    if(ray.y>0) stop=min(stop,(b.rim.w+1.6-origin.y)/ray.y);
    if(ray.y<0) stop=min(stop,(b.pool.x-origin.y)/ray.y);
    stop=min(stop,180);
    if(stop<=0) return 0;
    // March back from the guide. Curvature is evaluated in world space, even for grazing rays.
    float reach=min(stop,16+0.13*stop);
    float step=max(0.15,reach/48);
    float nearest=0, optical=0, aerated=0;
    float3 end=origin+stop*ray;
    if(end.y>b.rim.w+1.5 && ray.y>0 && origin.y>b.rim.w+1.5) return 0;
    float3 start=toJet(b,end);
    float2 n=normalize(end.xz-b.rim.xy);
    float3 velocity=localDir(n,ray);
    [loop] for(float s=0;s<reach;s+=step) {
        float3 q=start-velocity*s;
        float2 offset=end.xz-ray.xz*s-b.rim.xy;
        q.z=b.rim.z-length(offset);
        q.x=start.x-b.rim.z*atan2(s*velocity.x,dot(offset,n));
        float3 uv=jetUv(b,q);
        if(any(uv<0.006) || any(uv>0.994)) continue;
        float4 fluid=liquid.SampleLevel(linearClamp,uv,0);
        float fraction=smoothstep(0.52,5.4,fluid.w);
        if(fraction<=0) continue;
        float alpha=1-exp(-fraction*step*6);
        nearest=lerp(nearest>0 ? nearest : stop-s,stop-s,alpha);
        optical+=fraction*step;
        float shear=abs(fluid.x)+abs(fluid.z-b.pool.y*fluid.w);
        aerated=lerp(aerated,saturate(0.75-0.046*fluid.w+0.07*shear/max(fluid.w,0.1)),alpha);
    }
    if(nearest<=0 || optical<0.008) return 0;
    float3 hit=jetUv(b,toJet(b,origin+nearest*ray));
    float3 light=localDir(normalize(origin.xz+nearest*ray.xz-b.rim.xy),b.sun.xyz);
    float3 du=light/(float3(JET)*cell);
    float attenuation=0;
    [unroll] for(int k=1;k<=8;k++) {
        float3 uv=hit+du*(0.13*k+0.048*k*k);
        if(all(uv>0) && all(uv<1)) attenuation+=min(1,liquid.SampleLevel(linearClamp,uv,0).w*0.13);
    }
    return float4(nearest*optical,optical,aerated*optical,exp(-0.65*attenuation)*optical);
}
