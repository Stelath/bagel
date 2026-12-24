// Motion blur (src/render/lens.zig), over the anti-aliased picture: each pixel gathers along the fastest motion near it,
// from what itself moves that far and from what shows behind it, so that a thing in motion spreads over its edges and one
// at rest stays sharp (McGuire et al. 2012, "A Reconstruction Filter for Plausible Motion Blur").
import shared;

ConstantBuffer<Lens> lens;
Texture2D<float2> motion; // this frame's to the last's, in the scene's pixels
#ifdef TILES
RWStructuredBuffer<float2> tiles;
#else
Texture2D<float> depth; // the scene's, reversed: near over the distance
StructuredBuffer<float2> tiles;
Texture2D<float4> picture;
#endif

/// Half the way a point moves while the shutter is open, in the scene's pixels, `lens.bend.w` at most.
float2 half(int2 p) {
    float2 m = motion.Load(int3(p, 0)) * lens.bend.z / 2;
    return m * min(1, lens.bend.w / max(length(m), 1e-4));
}

/// Tiles are as wide as the furthest smear, so none reaches past the next.
int2 tileCount(int side) {
    int2 size;
    motion.GetDimensions(size.x, size.y);
    return (size + side - 1) / side;
}

#ifdef TILES
/// The longest smear in each tile.
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    int side = int(ceil(lens.bend.w));
    int2 size;
    motion.GetDimensions(size.x, size.y);
    int2 count = tileCount(side);
    int2 from = int2(int(id.x) % count.x, int(id.x) / count.x) * side;
    if (from.y >= size.y) return;
    int2 to = min(from + side, size);
    float2 most = 0;
    for (int y = from.y; y < to.y; y++)
        for (int x = from.x; x < to.x; x++) {
            float2 h = half(int2(x, y));
            if (dot(h, h) > dot(most, most)) most = h;
        }
    tiles[id.x] = most;
}
#else
static const int SAMPLES = 15;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// 1 where what lies at depth `a` is before `b` or as far, 0 where it is a twentieth of the way behind.
float before(float a, float b) {
    return saturate(1 + (a - b) / max(0.05 * max(a, b), 1e-6));
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 size, out_size;
    motion.GetDimensions(size.x, size.y);
    picture.GetDimensions(out_size.x, out_size.y);
    float4 own = picture.Load(int3(int2(position.xy), 0));
    float2 scale = float2(size) / float2(out_size);
    float2 p = position.xy * scale;
    int side = int(ceil(lens.bend.w));
    int2 count = tileCount(side);
    int2 tile = int2(p) / side;
    float2 most = 0;
    for (int y = max(tile.y - 1, 0); y <= min(tile.y + 1, count.y - 1); y++)
        for (int x = max(tile.x - 1, 0); x <= min(tile.x + 1, count.x - 1); x++) {
            float2 h = tiles[y * count.x + x];
            if (dot(h, h) > dot(most, most)) most = h;
        }
    float reach = length(most);
    if (reach < 0.5) return own;
    int2 at = min(int2(p), size - 1);
    float d = depth.Load(int3(at, 0));
    // Its own way as the mean about it: the picture is smooth across a hair's width where the motion is not.
    float moves = 0;
    for (int k = 0; k < 9; k++) moves += length(half(clamp(at + int2(k % 3, k / 3) - 1, 0, size - 1))) / 9;
    moves = max(moves, 0.5);
    float shift = frac(52.9829189 * frac(dot(floor(position.xy) + 5.588238 * float(lens.frame & 63), float2(0.06711056, 0.00583715)))) - 0.5;
    float4 sum = float4(own.rgb, 1) / moves;
    for (int i = 0; i < SAMPLES; i++) {
        float along = 2 * (i + shift + 1) / (SAMPLES + 1) - 1;
        float2 q = clamp(p + most * along, float2(0), float2(size) - 1);
        int2 there = int2(q);
        float e = depth.Load(int3(there, 0));
        float away = abs(along) * reach;
        float its = max(length(half(there)), 0.5);
        // It moves over this pixel; this one moves off it; or both go together.
        float w = before(e, d) * saturate(1 - away / its) + before(d, e) * saturate(1 - away / moves)
                + 2 * (1 - smoothstep(0.95 * its, 1.05 * its, away)) * (1 - smoothstep(0.95 * moves, 1.05 * moves, away));
        sum += float4(picture.Load(int3(min(int2(q / scale), out_size - 1), 0)).rgb, 1) * w;
    }
    return float4(sum.rgb / sum.a, own.a);
}
#endif
