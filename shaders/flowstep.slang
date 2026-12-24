// The air a frame on (src/render/flow.zig): it carries itself, takes up what flying matter gave it, and stops at the ground
// and at solids. Then what hangs in it, with what flies, as one thickness for the light.
import shared;
import fromdepth;
import grain;
import flow;

ConstantBuffer<Flow> flow;
ConstantBuffer<View> before;
Texture2D<float> depth;
StructuredBuffer<GrainSolid> solids;
Texture3D<float4> air; // xyz metres a second, w how thick what hangs is, a metre
SamplerState air_sampler; // linear, clamped
RWStructuredBuffer<uint> handed;
[format("rgba16f")] WTexture3D<float4> next; // w below 0 where nothing blows
[format("rgba16f")] WTexture3D<float4> thick; // x of what flies, y of what hangs

float4 airAt(float3 p) {
    float3 uv = (p - flow.was.xyz) / (FLOW_CELL * float3(FLOW_SIZE));
    if (flow.fresh != 0 || !inFlow(uv)) return float4(flow.wind.xyz, 0);
    return air.SampleLevel(air_sampler, uv, 0);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = flowCell(id.x);
    float3 p = flow.corner.xyz + (float3(c) + 0.5) * FLOW_CELL;
    float dt = flow.seconds;
    float4 v = airAt(p - dt * airAt(p - 0.5 * dt * airAt(p).xyz).xyz);
    v.w = max(v.w, 0) * exp(-dt * flow.wind.w);

    uint g[FLOW_WORDS] = { 0, 0, 0, 0, 0, 0 };
    if (flow.fresh == 0) {
        for (uint k = 0; k < FLOW_WORDS; k++) g[k] = handed[id.x * FLOW_WORDS + k];
        float weight = AIR * FLOW_CELL * FLOW_CELL * FLOW_CELL;
        float hold = float(g[0]) * GIVE_HOLD;
        float3 push = float3(asint(uint3(g[1], g[2], g[3]))) * GIVE_PUSH;
        v.xyz = (v.xyz * weight + push) / (weight + hold);
        v.w += float(g[5]) * GIVE_FACE / (FLOW_CELL * FLOW_CELL * FLOW_CELL);
    }
    for (uint k = 0; k < FLOW_WORDS; k++) handed[id.x * FLOW_WORDS + k] = 0;

    // The box is let into the wind.
    float3 rim = min(float3(c), float3(FLOW_SIZE - 1 - c)) / 4;
    float in_wind = saturate(min(rim.x, min(rim.y, rim.z)));
    v.xyz = lerp(flow.wind.xyz, v.xyz, in_wind);
    v.w *= in_wind;
    v.xyz = clamp(v.xyz, -40, 40);

    bool stopped = false;
    float3 moves = 0;
    if (flow.known != 0) {
        float3 local = p - before.eye.xyz;
        float4 clip = projectRelative(before, local);
        int2 px = int2((clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * flow.scene);
        if (clip.w > before.near && all(px >= 0) && all(px < int2(flow.scene))) {
            float over = clip.w - before.near / max(depth.Load(int3(px, 0)), 1e-7);
            stopped = over > 0.5 * FLOW_CELL && over < 0.8;
        }
    }
    for (uint i = 0; i < flow.solids; i++) {
        GrainSolid s = solids[i];
        float3 away = p - s.at.xyz;
        float3 q = abs(rotate(float4(-s.turn.xyz, s.turn.w), away)) - s.half.xyz;
        if (length(max(q, 0)) > s.at.w + 0.5 * FLOW_CELL) continue;
        stopped = true;
        moves = s.velocity.xyz + cross(s.spin.xyz, away);
    }
    thick.Store(c, float4(float(g[4]) * GIVE_FACE / (FLOW_CELL * FLOW_CELL * FLOW_CELL), v.w, 0, 0));
    next.Store(c, stopped ? float4(moves, -1 - v.w) : v);
}
