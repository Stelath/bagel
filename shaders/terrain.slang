// The terrain, drawn twice: in the visibility pass with fs_id, so its depth is there before the depth pyramid is
// built and hides what is behind hills, and in the forward pass after the resolve, where fs_main shades the pixels
// whose depth it equals, lit by the same code as everything else. One instanced draw of the patch grid: the CPU picks the patches (src/render/terrain.zig), the
// vertex shader places each grid vertex on the height field and morphs it between levels, the fragment shader
// takes the normal by central differences and the material from the game's ground layers: texture sets tiled in
// world space, blended by the weights the world's maps give them (src/render/terrain.zig).
import shared;
import heightfield;
import lighting;
import sky;

/// Mirrored by `terrain.max_layers`.
static const uint MAX_LAYERS = 8;
/// Most layers one pixel blends: the ones that weigh most there.
static const uint BLEND_LAYERS = 3;

/// Mirrored by `terrain.GroundUniform` in src/render/terrain.zig.
struct Ground {
    float4 mean[MAX_LAYERS]; // rgb: the layer's mean base colour, linear; a: its mean height
    float4 tiling[MAX_LAYERS]; // x: repeats per metre; y: mean roughness
    uint layers;
    uint _pad0, _pad1, _pad2;
};

ConstantBuffer<View> view;
ConstantBuffer<Terrain> terrain;
StructuredBuffer<Patch> patches;
[format("r16ui")] Texture2D<uint> heights;
// Last but the sky's, because only fs_main and fs_ground read them: the fs_id and fs_depth pipelines bind the ones above alone.
ConstantBuffer<Ground> ground;
Texture2DArray<float4> ground_weights; // on the world's map grid; array layer k holds layers 4k to 4k + 3
Texture2DArray<float4> ground_color; // a layer per ground layer: sRGB base colour, height in alpha
Texture2DArray<float4> ground_normal; // tangent-space x and y, green up the image
Texture2DArray<float4> ground_roughness; // roughness in green
SamplerState ground_sampler; // trilinear, repeating, anisotropic

/// The second, larger repeat of each layer: this many times the first, and turned, so the two never line up.
static const float SECOND_REPEAT = 4.37;
static const float2 SECOND_TURN = float2(0.825336, 0.564642); // cos and sin of 0.6
/// A repeat is drawn in full while it spans more than FADE_FROM pixels and is gone below FADE_TO: the first gives
/// way to the second, the second to the layer's mean, so far ground keeps its colour and shows no pattern.
static const float FADE_FROM = 128;
static const float FADE_TO = 24;
/// Height blending (Mishkinis 2013, "Advanced Terrain Texture Splatting"): how far below the highest layer's
/// height plus weight another layer still shows, in units of a layer's height range.
static const float BLEND_DEPTH = 0.2;
/// Steep ground: each of the two projections weighs its axis's share of the normal past the smallest, to this power.
static const float PROJECTION_SHARPNESS = 6;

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

/// How far a repeat spanning `pixels` has faded: 0 drawn in full, 1 gone.
float fade(float pixels) {
    float t = saturate((log2(FADE_FROM) - log2(pixels)) / (log2(FADE_FROM) - log2(FADE_TO)));
    return t * t * (3 - 2 * t);
}

/// `xy` of a tangent-space normal map on a surface of unit `normal`, whose texture's x runs along `u` in world space.
float3 mapNormal(float2 xy, float3 normal, float3 u) {
    float3 t = normalize(u - normal * dot(u, normal));
    return t * xy.x + cross(normal, t) * xy.y + normal * sqrt(saturate(1 - dot(xy, xy)));
}

/// One of the two planes the ground is projected from: texture x runs along `u`, up the image along `up`.
struct Projection {
    float3 u;
    float3 up;
    float weight;
};

/// The projection along world axis `axis` for a surface of unit `normal`; up the image is north on level
/// ground and up on steep ground, and neither side is mirrored.
Projection axisProjection(uint axis, float3 normal, float weight) {
    Projection p;
    p.weight = weight;
    float s = normal[axis] < 0 ? -1.0 : 1.0;
    p.u = axis == 0 ? float3(0, 0, -s) : (axis == 1 ? float3(1, 0, 0) : float3(s, 0, 0));
    p.up = axis == 1 ? float3(0, 0, -1) : float3(0, 1, 0);
    return p;
}

