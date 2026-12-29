// TRIAL (milestone 11): grass blades generated per tile near the camera, from the terrain's height field and one
// ground layer's weight. One workgroup per tile; candidates are the R2 sequence shifted per tile, so any prefix is
// well spread and thinning by distance keeps a prefix: no blade moves as the camera does.
import shared;
import heightfield;

struct GrassParams {
    float4 colour; // rgb: blade colour, linear
    float4 far_colour; // rgb: the ground layer's mean colour, linear
    float4 sun; // xyz towards the sun
    float tile;
    float density; // blades per square metre within `near`
    float near;
    float radius;
    float fade;
    float height;
    float width;
    float lod1;
    float lod2;
    uint rule;
    uint layer;
    uint capacity;
    uint tiles;
    float shadow_len;
    uint shadow_steps;
    uint batch; // blades per drawn instance
};

struct Tile {
    float2 origin;
    uint candidates;
    uint seed;
};

struct Blade {
    float4 root; // xyz, w height
    float4 shape; // width, facing angle, bend, fade (0 near, 1 where the grass ends)
};

ConstantBuffer<View> view;
ConstantBuffer<GrassParams> grass;
ConstantBuffer<Terrain> terrain;
StructuredBuffer<Tile> tiles;
[format("r16ui")] Texture2D<uint> heights;
Texture2DArray<float4> ground_weights;
SamplerState weight_sampler;
RWStructuredBuffer<Blade> blades;
RWStructuredBuffer<DrawArgs> args; // 3 draws, then the same counts unclamped

groupshared uint counts[3];
groupshared uint bases[3];

