// The terrain, drawn twice: in the visibility pass with fs_id, so its depth is there before the depth pyramid is
// built and hides what is behind hills, and in the forward pass after the resolve, where fs_main shades the pixels
// whose depth it equals, lit by the same code as everything else. One instanced draw of the patch grid: the CPU picks the patches (src/render/terrain.zig), the
// vertex shader places each grid vertex on the height field and morphs it between levels, the fragment shader
// takes the normal by central differences and the material from slope, height and the world's maps.
import shared;
import heightfield;
import lighting;

ConstantBuffer<View> view;
ConstantBuffer<Terrain> terrain;
StructuredBuffer<Patch> patches;
[format("r16ui")] Texture2D<uint> heights;
// Last but the sky's, because only fs_main reads them: the fs_id and fs_depth pipelines bind the ones above alone.
Texture2D<float4> ground_maps; // the world's maps the game names in `App.drawWorld`: grass, flowers, moisture, rock
SamplerState map_sampler;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint n = terrain.grid + 1;
    VsOut o;
    o.world = patchVertex(heights, terrain, patches[iid], float2(float(vid % n), float(vid / n)), view.eye.xyz);
    o.position = mul(view.view_proj, float4(o.world, 1.0));
    return o;
}

/// The ground's material at `position`, with unit `normal` and the maps' values there (each 0 to 1).
/// shortcut: flat colours, no textures; ground textures blend in here when they arrive.
Surface groundSurface(float3 position, float3 normal, float4 maps) {
    float grass = maps.r;
    float flowers = maps.g;
    float moisture = maps.b;
    float rock = maps.a;
    float steep = 1 - normal.y; // 0.1 at 25 degrees, 0.18 at 35, 0.29 at 45
    float height = saturate((position.y - terrain.low) / max(terrain.high - terrain.low, 1));
    // Linear albedos: leaf litter under the trees, meadow from dry to lush, flowers lightening it, grey rock.
    float3 litter = lerp(float3(0.085, 0.060, 0.035), float3(0.055, 0.050, 0.028), moisture);
    float3 meadow = lerp(float3(0.150, 0.150, 0.055), float3(0.060, 0.115, 0.028), saturate(moisture * 1.4 - height * 0.4));
    meadow = lerp(meadow, float3(0.24, 0.22, 0.13), flowers * 0.35);
    float3 base = lerp(litter, meadow, smoothstep(0.05, 0.45, grass));
    base *= lerp(1.0, 0.7, smoothstep(0.6, 0.95, moisture)); // wet ground by the water
    float3 stone = lerp(float3(0.17, 0.165, 0.15), float3(0.24, 0.23, 0.21), height);
    float bare = saturate(smoothstep(0.13, 0.26, steep) + smoothstep(0.35, 0.8, rock) * smoothstep(0.04, 0.12, steep));
    Surface s;
    s.position = position;
    s.normal = normal;
    s.base_color = lerp(base, stone, bare);
    s.metallic = 0;
    s.roughness = lerp(0.95, 0.8, bare);
    s.foliage = false;
    return s;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    // Differences over about a pixel's footprint, so distant ground does not sparkle.
    float footprint = length(input.world - view.eye.xyz) / view.proj_px;
    float3 n = normalAt(heights, terrain, input.world.xz, footprint);
    float2 uv = ((input.world.xz - terrain.origin) / terrain.map_spacing + 0.5) / float(terrain.map_texels);
    float4 maps = ground_maps.Sample(map_sampler, uv);
    return float4(shade(groundSurface(input.world, n, maps), view.eye.xyz), 1);
}

/// The visibility pass's: the terrain's id, so the resolve leaves its pixels to fs_main.
[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    return TERRAIN_ID;
}

/// The self-test's: the depth as its bits, into an `r32_uint` target.
[shader("fragment")]
uint fs_depth(VsOut input) : SV_Target {
    return asuint(input.position.z);
}