/// The ground's material at `position`, with the height field's unit `normal` there and the screen derivatives
/// of the position, `p_dx` and `p_dy`, which pick every mip level.
Surface groundSurface(float3 position, float3 normal, float3 p_dx, float3 p_dy) {
    // Weights at the map texels' centres, as the world's maps put them. shortcut: the uv is clamped in level 0's
    // texels, so past the outermost row of texels coarser levels blend a little of the far edge in; nothing is drawn there.
    float texels = float(terrain.map_texels);
    float scale = 1 / (terrain.map_spacing * texels);
    float2 map = clamp((position.xz - terrain.origin) * scale + 0.5 / texels, 0.5 / texels, 1 - 0.5 / texels);
    float4 w0 = ground_weights.SampleGrad(ground_sampler, float3(map, 0), p_dx.xz * scale, p_dy.xz * scale);
    float4 w1 = ground.layers > 4 ? ground_weights.SampleGrad(ground_sampler, float3(map, 1), p_dx.xz * scale, p_dy.xz * scale) : 0;

    // The BLEND_LAYERS that weigh most, less the weight of the next, so a layer enters and leaves the blend at
    // zero: no seam where the order changes, and the same blend whatever order the layers are given in.
    float top[BLEND_LAYERS + 1];
    uint ids[BLEND_LAYERS + 1];
    [unroll] for (uint k = 0; k <= BLEND_LAYERS; k++) {
        top[k] = 0;
        ids[k] = 0;
    }
    [unroll] for (uint i = 0; i < MAX_LAYERS; i++) {
        float w = i < ground.layers ? (i < 4 ? w0[i] : w1[i - 4]) : 0;
        uint id = i;
        [unroll] for (uint k = 0; k <= BLEND_LAYERS; k++) {
            if (w > top[k]) {
                float tw = top[k];
                uint ti = ids[k];
                top[k] = w;
                ids[k] = id;
                w = tw;
                id = ti;
            }
        }
    }
    if (top[0] <= 0) top[0] = 1; // no weight anywhere: the first layer

    // The projections: from above, and from the side where the ground is steep, so crags do not stretch it.
    float3 a = abs(normal);
    uint minor = a.x <= a.y && a.x <= a.z ? 0 : (a.z <= a.y ? 2 : 1);
    uint axes[2] = { minor == 1 ? 0 : 1, minor == 2 ? 0 : 2 };
    float pw0 = pow(max(a[axes[0]] - a[minor], 0), PROJECTION_SHARPNESS);
    float pw1 = pow(max(a[axes[1]] - a[minor], 0), PROJECTION_SHARPNESS);
    float psum = max(pw0 + pw1, 1e-12);
    Projection proj[2] = { axisProjection(axes[0], normal, pw0 / psum), axisProjection(axes[1], normal, pw1 / psum) };
    [unroll] for (uint p = 0; p < 2; p++) if (proj[p].weight < 0.01) proj[p].weight = 0;
    psum = proj[0].weight + proj[1].weight;
    proj[0].weight /= psum;
    proj[1].weight /= psum;

    // Each blended layer's colour and height, from its two repeats and its mean, by how many pixels each repeat spans.
    float footprint = sqrt(length(p_dx) * length(p_dy));
    float weights[BLEND_LAYERS];
    float4 colours[BLEND_LAYERS];
    float fades[BLEND_LAYERS][2];
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        uint id = ids[j];
        weights[j] = top[j] - top[BLEND_LAYERS];
        float r = ground.tiling[id].x;
        float near = fade(1 / (r * footprint));
        float far = fade(SECOND_REPEAT / (r * footprint));
        fades[j][0] = near;
        fades[j][1] = far;
        float4 first = 0;
        float4 second = 0;
        if (weights[j] > 0) {
            [unroll] for (uint p = 0; p < 2; p++) {
                Projection pr = proj[p];
                if (pr.weight <= 0) continue;
                float2 uv = float2(dot(position, pr.u), -dot(position, pr.up)) * r;
                float2 dx = float2(dot(p_dx, pr.u), -dot(p_dx, pr.up)) * r;
                float2 dy = float2(dot(p_dy, pr.u), -dot(p_dy, pr.up)) * r;
                if (near < 1) first += pr.weight * ground_color.SampleGrad(ground_sampler, float3(uv, id), dx, dy);
                if (near > 0 && far < 1) {
                    float2x2 turn = float2x2(SECOND_TURN.x, -SECOND_TURN.y, SECOND_TURN.y, SECOND_TURN.x) * (1 / SECOND_REPEAT);
                    second += pr.weight * ground_color.SampleGrad(ground_sampler, float3(mul(turn, uv), id), mul(turn, dx), mul(turn, dy));
                }
            }
        }
        colours[j] = lerp(lerp(first, second, near), ground.mean[id], far);
    }

    // Height blending, so stones stand out of litter instead of fading into it; far away the plain weights,
    // which keep the hills in the colours the maps give them.
    float best = -1e30;
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) if (weights[j] > 0) best = max(best, colours[j].a + weights[j]);
    float sum = 0;
    float plain = 0;
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) plain += weights[j];
    float blend[BLEND_LAYERS];
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        float sharp = weights[j] > 0 ? max(colours[j].a + weights[j] - best + BLEND_DEPTH, 0) : 0;
        blend[j] = sharp;
        sum += sharp;
    }
    float total = 0;
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        blend[j] = lerp(blend[j] / sum, weights[j] / plain, fades[j][1]);
        total += blend[j];
    }

    // Normals and roughness of the layers that show, faded to the height field's normal and the mean roughness.
    float3 base = 0;
    float3 n = 0;
    float roughness = 0;
    float height = 0; // trial: the blended layers' texture height, where water gathers first
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        float b = blend[j] / total;
        if (b <= 0) continue;
        uint id = ids[j];
        float r = ground.tiling[id].x;
        float near = fades[j][0];
        float far = fades[j][1];
        float3 first = 0;
        float3 second = 0;
        float rough = 0;
        [unroll] for (uint p = 0; p < 2; p++) {
            Projection pr = proj[p];
            if (pr.weight <= 0) continue;
            float2 uv = float2(dot(position, pr.u), -dot(position, pr.up)) * r;
            float2 dx = float2(dot(p_dx, pr.u), -dot(p_dx, pr.up)) * r;
            float2 dy = float2(dot(p_dy, pr.u), -dot(p_dy, pr.up)) * r;
            if (near < 1) {
                first += pr.weight * mapNormal(ground_normal.SampleGrad(ground_sampler, float3(uv, id), dx, dy).xy * 2 - 1, normal, pr.u);
                rough += pr.weight * ground_roughness.SampleGrad(ground_sampler, float3(uv, id), dx, dy).g;
            }
            if (near > 0 && far < 1) {
                float2x2 turn = float2x2(SECOND_TURN.x, -SECOND_TURN.y, SECOND_TURN.y, SECOND_TURN.x) * (1 / SECOND_REPEAT);
                // The turned texture's x, in world space.
                float3 u = SECOND_TURN.x * pr.u + SECOND_TURN.y * pr.up;
                second += pr.weight * mapNormal(ground_normal.SampleGrad(ground_sampler, float3(mul(turn, uv), id), mul(turn, dx), mul(turn, dy)).xy * 2 - 1, normal, u);
            }
        }
        float3 layer = lerp(lerp(first, second, near), normal, far);
        base += b * colours[j].rgb;
        n += b * layer;
        roughness += b * lerp(rough, ground.tiling[id].y, near);
        height += b * colours[j].a;
    }
    // Trial: puddles (Lagarde 2013, "Water drop 3a"): with the ground wet past a third, water fills its texture's low
    // parts on level ground, flat and glossy; darker, as water over soil is.
    // Trial: the ground's own wetness: soil, litter and grass darken (porous, Lagarde's 0.2 at most for bare soil;
    // less here, since grass and litter are much of the ground) and barely gloss; shading's rule is not applied again.
    float wet = sky.cloud.w;
    // Second look: darker (0.45) and barely glossier (0.75): with no occlusion of the sky's specular, any gloss reads
    // as a grey sheen under overcast; puddles only past 0.8, a few, since they reflect the sky's irradiance, not the sky.
    base *= lerp(1.0, 0.45, wet);
    roughness = lerp(roughness, min(roughness, 0.75), wet);
    if (wet > 0.8) {
        float level = (wet - 0.8) * 1.5;
        float puddle = saturate((level - height) * 12) * smoothstep(0.97, 0.995, normal.y);
        n = lerp(n, normal, puddle);
        roughness = lerp(roughness, 0.03, puddle);
        base *= lerp(1.0, 0.55, puddle);
    }

    Surface s;
    s.position = position;
    s.normal = normalize(n);
    s.base_color = base;
    s.metallic = 0;
    s.roughness = clamp(roughness, MIN_ROUGHNESS, 1);
    s.foliage = false;
    s.geo = normal;
    s.rest = position;
    s.wet = 0;
    return s;
}

