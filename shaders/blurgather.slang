// Bukowski et al. 2013, "The Skylanders SWAP Force Depth-of-Field Shader"; Jimenez 2014.
import shared;

ConstantBuffer<Lens> lens;
Texture2D<float4> half_scene;
StructuredBuffer<float> tiles;

static const uint SAMPLES = 32;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

float blurred(float radius) {
    return smoothstep(0.25, 1, abs(radius));
}

[shader("fragment")]
float4 fs_gather(float4 position : SV_Position) : SV_Target {
    int2 at = int2(position.xy);
    float4 own = half_scene.Load(int3(at, 0));
    int2 size;
    half_scene.GetDimensions(size.x, size.y);
    int side = int(ceil(lens.blur_most));
    int2 count = (size + side - 1) / side;
    int2 tile = at / side;
    float reach = abs(own.a);
    for (int y = max(tile.y - 1, 0); y <= min(tile.y + 1, count.y - 1); y++)
        for (int x = max(tile.x - 1, 0); x <= min(tile.x + 1, count.x - 1); x++) reach = max(reach, tiles[y * count.x + x]);
    if (reach < 0.25) return 0;
    reach = max(reach, 1);
    float turn = 2 * PI * frac(52.9829189 * frac(dot(position.xy + 5.588238 * float(lens.frame & 63), float2(0.06711056, 0.00583715))));
    float4 near = 0;
    float4 far = float4(own.rgb, 1) * 1e-3;
    for (uint i = 0; i < SAMPLES; i++) {
        float away = reach * sqrt((i + 0.5) / SAMPLES);
        float angle = turn + i * 2.39996323;
        float4 s = half_scene.Load(int3(clamp(int2(floor(position.xy + away * float2(cos(angle), sin(angle)))), int2(0), size - 1), 0));
        float radius = max(abs(s.a), 0.7);
        float reaches = saturate(radius - away + 0.5);
        if (s.a > 0) near += float4(s.rgb, 1) * (reaches * blurred(s.a) * reach * reach / (SAMPLES * radius * radius));
        if (own.a > 0) far += float4(s.rgb, 1) * (saturate(own.a - s.a - 0.5) / (1 + away * away));
        else far += float4(s.rgb, 1) * (s.a < 0 ? saturate(min(-s.a, max(-own.a, 0.7)) - away + 0.5) * blurred(s.a) : 0);
    }
    float cover = min(near.a, 1);
    float3 light = near.a > 0 ? near.rgb / near.a : 0;
    float behind = (1 - cover) * blurred(own.a);
    return float4(light * cover + far.rgb / far.a * behind, cover + behind);
}