uint hash(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

float unit(uint h) {
    return float(h >> 8) / 16777216.0;
}

/// Blades per square metre at distance d.
float densityAt(float d) {
    float n = max(d, grass.near);
    if (grass.rule == 0) return grass.density * grass.near / n;
    if (grass.rule == 1) return grass.density * (grass.near / n) * (grass.near / n);
    return grass.density;
}

/// Width scale at distance d: rules 0 and 1 keep a blade's width in pixels from `near` on.
float widthAt(float d) {
    return grass.rule == 2 ? 1.0 : max(d, grass.near) / grass.near;
}

/// The drawn terrain's height at xz: level 0's triangles (2 m quads split from (i, k) to (i+1, k+1)), not the bilinear field.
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

float layerWeight(float2 xz) {
    float texels = float(terrain.map_texels);
    float scale = 1 / (terrain.map_spacing * texels);
    float2 map = clamp((xz - terrain.origin) * scale + 0.5 / texels, 0.5 / texels, 1 - 0.5 / texels);
    float4 w0 = ground_weights.SampleLevel(weight_sampler, float3(map, 0), 0);
    float4 w1 = ground_weights.SampleLevel(weight_sampler, float3(map, 1), 0);
    float sum = max(dot(w0, 1) + dot(w1, 1), 1e-4);
    float w = grass.layer < 4 ? w0[grass.layer] : w1[grass.layer - 4];
    return w / sum;
}

bool sphereInFrustum(float3 c, float r) {
    for (int k = 0; k < 6; k++) if (dot(view.planes[k].xyz, c) + view.planes[k].w < -r) return false;
    return true;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 group : SV_GroupID, uint lane : SV_GroupIndex) {
    Tile t = tiles[group.x];
    uint rounds = (t.candidates + 63) / 64;
    float2 shift = float2(unit(hash(t.seed)), unit(hash(t.seed ^ 0x9e3779b9u)));
    float area = grass.tile * grass.tile;
    for (uint r = 0; r < rounds; r++) {
        if (lane < 3) counts[lane] = 0;
        GroupMemoryBarrierWithGroupSync();
        uint i = r * 64 + lane;
        bool keep = false;
        uint lod = 0;
        uint local = 0;
        Blade b;
        b.root = 0;
        b.shape = 0;
        if (i < t.candidates) {
            float2 u = frac(float2(uint2(i * 0xc13fa9a9u, i * 0x91e10da5u) >> 8) / 16777216.0 + shift);
            float2 xz = t.origin + u * grass.tile;
            float2 dh = xz - view.eye.xz;
            if (dot(dh, dh) < grass.radius * grass.radius) {
                float y = meshHeight(xz);
                float3 root = float3(xz.x, y, xz.y);
                float d = length(root - view.eye.xyz);
                float quota = densityAt(d) * area * saturate((layerWeight(xz) - 0.1) / 0.6);
                if (d < grass.radius && float(i) < quota) {
                    uint h = hash(i * 747796405u + t.seed);
                    // Clumps: the nearest of 3x3 jittered points on a 0.9 m grid sets height and lean.
                    float2 cell = floor(xz / 0.9);
                    float best = 1e9;
                    float2 centre = xz;
                    uint ch = 0;
                    for (int cz = -1; cz <= 1; cz++) for (int cx = -1; cx <= 1; cx++) {
                        float2 c = cell + float2(cx, cz);
                        uint hc = hash(uint(int(c.x) * 73856093) ^ uint(int(c.y) * 19349663) ^ 0x5bd1e995u);
                        float2 p = (c + float2(unit(hc), unit(hash(hc)))) * 0.9;
                        float dd = dot(p - xz, p - xz);
                        if (dd < best) {
                            best = dd;
                            centre = p;
                            ch = hc;
                        }
                    }
                    float grow = saturate((quota - float(i)) / max(0.25 * quota, 1));
                    float end = smoothstep(0, 1, saturate((grass.radius - d) / grass.fade));
                    float height = grass.height * (0.55 + 0.9 * unit(hash(ch ^ 0x1234u))) * (0.7 + 0.6 * unit(h)) * grow * end;
                    float2 away = xz - centre;
                    float angle = dot(away, away) > 1e-6 ? atan2(away.y, away.x) + (unit(hash(h)) - 0.5) * 1.2 : unit(hash(h)) * 6.2831853;
                    float bend = 0.15 + 0.45 * unit(hash(h ^ 0x51ed27u));
                    float width = grass.width * (0.7 + 0.6 * unit(hash(h ^ 0xa531u))) * widthAt(d);
                    keep = height > 0.004 && sphereInFrustum(root + float3(0, 0.5 * height, 0), 0.6 * height + 0.5 * width);
                    float lod_scale = view.proj_px / 935.3;
                    lod = d < grass.lod1 * lod_scale ? 0 : (d < grass.lod2 * lod_scale ? 1 : 2);
                    b.root = float4(root, height);
                    b.shape = float4(width, angle, bend, 1 - end);
                    if (keep) InterlockedAdd(counts[lod], 1, local);
                }
            }
        }
        GroupMemoryBarrierWithGroupSync();
        if (lane < 3) bases[lane] = counts[lane] > 0 ? args[3 + lane].instance_count.add(counts[lane]) : 0;
        GroupMemoryBarrierWithGroupSync();
        if (keep) {
            uint at = bases[lod] + local;
            if (at < grass.capacity) blades[lod * grass.capacity + at] = b;
        }
    }
}

/// After generation: the draws' counts, the unclamped ones kept for reading back.
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_clamp(uint lane : SV_GroupIndex) {
    // Each list's last batch is filled up with blades of no height.
    for (uint l = 0; l < 3; l++) {
        uint n = min(args[3 + l].instance_count.load(), grass.capacity);
        uint at = n + lane;
        if (lane < grass.batch && at < (n + grass.batch - 1) / grass.batch * grass.batch && at < grass.capacity) {
            Blade b;
            b.root = 0;
            b.shape = 0;
            blades[l * grass.capacity + at] = b;
        }
    }
    AllMemoryBarrierWithGroupSync();
    if (lane < 3) args[lane].instance_count.store((min(args[3 + lane].instance_count.load(), grass.capacity) + grass.batch - 1) / grass.batch);
}
