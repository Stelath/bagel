// Each entry point uses a prefix of the bindings, as WebGPU's automatic layouts need.
import shared;
import cones;
import heightfield;
import sky;
import shadow;

ConstantBuffer<Gi> params;
RWStructuredBuffer<Atomic<uint>> accum;
RWStructuredBuffer<float4> grid;
ConstantBuffer<Terrain> terrain;
[format("r16ui")] Texture2D<uint> heights;

struct Cells : IGrid {
    float4 cell(uint index) {
        return grid[index];
    }
};

static const float SUN_TANGENT = 0.3;
static const float BOUNCE_TANGENT = 1;

struct Cell {
    uint index;
    int3 world;
    float3 centre;
    float side;
};

bool cellOf(uint id, out Cell c) {
    c.index = id;
    c.world = cellAt(params, id);
    c.side = cellSide(params, params.level);
    c.centre = (float3(c.world) + 0.5) * c.side;
    return id < GI_CELLS && isNew(params, c.world);
}

float groundIn(Cell c, out float height) {
    height = -FLT_MAX;
    if (params.ground == 0) return 0;
    height = heightAt(heights, terrain, c.centre.xz);
    float below = saturate((height - (c.centre.y - 0.5 * c.side)) / c.side);
    return below >= 0.999 ? 30 / c.side : -log(1 - below) / c.side;
}

bool inView(float3 p, float radius) {
    for (uint k = 0; k < 6; k++) if (dot(params.planes[k].xyz, p) + params.planes[k].w < -radius) return false;
    return true;
}

float cascadeSun(float3 p, float3 geo, float radius) {
    if (!inView(p, radius)) return -1;
    uint cascade;
    float v = sunVisibility(p, geo, cascade);
    return cascade < CASCADES ? v : -1;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_inject(uint3 id : SV_DispatchThreadID) {
    Cell c;
    if (!cellOf(id.x, c)) return;
    uint at = c.index * GI_ACCUM;
    float sigma = float(accum[at].load()) / GI_FIXED;
    float3 scattered = sigma > 0 ? float3(accum[at + 1].load(), accum[at + 2].load(), accum[at + 3].load()) / GI_FIXED / sigma : 0;
    float height;
    float ground = groundIn(c, height);
    float vis = sigma > 0 ? cascadeSun(c.centre, sky.sun_direction.xyz, c.side) : -1;
    float vis_ground = ground > 0 && height < c.centre.y + 0.5 * c.side ? cascadeSun(float3(c.centre.x, height, c.centre.z), float3(0, 1, 0), c.side) : -1;
    float3 light = params.furnace.a == 1 ? params.furnace.rgb : scattered * sunLight(params) * max(vis, 0) / (4 * PI);
    // WebGPU's automatic layouts drop what an entry point never reads: a read of the sky's tables no thread makes keeps
    // their bindings.
    if (id.x == 0xffffffffu) light += skyIrradiance(float3(0, 1, 0));
    grid[params.level * GI_CELLS + c.index] = float4(sigma + ground > 0 ? light * sigma / (sigma + ground) : 0, sigma + ground);
    accum[at].store(asuint(scattered.r));
    accum[at + 1].store(asuint(scattered.g));
    accum[at + 2].store(asuint(scattered.b));
    accum[at + 3].store(asuint(sigma));
    accum[at + 4].store(asuint(vis));
    accum[at + 5].store(asuint(vis_ground));
}

float clipmapSun(float3 p, float t0) {
    Cells cells;
    return march(cells, params, p, sky.sun_direction.xyz, SUN_TANGENT, t0, 0).kept;
}

float3 meanRadiance(float3 p, float side) {
    Cells cells;
    float3 light = 0;
    float3 open = 0;
    float kept = 0;
    float sky_total = 0;
    for (uint k = 0; k < 6; k++) {
        float3 d = float3(k / 2 == 0 ? 1 : 0, k / 2 == 1 ? 1 : 0, k / 2 == 2 ? 1 : 0) * (k % 2 == 0 ? 1.0 : -1.0);
        Cone cone = march(cells, params, p, d, BOUNCE_TANGENT, side, 0);
        float l = luminance(openRadiance(params, d));
        light += cone.light;
        kept += cone.kept * l;
        sky_total += l;
        open += openIrradiance(params, d);
    }
    return light / 6 + open / (6 * PI) * kept / max(sky_total, 1e-6);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_bounce(uint3 id : SV_DispatchThreadID) {
    Cell c;
    if (!cellOf(id.x, c)) return;
    uint at = c.index * GI_ACCUM;
    float3 scattered = float3(asfloat(accum[at].load()), asfloat(accum[at + 1].load()), asfloat(accum[at + 2].load()));
    float sigma = asfloat(accum[at + 3].load());
    float vis = asfloat(accum[at + 4].load());
    float vis_ground = asfloat(accum[at + 5].load());
    float height;
    float ground = groundIn(c, height);
    float3 sun = sunLight(params);
    float3 light = 0;
    if (params.furnace.a == 1) {
        light = params.furnace.rgb;
    } else {
        if (sigma > 0) {
            float x = max(sigma * c.side, 1e-4);
            if (vis < 0) vis = clipmapSun(c.centre, c.side) * (1 - exp(-x)) / x;
            float3 mean = params.bounce != 0 ? meanRadiance(c.centre, c.side) : 0;
            light = scattered * (sun * vis / (4 * PI) + mean);
        }
        if (ground > 0) {
            float3 top = float3(c.centre.x, height, c.centre.z);
            if (vis_ground < 0) vis_ground = clipmapSun(top, c.side);
            float3 up = openIrradiance(params, float3(0, 1, 0));
            if (params.bounce != 0) {
                Cells cells;
                Cone cone = march(cells, params, top, float3(0, 1, 0), BOUNCE_TANGENT, c.side, 0);
                up = PI * cone.light + up * cone.kept;
            }
            float3 g = sky.ground_albedo.rgb / PI * (sun * vis_ground * saturate(sky.sun_direction.y) + up);
            light = (light * sigma + g * ground) / (sigma + ground);
        }
    }
    accum[at].store(asuint(light.r));
    accum[at + 1].store(asuint(light.g));
    accum[at + 2].store(asuint(light.b));
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_commit(uint3 id : SV_DispatchThreadID) {
    Cell c;
    if (!cellOf(id.x, c)) return;
    uint at = c.index * GI_ACCUM;
    uint g = params.level * GI_CELLS + c.index;
    grid[g] = float4(asfloat(accum[at].load()), asfloat(accum[at + 1].load()), asfloat(accum[at + 2].load()), grid[g].a);
    for (uint k = 0; k < GI_ACCUM; k++) accum[at + k].store(0);
}
