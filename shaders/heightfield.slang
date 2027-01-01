struct Terrain {
    float4 morph[8];
    float origin;
    float spacing;
    float scale;
    float offset;
    uint samples;
    uint grid;
    float map_spacing;
    uint map_texels;
    float low;
    float high;
    uint leaf;
    uint _pad0;
};

struct Patch {
    float2 origin;
    float size;
    uint level;
};

float sampleHeight(Texture2D<uint> heights, Terrain t, int2 i) {
    return t.offset + float(heights.Load(int3(i, 0))) * t.scale;
}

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

float3 normalAt(Texture2D<uint> heights, Terrain t, float2 xz, float step) {
    float s = max(step, t.spacing);
    float dx = heightAt(heights, t, xz + float2(s, 0)) - heightAt(heights, t, xz - float2(s, 0));
    float dz = heightAt(heights, t, xz + float2(0, s)) - heightAt(heights, t, xz - float2(0, s));
    return normalize(float3(-dx, 2 * s, -dz));
}

/// Strugar 2009, "Continuous Distance-Dependent Level of Detail for Rendering Heightmaps".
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

struct Sweep {
    float2 origin;
    float texel;
    uint n;
    float2 dir;
    float fall;
    uint lines;
    float base;
    float per_metre;
    uint _pad0, _pad1;
};
