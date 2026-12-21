// The canopy: a world's forest past the hand-over, as a layer over the terrain (Bruneton and Neyret 2012, "Real-time
// Realistic Rendering and Lighting of Forests"). Patches of the terrain's quadtree beyond the hand-over, chosen with
// ranges of their own (`terrain` is the terrain's uniform with the canopy's morphs), each vertex lifted to the crown
// tops the world's canopy shape map holds. A pixel of it shows the ground through the crowns with the gap fraction
// (1 - cover)^(1 / cos), cover being what the crowns hide seen from above and cos the view ray's from the vertical
// (`cover`): near, kept or not by a hash that changes every frame, so temporal anti-aliasing resolves it to coverage;
// far, blended. Over the hand-over's band it keeps the pixels of the ordered dither the instances give up
// (`handoverOf`). Drawn like the terrain: in the visibility pass with fs_id, then in the forward pass with fs_main over
// the pixels it won and, blended, over those it left to what is behind, shaded as the voxel form's foliage
// (`shadeMoments`) from the moments, albedo and roughness the maps hold. Mirrored by src/render/canopy.zig.
import shared;
import heightfield;
import lighting;
import sky;

/// Metres of crown top above the ground per unit of a shape texel's red; `format.canopy_height_unit`.
static const float HEIGHT_UNIT = 0.25;

ConstantBuffer<View> view;
ConstantBuffer<Terrain> terrain;
StructuredBuffer<Patch> patches;
[format("r16ui")] Texture2D<uint> heights;
// The world's canopy maps (src/world/format.zig): at half the map spacing, crown top above the ground in HEIGHT_UNITs,
// cover, the normals' vertical share of their second moment and its trace; at the map spacing, albedo and roughness.
Texture2D<float4> canopy_shape;
SamplerState canopy_sampler; // trilinear, clamped to the edges
// Last but the sky's, because only fs_main reads it: the fs_id pipeline binds the ones above alone.
Texture2D<float4> canopy_look;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float lift : LIFT;
};

/// Steps a pixel's ray takes under the layer's surface looking for a crown at its own scale (`cover`).
static const uint RELIEF_STEPS = 6;
/// A blended pixel's alpha past which nothing behind would show in an 8-bit colour: drawn as opaque, with its id.
static const float OPAQUE = 254.0 / 255.0;

/// Into a canopy map of `texels` a side, its texel (i, k) at world (origin + (i, k) * size / texels).
float2 mapUv(float2 xz, float texels) {
    return (xz - terrain.origin) / (terrain.map_spacing * float(terrain.map_texels)) + 0.5 / texels;
}

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint n = terrain.grid + 1;
    float3 ground = patchVertex(heights, terrain, patches[iid], float2(float(vid % n), float(vid / n)), view.eye.xyz);
    // A level continuous in distance, so patches that share a vertex lift it the same: texels about two pixels wide,
    // as the grid's quads are. Its texels hold their area's highest crown, so the surface is an envelope `cover`
    // carves the crowns out of.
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

/// What the canopy is at a pixel: its shape where the pixel's ray first meets a crown, how much of the pixel the crowns
/// hide (1 where it is taken as opaque), and how much of the choice between showing a crown or what lies behind is
/// made by blending, not per pixel.
struct Cover {
    bool met;
    float alpha;
    float blend;
    float4 shape;
    float3 hit; // first occupied position, in world metres
};

/// The canopy at the pixel at `pixel` showing `world` on the layer's surface `lift` above the ground. The surface is the
/// envelope of the crowns at two pixels a texel; the ray goes on under it, against texels one pixel wide, through
/// crowns whose optical depth k = -ln(1 - cover) is spread evenly from their tops to the ground, until it reaches the
/// ground or goes a few texels, past which, still under the surface, it is taken as stopped. Looking down that is the
/// gap fraction (1 - cover)^(1 / cos); at grazing angles a lone crown or an outline against the sky lets through what
/// its width does. Nearer than a shape texel a pixel, a pixel shows a crown or the ground by a hash that changes every
/// frame, so the anti-aliasing resolves it; past two texels a pixel, where a gap is under a pixel and that choice
/// would only speckle and shimmer, the crown colour is laid over what is behind by `alpha` (the same model,
/// prefiltered), against texels four pixels wide, so a pixel's gaps are averaged into its cover rather than met or
/// missed; between the two, a hash picks one or the other.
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
    // The ground taken as level under the pixel.
    float reach = min(lift / max(-dir.y, 1e-3), cap);
    float step = reach / float(RELIEF_STEPS);
    float depth = 0;
    for (uint i = 0; i < RELIEF_STEPS; i++) {
        float t = (float(i) + 0.5) * step;
        float2 xz = world.xz + dir.xz * t;
        float4 s = canopy_shape.SampleLevel(canopy_sampler, mapUv(xz, texels), level);
        float top = s.r * 255 * HEIGHT_UNIT;
        // On a slope the ray can meet the hillside before reaching the next crown.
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
    // Stopped short of the ground still under the surface: what lies on is crowns the surface hides, and dropping
    // the pixel would show the ground under them.
    if (c.met && reach >= cap) {
        float env = canopy_shape.SampleLevel(canopy_sampler, mapUv(world.xz + dir.xz * reach, texels), level + 1).r * 255 * HEIGHT_UNIT;
        if (world.y + dir.y * reach - heightAt(heights,terrain,world.xz + dir.xz * reach) < env) c.alpha = 1;
    }
    return c;
}

