// The terrain's height field, shared by shaders/terrain.slang and the self-test's shaders/heightprobe.slang.
// No globals of its own, so importing it adds no bindings. Heights are the world's stored 16-bit samples, read
// with Load and interpolated by hand in the arithmetic of `Ground.height` (src/world/format.zig), so the GPU
// and the CPU agree on the ground. Mirrored on the CPU by src/render/terrain.zig.

/// Mirrored by `terrain.Uniform` in src/render/terrain.zig.
struct Terrain {
    float4 morph[8]; // level L: x where morphing starts, y 1 / (where it ends - x), 0 for a level that never morphs
    float origin; // world x and z of height sample (0, 0) and of map texel (0, 0)
    float spacing; // metres between height samples
    float scale; // metres per stored unit
    float offset; // metres at stored 0
    uint samples; // height samples per side
    uint grid; // quads per patch side
    float map_spacing; // metres between map texels
    uint map_texels; // map texels per side
    float low; // lowest and highest ground in the world, metres
    float high;
    uint leaf; // the canopy's leaves (src/render/canopy.zig's `Leaves.mean`)
    uint _pad0;
};

/// One patch of the quadtree: an instance of the grid of `Terrain.grid` quads a side.
struct Patch {
    float2 origin; // world x and z of grid vertex (0, 0)
    float size; // metres a side
    uint level; // 0 for 2 m quads, doubling with each level
};

float sampleHeight(Texture2D<uint> heights, Terrain t, int2 i) {
    return t.offset + float(heights.Load(int3(i, 0))) * t.scale;
}

/// Bilinear height at world (x, z), clamped to the samples at the edges, as `Ground.height`.
float heightAt(Texture2D<uint> heights, Terrain t, float2 xz) {
    float last = float(t.samples - 1);
    float2 f = clamp((xz - t.origin) / t.spacing, 0.0, last);
    int2 i = min(int2(f), int2(int(t.samples) - 2));
    float2 frac = f - float2(i);
    float a = sampleHeight(heights, t, i);
    float b = sampleHeight(heights, t, i + int2(1, 0));
    float c = sampleHeight(heights, t, i + int2(0, 1));
    float d = sampleHeight(heights, t, i + int2(1, 1));
    float top = a + (b - a) * frac.x;
    float bottom = c + (d - c) * frac.x;
    return top + (bottom - top) * frac.y;
}

/// Unit normal by central differences of the height field, `step` metres either side; at least one sample
/// spacing, wider to average away detail smaller than a pixel.
float3 normalAt(Texture2D<uint> heights, Terrain t, float2 xz, float step) {
    float s = max(step, t.spacing);
    float dx = heightAt(heights, t, xz + float2(s, 0)) - heightAt(heights, t, xz - float2(s, 0));
    float dz = heightAt(heights, t, xz + float2(0, s)) - heightAt(heights, t, xz - float2(0, s));
    return normalize(float3(-dx, 2 * s, -dz));
}

/// Grid vertex `g` of `p` in world space. As its distance from `eye` nears the end of the patch's range, each odd
/// vertex slides onto its even neighbour, so the patch becomes the next level's grid by the time that level takes
/// over and nothing cracks or pops (Strugar 2009, "Continuous Distance-Dependent Level of Detail for Rendering
/// Heightmaps"). `Terrain.vertex` in src/render/terrain.zig is the same arithmetic.
float3 patchVertex(Texture2D<uint> heights, Terrain t, Patch p, float2 g, float3 eye) {
    float quad = p.size / float(t.grid);
    float2 xz = p.origin + g * quad;
    float h = heightAt(heights, t, xz);
    float d = length(float3(xz.x, h, xz.y) - eye);
    float4 m = t.morph[p.level];
    float k = saturate((d - m.x) * m.y);
    float2 odd = g - 2 * floor(g * 0.5);
    if (k > 0 && any(odd != 0)) {
        xz -= odd * quad * k;
        h = heightAt(heights, t, xz);
    }
    return float3(xz.x, h, xz.y);
}

/// The terrain's shadow heights' grid (terrainshadow.slang, shadowlayer.slang); mirrored by `shadow.Sweep`.
struct Sweep {
    float2 origin; // world x and z of texel (0, 0)'s corner
    float texel; // metres
    uint n; // texels a side
    float2 dir; // the sun's rays across the ground, unit
    float fall; // metres the rays fall per metre across
    uint lines;
    float base; // the height at depth 0
    float per_metre; // depth per metre of height
    uint _pad0, _pad1;
};
