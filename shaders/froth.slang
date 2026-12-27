// The froth that white water leaves lying on water: how much of the water so many layers of bubbles hide, and what a sheet
// of them looks like as it thins. shaders/sea.slang lays it where shaders/livefoam.slang's flecks are. No globals.

/// Texels a side of `speckle`, four channels of chance that whoever draws foam hands in.
static const float NOISE_SIDE = 256;

/// Four channels of smooth noise, 1 a cell, at the price of one look: worked out, foam's took 2 ms at 2560x1440 on an RTX 5060.
float4 noises(Texture2D<float4> speckle, SamplerState repeating, float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    return speckle.SampleLevel(repeating, (i + f * f * (3 - 2 * f) + 0.5) / NOISE_SIDE, 0);
}

/// Metres across the cells of the holes in the foam that white water leaves, one in each at most, and how each size's cells
/// are turned: all the same way they would show in rows.
static const float3 HOLES = float3(0.62, 0.21, 0.07);
static const float2x2 TURNED[3] = { float2x2(1, 0, 0, 1), float2x2(0.796, -0.605, 0.605, 0.796), float2x2(0.362, -0.932, 0.932, 0.362) };

/// The share of the water that so many layers of flecks hide, which lie as chance has it.
float hides(float layers) {
    return 1 - exp(-0.6 * layers);
}

/// Foam that hides `share` of the water, as drawn at `rest`: `x` how much of the place it hides, `y` the shade of the creases
/// between heaps, `zw` how it leans. A sheet with round holes of three sizes and all between, which grow as it thins; where
/// two have met a thread stays between them, as between soap bubbles. Old foam is those threads alone, uneven, torn in places
/// and drawn out. `size` is the metres a pixel covers, `frayed` the metres by which bubbles stand out into a hole.
/// Each size leaves its part of the share, seen or not, so there is as much foam from afar as close by.
float4 net(Texture2D<float4> speckle, SamplerState repeating, float2 rest, float share, float size, float frayed) {
    float3 fine = 1 - smoothstep(0.15, 0.5, size / HOLES);
    float all = -log(clamp(share, 0.01, 0.995));
    rest += 0.45 * smoothstep(0.7, 2.2, all) * (noises(speckle, repeating, rest / 1.9).xy - 0.5);
    float2 bend = noises(speckle, repeating, rest / 0.31).xy - 0.5 + 0.35 * (noises(speckle, repeating, rest / 0.1).zw - 0.5);
    float uneven = 0.16 * (noises(speckle, repeating, rest / 0.27 + 5).y - 0.5 + 0.5 * (noises(speckle, repeating, rest / 0.09).x - 0.5));
    // Here the wide holes are the many, a step on the small ones; and the wide ones alone go on growing.
    float2 small = min(all * lerp(float2(0.5, 0.3), float2(0.1, 0.02), smoothstep(0.3, 0.7, noises(speckle, repeating, rest / 1.1).x)), float2(0.4, 0.22));
    float3 open = float3(all - small.x - small.y, small);
    float4 o = float4(smoothstep(0, 0.03, share), 1, 0, 0);
    [unroll] for (uint i = 0; i < 3; i++) {
        float left = exp(-open[i]);
        if (fine[i] <= 0) {
            o.x *= left;
            continue;
        }
        // Fitted: with holes and threads of these sizes, that much is left, to 0.02. At first many cells have no hole.
        float radius = 1.2 * sqrt(open[i]) * (1 + 0.075 * pow(open[i], 2.6));
        float least = lerp(-0.6, 0.5, smoothstep(0.5, 1.6, open[i]));
        float thread = min(0.27 * left - 0.007, 0.19 - 0.21 * left) + uneven * smoothstep(0.3, 1.2, open[i]);
        float2 q = mul(TURNED[i], rest) / HOLES[i] + bend * (i == 0 ? 0.35 : 0.6);
        int2 at = int2(floor(q - 0.5));
        float nearest = 9;
        float next = 9;
        float2 way = 0;
        [unroll] for (int c = 0; c < 4; c++) {
            int2 cell = at + int2(c & 1, c >> 1);
            float3 lot = speckle.Load(int3((cell + int(i) * int2(73, 137)) & 255, 0)).xyz;
            float2 off = q - float2(cell) - 0.5 - 0.5 * (lot.xy - 0.5);
            float from = length(off) - radius * lerp(least, 1, lot.z);
            if (from < nearest) {
                next = nearest;
                nearest = from;
                way = off;
            } else next = min(next, from);
        }
        // Outside the holes or on a thread, whichever is more, rounded where they meet.
        thread -= 0.5 * (next - nearest);
        float wall = max(nearest, thread) + log(1 + exp(-24 * abs(nearest - thread))) / 24 + frayed / HOLES[i];
        float soft = i == 0 ? 0.07 : 0.11;
        o.x *= lerp(left, smoothstep(-soft, soft, wall), fine[i]);
        o.y *= lerp(1, lerp(0.75, 1.08, smoothstep(0, 0.3, wall)), fine[i]);
        o.zw += fine[i] * 0.6 * (1 - smoothstep(0.05, 0.3, wall)) * mul(way, TURNED[i]);
    }
    return o;
}