/// Whether the pixel at `pixel` takes the blended choice of `c`, the same in both passes.
bool blended(float2 pixel, Cover c) {
    return hash01(uint2(pixel), 12 + 16 * view.frame) < c.blend;
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    Cover c = cover(input.position.xy, input.world, input.lift);
    // A blended pixel the crowns do not wholly hide is left to what lies behind, which fs_main draws over.
    bool kept = blended(input.position.xy, c) ? c.alpha >= OPAQUE : hash01(uint2(input.position.xy), 11 + 16 * view.frame) < c.alpha;
    if (!c.met || !kept) discard;
    return CANOPY_ID;
}

/// Drawn over the forward pass's terrain with blending, and over the sky: where the pixel is fs_id's, alpha is 1.
[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    Cover c = cover(input.position.xy, input.world, input.lift);
    if (!c.met) discard;
    float alpha = 1;
    if (blended(input.position.xy, c)) alpha = c.alpha >= OPAQUE ? 1 : c.alpha;
    else if (hash01(uint2(input.position.xy), 11 + 16 * view.frame) >= c.alpha) discard;
    float4 shape = c.shape;
    // Use the actual hit, including at grazing angles where the envelope
    // may start several crowns in front of the leaf that won the pixel.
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
    // The terrain proxy has no per-instance roots. Recover the lit rim
    // and shaded sides from the optical depth above the actual hit.
    float crown = 1;
    if (sky.sun_direction.w > 0) {
        // Estimate crown orientation from the same canopy height field as the silhouette.
        float2 uv = mapUv(c.hit.xz,2*texels);
        float2 dx = float2(exp2(level)/(2*texels),0);
        float2 dz = dx.yx;
        float left = canopy_shape.SampleLevel(canopy_sampler,uv-dx,level).r;
        float right = canopy_shape.SampleLevel(canopy_sampler,uv+dx,level).r;
        float back = canopy_shape.SampleLevel(canopy_sampler,uv-dz,level).r;
        float front = canopy_shape.SampleLevel(canopy_sampler,uv+dz,level).r;
        float2 tilt = float2(left-right,back-front)*(255*HEIGHT_UNIT);
        float3 normal = normalize(float3(tilt.x,2*step,tilt.y));
        float side = saturate(0.36+0.74*dot(normal,l));
        float shell = smoothstep(0.25,0.95,h/max(1,shape.r*255*HEIGHT_UNIT));
        crown = lerp(0.10,0.80,side*(0.48+0.52*shell))*lerp(0.22,1.0,exp(-0.75*optical));
        // The sprays within a crown, which the maps' texels are too coarse for.
        float spray = 0.6*valueNoise(c.hit.xz*0.33,4096,77) + 0.4*valueNoise(c.hit.xz*0.71,8192,78);
        crown *= lerp(lerp(0.40,1.66,smoothstep(0.2,0.8,spray)),1,smoothstep(1.2,3,level));
    }
    // Normals spread evenly about the vertical: the instances' turns about it average out over a texel.
    float tr = shape.a;
    float3 md = float3(0.5 * (1 - shape.b), shape.b, 0.5 * (1 - shape.b)) * tr;
    uint2 p = uint2(input.position.xy);
    uint seed = p.x * 7919u + p.y * 104729u + view.frame;
    return float4(shadeMoments(look.rgb * leafTint(c.hit, true), md, 0, look.a, seed, float4(0, 0, 0, 1), c.hit, view.eye.xyz, exp(-optical), crown), alpha);
}
