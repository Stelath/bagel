// Grass blades, made again every frame for each tile near the camera that src/render/grass.zig picks, from the
// terrain's height field and the ground layers' weights: nothing is kept per blade between frames. A workgroup
// takes a run of a tile's candidates. A tile's candidate points are the R2 sequence (Roberts 2018, "The Unreasonable Effectiveness of
// Quasirandom Sequences") offset by the tile's hash, each jittered within a cell of the densest grass, so any prefix
// of them is evenly spread. A candidate grows a blade while its index is below the tile's quota at its root: the
// density at its distance, times the tile's area, times what the layers there grow. As the camera nears, blades are
// only added, each growing in over the last quarter of the quota. Blades crowd in clumps of about CLUMP metres
// (Ghost of Tsushima's grass, GDC 2021): a jittered grid's nearest point sets their height and leans them away from
// it, both blended out near the clump's border. Each blade goes to one of three levels by its distance, which
// grass.slang draws with 7, 3 and 1 segments; each level's list holds at most its share of the buffer, and blades
// past that are counted and dropped. Built again with WIND, which leans each blade along the wind by the trees' gust
// field and a finer one scrolling with it (`grassSway`).
import shared;
import heightfield;

/// A workgroup's candidates: those of one tile from `first` to before `end`.
struct Tile {
    float2 origin; // world x and z of its corner
    uint first;
    uint end;
    float4 bank; // x is the upper water level, y is upwind shelter (0..3)
};

// cs_clamp's bindings first: under WebGPU's automatic layout its group holds only those.
ConstantBuffer<Grass> grass;
RWStructuredBuffer<uint4> blades; // a blade: xyz its root's bits, w as `packBlade` packs it
RWStructuredBuffer<DrawArgs> args; // a draw a level, then each level's blades as counted, past its capacity too
ConstantBuffer<View> view;
ConstantBuffer<Terrain> terrain;
StructuredBuffer<Tile> tiles;
[format("r16ui")] Texture2D<uint> heights;
Texture2DArray<float4> ground_weights; // the terrain's: array layer k holds ground layers 4k to 4k + 3

/// Metres between clump centres.
static const float CLUMP = 0.9;
/// Metres either side of a clump's border over which its height and lean blend into the next clump's.
static const float CLUMP_BORDER = 0.45;
/// A layer grows nothing below this weight, and all it grows from this one up.
static const float WEIGHT_FROM = 0.1;
static const float WEIGHT_TO = 0.7;

groupshared Atomic<uint> counts[3];
groupshared uint bases[3];

/// The drawn terrain's height at `xz`: level 0's triangles (quads of a height spacing, split from (i, k) to
/// (i + 1, k + 1) as src/render/terrain.zig's indices are), which the bilinear field differs from by up to the
/// quad's twist. Level 0 reaches far past the grass, so no morph moves it.
float meshHeight(float2 xz) {
    float2 f = (xz - terrain.origin) / terrain.spacing;
    int2 i = int2(floor(f));
    float2 c = f - float2(i);
    float a = sampleHeight(heights, terrain, i);
    float a1 = sampleHeight(heights, terrain, i + int2(1, 0));
    float s = sampleHeight(heights, terrain, i + int2(0, 1));
    float s1 = sampleHeight(heights, terrain, i + int2(1, 1));
    return c.y >= c.x ? a + (s1 - s) * c.x + (s - a) * c.y : a + (a1 - a) * c.x + (s1 - a1) * c.y;
}

