// One round of the light that has been thrown many times in a thick cloud (src/render/volume.zig), handed from each of its cells to
// the six about it: diffusion, and never faster than light where the cloud is thin (Koerner and others 2014). Every other cell takes
// its turn, as a chessboard's, so that each goes by what its neighbours have become, and goes further than they ask (`BEYOND`), which
// settles in a tenth of the rounds.
import shared;
import volume;

ConstantBuffer<VolumeRound> round;
Texture3D<float4> cells; // rgb the light it sends out a metre, a what it takes a metre of light that goes every way; a 0 where there is no cloud, and rgb four times the light that falls on a face from there
Texture3D<float4> many;
SamplerState clamped;
[format("rgba16f")] WTexture3D<float4> next;

static const float BEYOND = 1.85;

float3 manyAt(int3 c) {
    if (round.size.w != 0) {
        float4 v = cells.Load(int4(c, 0));
        return v.rgb / (v.a > 0 ? v.a : 1);
    }
    return many.SampleLevel(clamped, (float3(c) + 0.5 + round.moved.xyz) / float3(round.size.xyz), 0).rgb;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    int3 size = int3(round.size.xyz);
    int3 c = int3(int(id.x) % size.x, int(id.x) / size.x % size.y, int(id.x) / (size.x * size.y));
    if (c.z >= size.z) return;
    float4 here = cells.Load(int4(c, 0));
    if (here.a <= 0) {
        next.Store(uint3(c), float4(here.rgb, 0));
        return;
    }
    float3 own = manyAt(c);
    if ((c.x + c.y + c.z & 1) != int(round.lost.w)) {
        next.Store(uint3(c), float4(own, here.a));
        return;
    }
    float h = round.moved.w;
    float3 sum = here.rgb * h * h;
    float shares = 0;
    [unroll] for (uint i = 0; i < 6; i++) {
        int3 side = 0;
        side[i / 2] = i % 2 == 0 ? 1 : -1;
        int3 n = c + side;
        if (any(n < 0) || any(n >= size)) continue; // as if it went on as it is
        float4 there = cells.Load(int4(n, 0));
        float share;
        float3 light = there.rgb;
        if (there.a <= 0) share = h / (2 + 1.5 * h * here.a);
        else {
            light = manyAt(n);
            float takes = 0.5 * (here.a + there.a);
            float steep = abs(dot(light - own, 1)) / max(0.5 * h * takes * dot(light + own, 1), 1e-9);
            share = 1 / (takes * sqrt(9 + steep * steep)); // Larsen's bound, which leaves the thick as it is
        }
        sum += share * light;
        shares += share;
    }
    float3 asked = sum / (shares + here.a * h * h * round.lost.rgb * (VOLUME_THROWN / VOLUME_EVEN));
    // To the nearest that half floats hold: the card would round down, and lose a twentieth of the light over the rounds.
    next.Store(uint3(c), float4(asfloat((asuint(max(lerp(own, asked, BEYOND), 0)) + 0x1000) & 0xffffe000), here.a));
}
