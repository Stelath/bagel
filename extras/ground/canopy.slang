// Bruneton and Neyret 2012, "Real-time Realistic Rendering and Lighting of Forests".
import shared;
import heightfield;
import lighting;
import shading;
import sky;

static const float HEIGHT_UNIT = 0.25;

ConstantBuffer<View> view;
ConstantBuffer<Terrain> terrain;
StructuredBuffer<Patch> patches;
[format("r16ui")] Texture2D<uint> heights;
Texture2D<float4> canopy_shape;
SamplerState canopy_sampler;
Texture2D<float4> canopy_look;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float lift : LIFT;
};

static const uint RELIEF_STEPS = 6;
static const float OPAQUE = 254.0 / 255.0;
static const float3 CROWN_TINT = float3(0.86, 0.94, 1.22);

float2 mapUv(float2 xz, float texels) {
    return (xz - terrain.origin) / (terrain.map_spacing * float(terrain.map_texels)) + 0.5 / texels;
}

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint n = terrain.grid + 1;
    float3 ground = patchVertex(heights, terrain, patches[iid], float2(float(vid % n), float(vid / n)), view.eye.xyz);
    float d = length(ground - view.eye.xyz);
    float texel = terrain.map_spacing / 2;
    float level = max(log2(2 * d / (view.proj_px * texel)), 0);
    float top = canopy_shape.SampleLevel(canopy_sampler, mapUv(ground.xz, 2 * float(terrain.map_texels)), level).r * 255 * HEIGHT_UNIT;
    VsOut o;
    o.world = ground + float3(0, top, 0);
    o.lift = top;
    o.position = projectRelative(view, o.world - view.eye.xyz);
    return o;
}

struct Cover {
    bool met;
    float alpha;
    float blend;
    float4 shape;
    float3 hit;
};

Cover cover(float2 pixel, float3 world, float lift) {
    Cover c = { false, 0, 0, 0, world };
    float3 to = world - view.eye.xyz;
    float d = length(to);
    if ((bayer(uint2(pixel)) ^ view.dither) >= handoverOf(view, d)) return c;
    float3 dir = to / d;
    float texels = 2 * float(terrain.map_texels);
    float texel = terrain.map_spacing / 2;
    float footprint = d / view.proj_px;
    c.blend = saturate(footprint / texel - 1);
    float level = max(log2(footprint / texel), 0) + 2 * c.blend;
    float cap = 4 * terrain.map_spacing * exp2(level);
    float reach = min(lift / max(-dir.y, 1e-3), cap);
    float step = reach / float(RELIEF_STEPS);
    float depth = 0;
    for (uint i = 0; i < RELIEF_STEPS; i++) {
        float t = (float(i) + 0.5) * step;
        float2 xz = world.xz + dir.xz * t;
        float4 s = canopy_shape.SampleLevel(canopy_sampler, mapUv(xz, texels), level);
        float top = s.r * 255 * HEIGHT_UNIT;
        float above = world.y + dir.y*t - heightAt(heights,terrain,xz);
        if (above < 0) break;
        if (above > top || s.g == 0) continue;
        if (!c.met) {
            c.shape = s;
            c.hit = world + dir * t;
        }
        c.met = true;
        depth += -log(max(1 - s.g, 1e-4)) / max(top, 1) * step;
    }
    c.alpha = 1 - exp(-depth);
    if (c.met && reach >= cap) {
        float env = canopy_shape.SampleLevel(canopy_sampler, mapUv(world.xz + dir.xz * reach, texels), level + 1).r * 255 * HEIGHT_UNIT;
        if (world.y + dir.y * reach - heightAt(heights,terrain,world.xz + dir.xz * reach) < env) c.alpha = 1;
    }
    return c;
}

bool blended(float2 pixel, Cover c) {
    return hash01(uint2(pixel), 12 + 16 * view.frame) < c.blend;
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    Cover c = cover(input.position.xy, input.world, input.lift);
    bool kept = blended(input.position.xy, c) ? c.alpha >= OPAQUE : hash01(uint2(input.position.xy), 11 + 16 * view.frame) < c.alpha;
    if (!c.met || !kept) discard;
    return CANOPY_ID;
}

[shader("fragment")]
Shaded fs_main(VsOut input) : SV_Target {
    Cover c = cover(input.position.xy, input.world, input.lift);
    if (!c.met) discard;
    float alpha = 1;
    if (blended(input.position.xy, c)) alpha = c.alpha >= OPAQUE ? 1 : c.alpha;
    else if (hash01(uint2(input.position.xy), 11 + 16 * view.frame) >= c.alpha) discard;
    float4 shape = c.shape;
    float texels = float(terrain.map_texels);
    float level = max(0, log2(length(input.world-view.eye.xyz) / (view.proj_px * terrain.map_spacing)));
    float4 look = canopy_look.SampleLevel(canopy_sampler, mapUv(c.hit.xz, texels), level);
    float3 l = sky.sun_direction.xyz;
    float step = terrain.map_spacing * 0.5 * exp2(level);
    float h = c.hit.y - heightAt(heights, terrain, c.hit.xz);
    float optical = 0;
    for (uint j = 1; j <= 7; ++j) {
        float4 neighbour = canopy_shape.SampleLevel(canopy_sampler, mapUv(c.hit.xz + l.xz * (j * step), 2 * texels), level);
        float rise = heightAt(heights, terrain, c.hit.xz + l.xz * (j * step)) - (c.hit.y - h);
        float top = neighbour.r * 255 * HEIGHT_UNIT;
        float inside = saturate((top + rise - h - l.y * (j * step)) / step + 0.5);
        optical -= log(max(1 - neighbour.g, 1e-4)) * inside * step / max(top, step);
    }
    float crown = 1;
    if (sky.sun_direction.w > 0) {
        float2 place = shape.ba * 2 - 1;
        float3 normal = normalize(float3(place.x, sqrt(saturate(1 - dot(place, place))) + 0.45, place.y));
        float side = smoothstep(0.15, 1.0, dot(normal, normalize(l + float3(0, 0.35, 0))));
        float around = canopy_shape.SampleLevel(canopy_sampler, mapUv(c.hit.xz, 2 * texels), level + 2).r * 255 * HEIGHT_UNIT;
        float open = smoothstep(0.30, 0.95, h / max(around, 1));
        crown = lerp(0.14, 0.68, side * (0.5 + 0.5 * open)) * lerp(0.22, 1.0, exp(-0.75 * optical));
    }
    uint2 p = uint2(input.position.xy);
    uint seed = p.x * 7919u + p.y * 104729u + view.frame;
    float3 leaf = float3(uint3(terrain.leaf, terrain.leaf >> 8, terrain.leaf >> 16) & 255) / 255.0;
    float stand = smoothstep(0.25, 0.75, 0.5 * valueNoise(c.hit.xz * 0.0062, 2048, 414) + 0.5 * valueNoise(c.hit.xz * 0.0021, 2048, 415));
    float3 tint = lerp(float3(1), CROWN_TINT * lerp(0.32, 1.30, stand), sky.ground_albedo.w);
    Far f = { c.hit, look.rgb * tint * leafTint(c.hit, look.a), leaf.z, float3(0.5 * (leaf.y - leaf.x), leaf.x, 0.5 * (leaf.y - leaf.x)), 0, float4(0, 0, 0, 1), seed, exp(-optical), crown };
    return shaded(shadeFar(f, view.eye.xyz), alpha);
}
