// The light a game baked (src/render/light.zig), looked up for what the picture shows, a texel for each square of `gi.factor`
// pixels, into the texture that shading takes indirect light from; and beside it which way that light mostly comes from, for
// bumps and for what mirrors (src/render/bakedlight.zig).
import shared;
import fromdepth;

static const uint BAKED_LEVELS = 6;
/// Points along a brick, on a cell's corners too: those between two bricks are in both.
static const uint BAKED_SIDE = 5;

/// Mirrored by `Level` in src/render/light.zig.
struct BakedLevel {
    float4 origin; // xyz the corner of cell (0, 0, 0), w metres between points, of which a cell is four wide
    uint4 dims; // xyz cells, w the first in `cells`
};

/// Mirrored by `Uniform` in src/render/bakedlight.zig.
struct BakedLight {
    BakedLevel levels[BAKED_LEVELS];
    uint count;
    float lift; // how far off a face its light is looked up, in spacings, and at most in metres
    float most_lift;
    float share; // how much of the light is the baked one, 0 to 1
};

ConstantBuffer<View> view;
ConstantBuffer<Gi> params;
ConstantBuffer<BakedLight> baked;
Texture2D<float> depth; // reversed
Texture2D<uint> ids;
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;
StructuredBuffer<uint> cells; // a level after the other: 0 for none, else one more than the brick's index
StructuredBuffer<uint> points; // six words each: irradiance on faces along +x, -x, +y, -y, +z, -z; the first all ones in something solid

float3 unpacked(uint x) {
    return float3(x & 511, x >> 9 & 511, x >> 18 & 511) * exp2(float(x >> 27) - 24);
}

/// What the level's brick about `at` gives a face turned to `n`, or with `both` it and one turned away together; with `ways`
/// instead which way its light comes from, 1 long for one way only. w 0 where it has no brick or all is solid.
float4 brick(BakedLevel level, float3 at, float3 n, bool both, bool ways) {
    float3 q = (at - level.origin.xyz) / level.origin.w;
    uint3 cell = uint3(q / (BAKED_SIDE - 1));
    uint which = cells[level.dims.w + (cell.z * level.dims.y + cell.y) * level.dims.x + cell.x];
    if (which == 0) return 0;
    float3 f = q - float3(cell * (BAKED_SIDE - 1));
    float3 low = min(floor(f), BAKED_SIDE - 2);
    float3 part = f - low;
    uint first = (which - 1) * BAKED_SIDE * BAKED_SIDE * BAKED_SIDE + uint(dot(low, float3(1, BAKED_SIDE, BAKED_SIDE * BAKED_SIDE)));
    // Of the six faces the three this one is turned to, by how much.
    uint3 sides = uint3(n.x < 0 ? 1 : 0, n.y < 0 ? 3 : 2, n.z < 0 ? 5 : 4);
    float3 sum = 0;
    float middle = 0;
    float total = 0;
    for (uint k = 0; k < 8; k++) {
        uint3 far = uint3(k & 1, k >> 1 & 1, k >> 2);
        uint word = 6 * (first + far.x + BAKED_SIDE * far.y + BAKED_SIDE * BAKED_SIDE * far.z);
        if (points[word] == 0xffffffffu) continue;
        float3 share = lerp(1 - part, part, float3(far));
        float w = share.x * share.y * share.z + 1e-4;
        // Points behind the face tell little of the light before it, and those close before it the most.
        if (!both) {
            float over = dot(float3(far) - part, n) + baked.lift;
            w *= (0.01 + smoothstep(-0.25, 0.1, over)) / (0.3 + max(over, 0));
        }
        total += w;
        if (ways) {
            float3 plus = float3(luminance(unpacked(points[word])), luminance(unpacked(points[word + 2])), luminance(unpacked(points[word + 4])));
            float3 minus = float3(luminance(unpacked(points[word + 1])), luminance(unpacked(points[word + 3])), luminance(unpacked(points[word + 5])));
            sum += w * (plus - minus);
            middle += w * dot(plus + minus, 1);
            continue;
        }
        float3 lit = n.x * n.x * unpacked(points[word + sides.x]) + n.y * n.y * unpacked(points[word + sides.y]) + n.z * n.z * unpacked(points[word + sides.z]);
        if (both) lit += n.x * n.x * unpacked(points[word + (sides.x ^ 1)]) + n.y * n.y * unpacked(points[word + (sides.y ^ 1)]) + n.z * n.z * unpacked(points[word + (sides.z ^ 1)]);
        sum += w * lit;
    }
    if (total == 0) return 0;
    return float4(ways ? 1.5 * sum / max(middle, 1e-9) : sum / total, 1);
}

