// Below filtered GI in the same target, keeping the resolve at 16 textures.
import shared;
import sky;
import shadow;
import cones;

ConstantBuffer<View> view;
Texture2D<float> depth;
ConstantBuffer<Gi> volume;
StructuredBuffer<float4> probes; // shaders/irradiance.slang, or cs_air in shaders/gi.slang

/// Of the open sky's light, the share in each colour that the air at `p` gets between what stands about it: the bounced light's volume
/// up and down, at one probe near by as `turn` has it. Past the volume's sides as at them; all of it without one.
float3 skyIn(float3 p, float turn) {
    if (volume.probe_origin.w == 0) return 1;
    float3 at = 0.5 * (p * volume.cell.y - 1) - float3(volume.probe_origin.xyz) + frac(turn * float3(1, 1.61803, 2.61803));
    int j = probeIndex(volume.probe_origin.xyz + clamp(int3(floor(at)), 0, PROBE_DIM - 1));
    float3 open = skyIrradiance(float3(0, 1, 0)) + skyIrradiance(float3(0, -1, 0));
    float3 found = probes[j + 2].rgb + probes[j + 3].rgb;
    return found / max(open * max(luminance(found) / max(luminance(open), 1e-9), 1), 1e-9);
}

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
    // Its frames in bit-reversed order: by a step that is always the same, a walk or a turn can carry each surface along with the
    // pattern, which then never averages out and stripes dark haze.
    float jitter = gradientNoise(floor(at) + 5.588238 * float(reversebits(shadow.frame << 26)));
    float obscured = shadowedAir(dir,reach,jitter,shadow.frame==0 ? 12 : 6);
    float cloud = cloudShadow(sky.eye.xyz + dir*(0.5*reach));
    float direct = saturate(cloud/max(0.05,sky.cloud.w));
    float3 open = 0;
    for (int i = 0; i < 6; i++) open += skyIn(sky.eye.xyz + dir * ((i + jitter) * reach / 6), jitter + 0.7549 * i) / 6;
    return float4(1-(1-obscured)*direct,reach,packShare(open,jitter));
}
