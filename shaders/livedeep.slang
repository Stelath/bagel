// What keeps the live water's waves apart by their length (src/render/live.zig). The shallow water equations send every
// wave off at sqrt(g d) and steepen it into a step; in truth a wave of number k over d metres goes at sqrt(g tanh(k d) / k),
// so a crest stays round until it breaks, and trails smaller ones behind it. That is what the equations give once the
// water is pressed by the surface smoothed with the kernel tanh(k d) / (k d) in the surface's place (Whitham 1967,
// "Variational Methods and Applications to Water Waves"). Three Gaussians as wide as the water is deep make that kernel
// up to k d = 7 within 1.1%, and they are read from a pyramid of the surface, each level half as fine as the one before.
import shared;
import live;

ConstantBuffer<Live> live;
StructuredBuffer<LiveCell> cells; // shaders/livestep.slang's `from`
StructuredBuffer<float> bed;
Texture2D<float4> still;
// fs_first reads those above alone, as WebGPU's automatic layouts need.
Texture2D<float4> level1; // the pyramid, in r, twice a cell a texel
Texture2D<float4> level2;
Texture2D<float4> level3;
Texture2D<float4> level4;
Texture2D<float4> level5;
SamplerState level_sampler; // linear, clamped to the edges
RWStructuredBuffer<float> held; // metres by which the surface presses less than it stands

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// Metres the surface at `c` stands over the still sea; 0 where there is none or it is a stream's.
float risen(int2 c) {
    c = clamp(c, 0, int(live.side) - 1);
    uint i = liveAt(c, live.side);
    return cells[i].h > 0.02 && still.Load(int3(c, 0)).w <= 0 ? bed[i] + cells[i].h - live.map.z : 0;
}

/// The pyramid's first level.
[shader("fragment")]
float4 fs_first(float4 position : SV_Position) : SV_Target {
    static const float SHARE[4] = { 0.125, 0.375, 0.375, 0.125 };
    int2 c = int2(position.xy) * 2 - 1;
    float sum = 0;
    [unroll] for (int k = 0; k < 4; k++) {
        [unroll] for (int i = 0; i < 4; i++) sum += SHARE[k] * SHARE[i] * risen(c + int2(i, k));
    }
    return float4(sum, 0, 0, 1);
}

/// The surface at `uv` smoothed by a Gaussian that is `wide` metres in deviation, from the two levels about it.
float smoothed(float2 uv, float own, float wide) {
    // Each level's variance in cells: 1 3 3 1's is 3/4, and each is made from one of twice the last's cells.
    float v = min(wide * wide / (live.cell * live.cell), 255);
    float level = 0.5 * log2(4 * v + 1); // 4^level = 4 v + 1
    int l = min(int(level), 4);
    float low = l == 0 ? own : l == 1 ? level1.SampleLevel(level_sampler, uv, 0).r : l == 2 ? level2.SampleLevel(level_sampler, uv, 0).r : l == 3 ? level3.SampleLevel(level_sampler, uv, 0).r : level4.SampleLevel(level_sampler, uv, 0).r;
    float high = l == 0 ? level1.SampleLevel(level_sampler, uv, 0).r : l == 1 ? level2.SampleLevel(level_sampler, uv, 0).r : l == 2 ? level3.SampleLevel(level_sampler, uv, 0).r : l == 3 ? level4.SampleLevel(level_sampler, uv, 0).r : level5.SampleLevel(level_sampler, uv, 0).r;
    float before = 0.25 * (exp2(2 * float(l)) - 1);
    return lerp(low, high, saturate((v - before) / (3 * before + 0.75)));
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_hold(uint3 id : SV_DispatchThreadID) {
    int2 c = int2(int(id.x % live.side), int(id.x / live.side));
    float deep = cells[id.x].h;
    if (deep < 0.03 || still.Load(int3(c, 0)).w > 0) {
        held[id.x] = 0;
        return;
    }
    float own = bed[id.x] + deep - live.map.z;
    float2 uv = (float2(c) + 0.5) / float(live.side);
    // Broken water is a step, and stays one.
    float whole = 1 - smoothstep(0.05, 0.35, cells[id.x].air);
    held[id.x] = whole * (own - 0.230 * smoothed(uv, own, 0.140 * deep) - 0.361 * smoothed(uv, own, 0.489 * deep) - 0.409 * smoothed(uv, own, 1.128 * deep));
}