/// `brick` of the finest level that has one at `p`, and by its edge of the next with it.
float3 lightOn(float3 p, float3 n, bool both, bool ways) {
    float3 sum = 0;
    float left = 1;
    for (uint i = 0; i < baked.count; i++) {
        BakedLevel level = baked.levels[i];
        float wide = 4 * level.origin.w;
        float3 at = p + n * (both ? 0 : min(baked.lift * level.origin.w, baked.most_lift));
        float3 size = float3(level.dims.xyz) * wide;
        bool last = i + 1 == baked.count;
        float3 in = min(at - level.origin.xyz, level.origin.xyz + size - at) / wide;
        float share = last ? left : saturate(min(in.x, min(in.y, in.z))) * left;
        if (share <= 0) continue;
        // Past the last it is as at its edge.
        if (last) at = clamp(at, level.origin.xyz, level.origin.xyz + size * 0.9999);
        float4 found = brick(level, at, n, both, ways);
        if (found.w == 0) continue;
        sum += share * found.rgb;
        left -= share;
        if (left <= 0.001) break;
    }
    return sum / max(1 - left, 1e-4);
}

/// What to lay over the live light for it to be `baked.share` of the two. The live light's history is the last frame's of
/// both, so only as much as a new frame brings to that: laid over whole each time it would soon be all there is.
/// shortcut: indoors the history also goes by its age (`Held`), and the share is a little off; give it that one's when a room fades.
float laidOver() {
    float fresh = params.history != 0 ? baked.share * HISTORY_BLEND : baked.share;
    return fresh / (1 - baked.share + fresh);
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    // The light's place, and beside it the ways'.
    float2 size = float2(GI_GLOSS + params.size.x, params.size.y);
    float2 uv = float2((vid & 1) * 2, vid & 2) * size;
    return float4(2 * uv.x / GI_SIZE.x - 1, 1 - uv.y / GI_SIZE.y, 0, 1);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 gp = int2(position.xy);
    bool ways = gp.x >= GI_GLOSS;
    // The ways change little from place to place: one for each four texels of the light.
    if (ways) gp = 2 * (gp - int2(GI_GLOSS, 0)) + 1;
    if (any(gp >= int2(params.size) + int(ways)) || (ways && params.on != 1)) discard;
    int2 px = min(gp * int(params.factor) + params.at, int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return ways ? float4(0, 0, 0, 1) : float4(lightOn(view.eye.xyz, float3(0, 1, 0), true, false), baked.share < 1 ? laidOver() : NO_SURFACE);
    float3 local = relativeAt(view, px, d);
    float3 p = view.eye.xyz + local;
    uint id = ids.Load(int3(px, 0));
    bool thin = id >= VOXEL_BASE && id != TERRAIN_ID && !isGrass(id);
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        thin = m.two_sided == 2 || isLeaf(m);
    }
    float3 n = isGrass(id) ? float3(0, 1, 0) : surfaceNormal(depth, view, px, local);
    float3 e = lightOn(p, n, thin, ways);
    float dist = length(local);
    if (ways) return float4(e, 1);
    // Laid over the live light, the target keeps its own distance.
    return float4(e, baked.share < 1 ? laidOver() : (thin ? -dist : dist));
}
