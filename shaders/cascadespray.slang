import shared;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
StructuredBuffer<Parcel> drops;
Texture2D<float> depth;
Texture3D<float4> light;
SamplerState linearClamp;
Texture2D<float4> mist;

struct Point { float4 position:SV_Position; float2 uv:TEXCOORD0; float2 shade:TEXCOORD1; };

[shader("vertex")]
Point vs_main(uint vid:SV_VertexID) {
    Parcel drop=drops[vid/3];
    Point o;
    float3 p=drop.at.xyz;
    float4 clip=projectRelative(view,p-view.eye.xyz);
    float dist=max(0.1,clip.w);
    float size=(drop.at.w*0.0016+0.005)*view.proj_px/dist;
    float radius=clamp(size,0.85,32);
    float blur=saturate(2/dist);
    float r=radius+8*blur*blur;
    float2 uv=float2(vid%3==1 ? 3 : -1,vid%3==2 ? 3 : -1);
    clip.xy+=uv*r*2/view.size*clip.w;
    if(drop.at.w<=0 || drop.velocity.w<=0 || clip.w<0.05) clip=float4(2,2,0,1);
    o.position=clip;
    o.uv=uv;
    float sun=exp(-0.3*light.SampleLevel(linearClamp,airUv(b,p),0).y);
    o.shade=float2(2+16*sun,0.27*min(1,drop.at.w)*radius/r*min(1,size*size/(0.85*0.85)));
    return o;
}

[shader("fragment")]
float4 fs_main(Point v):SV_Target {
    if(depth.Load(int3(int2(v.position.xy),0))>v.position.z) discard;
    float tr=mist.SampleLevel(linearClamp,v.position.xy/view.size,0).a;
    float a=saturate(1-dot(v.uv,v.uv))*v.shade.y*tr;
    return float4(v.shade.xxx,a);
}
