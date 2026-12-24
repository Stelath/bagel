// The last passes of building one level of the indirect light's clipmap (src/render/gi.zig), over the level's new
// cells after shaders/gibuild.slang's splat. cs_inject turns each cell's sums into its extinction, and the ground's
// share of the cell, from the terrain's heights, into more; it lights what the sun's shadow cascades hold. cs_bounce
// lights the rest by cones towards the sun through the clipmap, and adds the light gathered at the cell by six cones
// through what was built before, so bounces build up over builds. cs_commit writes the light into the clipmap. Each
// reads only what the one before wrote. Each entry point uses a prefix of the bindings below, as WebGPU's automatic
// layouts need: cs_commit the first three, cs_bounce all but the sun's shadows, cs_inject all.
//
// A cell's sums in `accum`, GI_ACCUM words: after the splat, fixed point, its extinction and that times the share of
// light scattered (rgb); after cs_inject, floats, the share scattered (rgb), the instances' extinction, and the sun's
// visibility at the centre and on the ground, -1 where the cascades do not hold it; after cs_bounce, its light (rgb).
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

/// Half-width over distance of the cones towards the sun.
static const float SUN_TANGENT = 0.3;
/// Of the six cones gathering a cell's light: each a quarter of the sphere wide.
static const float BOUNCE_TANGENT = 1;

struct Cell {
    uint index; // in the level's storage
    int3 world; // world cell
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

/// The ground's extinction per metre in the cell, as a medium filling the share of the cell below it, so that a cone
/// across the cell keeps the share above; and the ground's height there.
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

/// The sun's visibility at `p` from the cascades; -1 where they do not hold it, outside the view whose casters they keep.
float cascadeSun(float3 p, float3 geo, float radius) {
    if (!inView(p, radius)) return -1;
    uint cascade;
    shadows_sway = false;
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
    // The sun's light alone where the cascades hold it, for cs_bounce's cones to read.
    float3 light = params.furnace.a == 1 ? params.furnace.rgb : scattered * sunLight(params) * max(vis, 0) / (4 * PI);
    // WebGPU's automatic layouts drop what an entry point never reads: a read of the sky's tables no thread makes
    // keeps their bindings, so this pass's group holds the seam's whole, as cs_bounce's does.
    if (id.x == 0xffffffffu) light += skyIrradiance(float3(0, 1, 0));
    grid[params.level * GI_CELLS + c.index] = float4(sigma + ground > 0 ? light * sigma / (sigma + ground) : 0, sigma + ground);
    accum[at].store(asuint(scattered.r));
    accum[at + 1].store(asuint(scattered.g));
    accum[at + 2].store(asuint(scattered.b));
    accum[at + 3].store(asuint(sigma));
    accum[at + 4].store(asuint(vis));
    accum[at + 5].store(asuint(vis_ground));
}

/// The sun's visibility at `p` through the clipmap, from `t0` metres towards it.
float clipmapSun(float3 p, float t0) {
    Cells cells;
    return march(cells, params, p, sky.sun_direction.xyz, SUN_TANGENT, t0, 0).kept;
}

/// Light gathered at `p` from the clipmap, cells one `side` out on, and the sky past it, kept in the shares the
/// cones kept: the mean over the six cones of the radiance arriving.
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
            // Within the cell, the mean of exp(-sigma x) over its depth: its own leaves shade the rest.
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
