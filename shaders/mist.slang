// Below filtered GI in the same target, keeping the resolve at 16 textures.
import shared;
import sky;
import shadow;

ConstantBuffer<View> view;
Texture2D<float> depth;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    float2 size = min(ceil(view.size * 0.5), float2(1024,640));
    float2 uv = float2((vid & 1) * 2, vid & 2) * size;
    return float4(2 * uv.x / GI_SIZE.x - 1, -uv.y / GI_SIZE.y, 0, 1);
}

[shader("fragment")]
float4 fs_main(float4 pos : SV_Position) : SV_Target {
    float2 size = min(ceil(view.size * 0.5), float2(1024,640));
    float2 at = pos.xy - float2(0,GI_SIZE.y);
    if (any(at >= size)) discard;
    int2 pixel = int2(at * view.size / size);
    float d = depth.Load(int3(pixel,0));
    float3 dir = viewRay(view,float2(pixel)+0.5);
    float reach = min(sky.fog_shadow_range, (wideOf(view.view_proj) != 0 ? length(viewWay(view, (float2(pixel)+0.5) / view.size * float2(2,-2) + float2(-1,1))) * view.near/max(1e-8,d) : view.near/max(1e-8,d*dot(dir,normalize(view.ray_z.xyz)))));
    float jitter = gradientNoise(floor(at) + 5.588238 * float(shadow.frame & 63));
    float obscured = shadowedAir(dir,reach,jitter,shadow.frame==0 ? 12 : 6);
    float cloud = cloudShadow(sky.eye.xyz + dir*(0.5*reach));
    float direct = saturate(cloud/max(0.05,sky.cloud.w));
    return float4(1-(1-obscured)*direct,reach,0,0);
}