/// What each layer grows at `xz`, blades a square metre near the eye: its density times its share of the ground,
/// ramped from WEIGHT_FROM to WEIGHT_TO. Bilinear between map texels as src/render/grass.zig bounds it per tile.
void growth(float2 xz, out float q[8]) {
    float2 f = clamp((xz - terrain.origin) / terrain.map_spacing, 0, float(terrain.map_texels - 1));
    int2 i = min(int2(f), int2(int(terrain.map_texels) - 2));
    float2 c = f - float2(i);
    float4 a0 = ground_weights.Load(int4(i, 0, 0));
    float4 b0 = ground_weights.Load(int4(i + int2(1, 0), 0, 0));
    float4 c0 = ground_weights.Load(int4(i + int2(0, 1), 0, 0));
    float4 d0 = ground_weights.Load(int4(i + int2(1, 1), 0, 0));
    float4 a1 = grass.layer_count > 4 ? ground_weights.Load(int4(i, 1, 0)) : 0;
    float4 b1 = grass.layer_count > 4 ? ground_weights.Load(int4(i + int2(1, 0), 1, 0)) : 0;
    float4 c1 = grass.layer_count > 4 ? ground_weights.Load(int4(i + int2(0, 1), 1, 0)) : 0;
    float4 d1 = grass.layer_count > 4 ? ground_weights.Load(int4(i + int2(1, 1), 1, 0)) : 0;
    float sa = dot(a0, 1) + dot(a1, 1);
    float sb = dot(b0, 1) + dot(b1, 1);
    float sc = dot(c0, 1) + dot(c1, 1);
    float sd = dot(d0, 1) + dot(d1, 1);
    float4 wa0 = sa > 0 ? a0 / sa : 0, wb0 = sb > 0 ? b0 / sb : 0, wc0 = sc > 0 ? c0 / sc : 0, wd0 = sd > 0 ? d0 / sd : 0;
    float4 wa1 = sa > 0 ? a1 / sa : 0, wb1 = sb > 0 ? b1 / sb : 0, wc1 = sc > 0 ? c1 / sc : 0, wd1 = sd > 0 ? d1 / sd : 0;
    float4 w0 = lerp(lerp(wa0, wb0, c.x), lerp(wc0, wd0, c.x), c.y);
    float4 w1 = lerp(lerp(wa1, wb1, c.x), lerp(wc1, wd1, c.x), c.y);
    float excluded = 0;
    [unroll] for (uint l = 0; l < 8; l++) {
        q[l] = 0;
        if (l >= grass.layer_count || (grass.layers[l].far.a == 0 && grass.layers[l].flowers.z == 0)) continue;
        float w = l < 4 ? w0[l] : w1[l - 4];
        excluded += w * grass.layers[l].flowers.z;
        q[l] = saturate((w - WEIGHT_FROM) / (WEIGHT_TO - WEIGHT_FROM)) * grass.layers[l].far.a;
    }
    // Use the same bilinear weight field as the terrain. Keep the irregular
    // transition within the soil side of the material boundary.
    if (excluded > 0) {
        float cover = 1 - smoothstep(0.0, 0.44, bareCover(xz, excluded));
        [unroll] for (uint l = 0; l < 8; l++) q[l] *= cover;
    }
}

bool sphereInFrustum(float3 c, float r) {
    for (int k = 0; k < 6; k++) if (dot(view.planes[k].xyz, c) + view.planes[k].w < -r) return false;
    return true;
}

/// The tallest blade over its layer's mean height: a flower in a big clump on a tussock.
static const float TALLEST = 3.7; // grass.zig's tallest

/// As shared.slang's `bladeHeight` and the rest read it, without the wind's lean.
uint packBlade(float height, float angle, uint layer, float shelter, uint variant) {
    uint h = min(uint(height * 500 + 0.5), 1023u);
    uint a = uint(frac(angle / (2 * PI)) * 64) & 63;
    return h | (a << 10) | (uint(shelter) << 16) | (layer << 18) | (variant << 21);
}