/// The ground's surface at the pixel at `pixel` (SV_Position) showing `world`. The screen derivatives of the
/// position come from the view ray across the plane of the height field's normal, not from the rasterised
/// triangles, whose slopes differ from patch to patch and across every triangle edge, so mip levels do not jump there.
Surface groundAt(float2 pixel, float3 world) {
    // Differences over about a pixel's footprint, so distant ground does not sparkle.
    float distance = length(world - view.eye.xyz);
    float3 n = normalAt(heights, terrain, world.xz, distance / view.proj_px);
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    float3 q = view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz;
    float nq = dot(n, q);
    nq = (nq < 0 ? -1.0 : 1.0) * max(abs(nq), 1e-4);
    float depth = dot(world - view.eye.xyz, view.ray_z.xyz);
    float3 p_dx = (2 * depth / view.size.x) * (view.ray_x.xyz - q * (dot(n, view.ray_x.xyz) / nq));
    float3 p_dy = (-2 * depth / view.size.y) * (view.ray_y.xyz - q * (dot(n, view.ray_y.xyz) / nq));
    return groundSurface(world, n, p_dx, p_dy);
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    return float4(shade(groundAt(input.position.xy, input.world), view.eye.xyz), 1);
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

/// The self-test's: the ground's base colour, unlit, and its roughness times how far its normal faces up.
[shader("fragment")]
float4 fs_ground(VsOut input) : SV_Target {
    Surface s = groundAt(input.position.xy, input.world);
    return float4(s.base_color, s.roughness * s.normal.y);
}
