// The light a game baked (src/render/light.zig), looked up for what the picture shows, a texel for each square of `gi.factor`
// pixels, into the texture that shading takes indirect light from; and beside it which way that light mostly comes from, for
// bumps and for what mirrors (src/render/bakedlight.zig).
import shared;
import fromdepth;

/// Mirrored by `Level` in src/render/light.zig.
struct BakedLevel {
    float4 origin; // xyz the corner of cell (0, 0, 0), w metres between points, of which a cell is four wide
    uint4 dims; // xyz cells, w the first in `cells`
};

/// Mirrored by `Uniform` in src/render/bakedlight.zig.
struct BakedLight {
    BakedLevel levels[6];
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

/// What the level's brick about `at` gives a face turned to `n` (rgb) and one turned away (`behind`, if asked for), and which
/// way its light comes from, 1 long for one way only; w 0 where it has no brick or all is solid.
float4 brick(BakedLevel level, float3 at, float3 n, bool both, out float3 way) {
    way = 0;
    float3 q = (at - level.origin.xyz) / level.origin.w;
    uint3 cell = uint3(q / 4);
    uint which = cells[level.dims.w + (cell.z * level.dims.y + cell.y) * level.dims.x + cell.x];
    if (which == 0) return 0;
    float3 f = q - float3(cell * 4);
    float3 low = min(floor(f), 3);
    float3 part = f - low;
    uint first = (which - 1) * 125 + uint(dot(low, float3(1, 5, 25)));
    float3 sum = 0;
    float3 slant = 0;
    float middle = 0;
    float total = 0;
    for (uint k = 0; k < 8; k++) {
        uint3 far = uint3(k & 1, k >> 1 & 1, k >> 2);
        uint word = 6 * (first + far.x + 5 * far.y + 25 * far.z);
        uint head = points[word];
        if (head == 0xffffffffu) continue;
        float3 share = lerp(1 - part, part, float3(far));
        float w = share.x * share.y * share.z + 1e-4;
        // Points behind the face tell little of the light before it, and those close before it the most.
        if (!both) {
            float over = dot(float3(far) - part, n) + baked.lift;
            w *= (0.01 + smoothstep(-0.25, 0.1, over)) / (0.3 + max(over, 0));
        }
        float3 plus[3] = { unpacked(head), unpacked(points[word + 2]), unpacked(points[word + 4]) };
        float3 minus[3] = { unpacked(points[word + 1]), unpacked(points[word + 3]), unpacked(points[word + 5]) };
        for (uint a = 0; a < 3; a++) {
            // Of a leaf both sides together.
            sum += w * n[a] * n[a] * (both ? plus[a] + minus[a] : (n[a] < 0 ? minus[a] : plus[a]));
            float p = luminance(plus[a]);
            float m = luminance(minus[a]);
            slant[a] += w * (p - m);
            middle += w * (p + m);
        }
        total += w;
    }
    if (total == 0) return 0;
    way = 1.5 * slant / max(middle, 1e-9);
    return float4(sum / total, 1);
}

/// The light on a face at `p` turned to `n`, or on both sides of it together, and which way it comes from.
float3 lightOn(float3 p, float3 n, bool both, out float3 way) {
    float3 sum = 0;
    way = 0;
    float left = 1;
    for (uint i = 0; i < baked.count; i++) {
        BakedLevel level = baked.levels[i];
        float wide = 4 * level.origin.w;
        float3 at = p + n * (both ? 0 : min(baked.lift * level.origin.w, baked.most_lift));
        float3 size = float3(level.dims.xyz) * wide;
        bool last = i + 1 == baked.count;
        // All but by its edge, where it goes over to the next; past the last it is as at its edge.
        float3 in = min(at - level.origin.xyz, level.origin.xyz + size - at) / wide;
        float share = last ? left : saturate(min(in.x, min(in.y, in.z))) * left;
        if (share <= 0) continue;
        if (last) at = clamp(at, level.origin.xyz, level.origin.xyz + size * 0.9999);
        float3 from;
        float4 found = brick(level, at, n, both, from);
        if (found.w == 0) continue;
        sum += share * found.rgb;
        way += share * from;
        left -= share;
        if (left <= 0.001) break;
    }
    float all = max(1 - left, 1e-4);
    way /= all;
    return sum / all;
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
    if (ways) gp.x -= GI_GLOSS;
    if (any(gp >= int2(params.size)) || (ways && params.on != 1)) discard;
    int2 px = min(gp * int(params.factor) + params.at, int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    float3 way;
    if (d <= 0) return ways ? float4(0, 0, 0, NO_SURFACE) : float4(lightOn(view.eye.xyz, float3(0, 1, 0), true, way), baked.share < 1 ? baked.share : NO_SURFACE);
    float3 local = relativeAt(view, px, d);
    float3 p = view.eye.xyz + local;
    uint id = ids.Load(int3(px, 0));
    bool thin = id >= VOXEL_BASE && id != TERRAIN_ID && !isGrass(id);
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        thin = m.two_sided == 2 || isLeaf(m);
    }
    float3 n = isGrass(id) ? float3(0, 1, 0) : surfaceNormal(depth, view, px, local);
    float3 e = lightOn(p, n, thin, way);
    float dist = length(local);
    if (ways) return float4(way, dist);
    // Laid over the live light, the target keeps its own distance.
    return float4(e, baked.share < 1 ? baked.share : (thin ? -dist : dist));
}