/// The species of a mixed sward's blade at `xz`: `form` its own number, `clump` its clump's and `inside` how far
/// within the clump it is. Each has its own patches, thinning out into the next one's.
uint species(float2 xz, float form, float clump, float inside) {
    float turf = smoothstep(0.62, 0.80, valueNoise(xz * 0.46, 4096, 61));
    if (form < 0.9 * turf) return BLADE_TURF;
    form = frac(form * 7.13);
    // Low dark leaves crowd some clumps, fine blades others, and both stand between the broad blades of the rest.
    float fine = 0.75 * smoothstep(0.55, 0.80, valueNoise(xz * 0.17, 1024, 62));
    if (form < (clump < fine ? 0.80 : 0.12 + 0.22 * (1 - inside))) return BLADE_FINE;
    form = frac(form * 5.31);
    if (form < 0.10 * smoothstep(0.58, 0.82, valueNoise(xz * 0.31, 1024, 63))) return BLADE_STALK;
    return form > (clump > 0.82 ? 0.45 : 0.90) ? BLADE_LEAF : BLADE_LONG;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 group : SV_GroupID, uint lane : SV_GroupIndex) {
    Tile t = tiles[group.x];
    uint2 at = uint2(int2(round(t.origin / grass.tile)));
    uint seed = at.x * 73856093u ^ at.y * 19349663u;
    uint rounds = (t.end - t.first + 63) / 64;
    float2 shift = float2(hash01(uint2(seed, 1), 0), hash01(uint2(seed, 2), 0));
    float area = grass.tile * grass.tile;
    // Half a cell either way, a cell of the densest grass any layer grows.
    float jitter = 1 / (sqrt(grass.density) * grass.tile);
    for (uint r = 0; r < rounds; r++) {
        if (lane < 3) counts[lane].store(0);
        GroupMemoryBarrierWithGroupSync();
        uint i = t.first + r * 64 + lane;
        bool keep = false;
        uint level = 0;
        uint local = 0;
        uint4 blade = 0;
        if (i < t.end) {
            float2 u = float2(uint2(i * 0xc13fa9a9u, i * 0x91e10da5u) >> 8) / 16777216.0 + shift;
            u += (float2(hash01(uint2(i, seed), 3), hash01(uint2(i, seed), 4)) - 0.5) * jitter;
            float2 xz = t.origin + frac(u) * grass.tile;
            float3 root = float3(xz.x, meshHeight(xz), xz.y);
            float d = length(root - view.eye.xyz);
            // Past what all layers together could grow here, or thinned out: none, whatever the weights.
            float most = 0;
            for (uint l = 0; l < grass.layer_count; l++) most += grass.layers[l].far.a;
            bool live = root.y > t.bank.x && d < grass.radius && float(i) < most * grass.near / max(d, grass.near) * area && hash01(uint2(i, seed), 15) < grassKept(grass, d);
            float q[8] = { 0, 0, 0, 0, 0, 0, 0, 0 };
            float total = 0;
            if (live) {
                growth(xz, q);
                for (uint l = 0; l < 8; l++) total += q[l];
            }
            float quota = total * grass.near / max(d, grass.near) * area;
            if (live && float(i) < quota) {
                // The layer it grows from, in proportion to what each grows here.
                float pick = hash01(uint2(i, seed), 5) * total;
                uint layer = 0;
                for (uint l = 0; l < 8; l++) if (q[l] > 0) {
                    layer = l;
                    pick -= q[l];
                    if (pick < 0) break;
                }
                float grow = saturate((quota - float(i)) / max(0.25 * quota, 1));
                float end = smoothstep(0, 1, saturate((grass.radius - d) / (GRASS_SHRINK * grass.radius)));
                float width = 0.016 * max(d, grass.near) / grass.near / grassKept(grass, d);
                float max_h = grass.layers[layer].colour.a * TALLEST * grow * end;
                float pad = grass.layers[layer].flowers.y > 0 ? 0.6 : 0;
                if (max_h > 0.004 && sphereInFrustum(root + float3(0, 0.5 * max_h, 0), max_h + width + pad)) {
                    // The nearest and second-nearest clump centres of a jittered grid.
                    float2 cell = floor(xz / CLUMP);
                    float near1_sq = 1e18, near2_sq = 1e18;
                    float2 centre = xz;
                    float size1 = 1, size2 = 1;
                    float clump = 0;
                    [unroll] for (int cz = -1; cz <= 1; cz++) [unroll] for (int cx = -1; cx <= 1; cx++) {
                        uint2 key = uint2(int2(cell) + int2(cx, cz));
                        float2 p = (cell + float2(cx, cz) + float2(hash01(key, 6), hash01(key, 7))) * CLUMP;
                        float size = 0.7 + 0.6 * hash01(key, 8);
                        float2 diff = p - xz;
                        float dd = dot(diff, diff);
                        if (dd < near1_sq) {
                            near2_sq = near1_sq;
                            size2 = size1;
                            near1_sq = dd;
                            size1 = size;
                            centre = p;
                            clump = hash01(key, 51);
                        } else if (dd < near2_sq) {
                            near2_sq = dd;
                            size2 = size;
                        }
                    }
                    // 1 inside the clump, 0.5 on its border, where both clumps' sizes meet and blades face anywhere.
                    float inside = 0.5 + 0.5 * saturate((sqrt(near2_sq) - sqrt(near1_sq)) / CLUMP_BORDER);
                    float size = lerp(size2, size1, inside);
                    float height = grass.layers[layer].colour.a * size * (0.7 + 0.6 * hash01(uint2(i, seed), 9)) * grow * end;
                    uint variant = 0;
                    uint plane = uint(grass.layers[layer].flowers.x);
                    if (plane != 0) {
                        // Avoid sparse, tall stalks in the transition to bare stone.
                        float mgrow = smoothstep(0.0, 0.42, total / grass.layers[layer].far.a);
                        float patch = valueNoise(xz * float2(0.32, 0.21), 1024, 72);
                        float tuft = valueNoise(xz * 1.75, 1024, 196);
                        float swath = valueNoise(xz * float2(0.11,0.19),1024,195);
                        height *= mgrow * lerp(0.29,1.12,smoothstep(0.22,0.76,0.52*patch+0.30*tuft+0.18*swath)) * (0.42 + 0.60 * tussock(xz, grass.layers[layer].flowers.w > 0));
                        float form = hash01(uint2(i, seed), 81);
                        bool mixed = grass.layers[layer].flowers.w > 0;
                        if (mixed) variant = species(xz, hash01(uint2(i, seed), 82), clump, inside);
                        else variant = form < 0.035 + 0.255 * smoothstep(0.36,0.77,tuft) ? BLADE_LEAF : 0;
                        if (form < 0.10) {
                            float2 atMap = (xz - terrain.origin) / terrain.map_spacing;
                            int2 texel = int2(clamp(floor(atMap + 0.5), 0, float(terrain.map_texels - 1)));
                            float field = ground_weights.Load(int4(texel, plane, 0)).r;
                            float drift = smoothstep(0.50,0.74,valueNoise(xz * 0.55,1024,41));
                            float share = 0.075 * drift;
                            // In a mixed sward small bunches of them, from where the modelled flowers thin out.
                            if (mixed) share = (0.008 + (0.018 + 0.11 * flowerValley(xz)) * drift * smoothstep(0.35, 0.7, valueNoise(xz * 1.3, 4096, 66))) * smoothstep(7, 14, d);
                            if (form < field * share) variant = BLADE_FLOWER;
                        }
                        if (mixed) height *= 0.66 + 0.62 * valueNoise(xz * 4.3, 4096, 64);
                        if (variant == BLADE_FLOWER) height *= !mixed && seedPlume(xz) ? 1.75 : 1.3;
                        if (variant == BLADE_LEAF) height *= 0.7;
                        if (variant == BLADE_LONG) height *= clump < 0.3 ? 1.32 : 1.0;
                        if (variant == BLADE_STALK) height *= 1.38;
                        if (variant == BLADE_TURF) height *= 0.74;
                    }
                    float2 away = xz - centre;
                    float ra = hash01(uint2(i, seed), 10) * 2 * PI;
                    float sr, cr;
                    sincos(ra, sr, cr);
                    float2 random = float2(cr, sr);
                    float2 facing = (dot(away, away) > 1e-8 ? normalize(away) : random) * (2 * inside - 1) + random * 0.6;
                    // A mixed sward is a tangle, combed one way here and another there; only its tussocks spray outwards.
                    if (grass.layers[layer].flowers.w > 0) {
                        float comb = 4 * PI * valueNoise(xz * 0.085, 1024, 65);
                        facing = facing * (variant == BLADE_LONG ? 0.9 : 0.25) + random * 0.65 + float2(cos(comb), sin(comb)) * 0.45;
                    }
                    float angle = atan2(facing.y, facing.x);
                    if (grass.layers[layer].flowers.y > 0) {
                        // Several directions per root, with leaves fanning out from
                        // the same centre. Quantise the centre inside the source tile.
                        float2 site = floor((xz - t.origin) * 2);
                        uint2 key = uint2(uint(site.x) + 8 * uint(site.y), seed);
                        float2 sprout = (site + 0.16 + 0.68 * float2(hash01(key, 30), hash01(key, 31))) * 0.5;
                        float2 stem = t.origin + sprout;
                        root = float3(stem.x, meshHeight(stem), stem.y);
                        variant = BLADE_ROSETTE;
                        angle = hash01(uint2(i, seed), 32) * (2 * PI);
                        float patch = hash01(key, 33);
                        height *= smoothstep(0.40, 0.78, patch) * (1 - smoothstep(10, 22, d));
                        // Snapping to a clump can move a root across the material edge.
                        float atStem[8];
                        growth(stem, atStem);
                        if (root.y <= t.bank.x || atStem[layer] <= 0) height = 0;
                    }
                    keep = height > 0.004 && sphereInFrustum(root + float3(0, 0.5 * height, 0), height + width);
                    float lod_at = 0.8 + 0.4 * hash01(uint2(i, seed), 11);
                    // A long blade's arc shows its corners the farthest.
                    if (variant == BLADE_LONG) lod_at *= 1.2;
                    level = d < grass.lod1 * lod_at ? 0 : (d < grass.lod2 * lod_at ? 1 : 2);
                    // A bloom keeps its head for as long as it is seen.
                    if (variant == BLADE_FLOWER) level = min(level, 1);
                    blade = uint4(asuint(root), packBlade(height, angle, layer, t.bank.y, variant));
#ifdef WIND
                    blade.w |= grassSway(view.wind, blade) << 24;
#endif
                    if (keep) local = counts[level].add(1);
                }
            }
        }
        GroupMemoryBarrierWithGroupSync();
        if (lane < 3) {
            uint n = counts[lane].load();
            bases[lane] = n > 0 ? args[3 + lane].instance_count.add(n) : 0;
        }
        GroupMemoryBarrierWithGroupSync();
        if (keep) {
            uint at = grass.first[level] + bases[level] + local;
            if (at < grass.first[level + 1]) blades[at] = blade;
        }
    }
}

/// After cs_main: each level's draw count in instances of `Grass.batch` blades, its last one filled up with blades
/// of no height, which draw nothing.
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_clamp(uint lane : SV_GroupIndex) {
    for (uint l = 0; l < 3; l++) {
        uint n = min(args[3 + l].instance_count.load(), grass.first[l + 1] - grass.first[l]);
        uint end = (n + grass.batch - 1) / grass.batch * grass.batch;
        if (n + lane < end) blades[grass.first[l] + n + lane] = 0;
        if (lane == 0) args[l].instance_count.store(end / grass.batch);
    }
}
