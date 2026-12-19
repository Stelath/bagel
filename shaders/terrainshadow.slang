// The terrain's shadow, as a grid of heights a point must reach to see the sun (src/render/shadow.zig). cs_sweep
// walks every line of the grid down the sun's rays, a thread a line stepping a texel along the major axis, and
// carries the height of the ray that grazes the highest ground behind it, falling by the sun's slope each step
// (after Timonen and Westerholm 2010, "Scalable Height Field Self-Shadowing"). shadowlayer.slang then writes the
// heights into the shadow maps' terrain layer.
import shared;
import heightfield;

ConstantBuffer<Sweep> sweep;
RWStructuredBuffer<float> shade_heights; // row by row, z down the rows
ConstantBuffer<Terrain> terrain;
[format("r16ui")] Texture2D<uint> heights;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_sweep(uint3 id : SV_DispatchThreadID) {
    if (id.x >= sweep.lines) return;
    int n = int(sweep.n);
    bool x_major = abs(sweep.dir.x) >= abs(sweep.dir.y);
    // One texel along the major axis, and what the minor axis moves with it.
    float2 d = sweep.dir / (x_major ? abs(sweep.dir.x) : abs(sweep.dir.y));
    float slope = x_major ? d.y : d.x;
    // Lines start on the edge the rays come in at, one a texel apart across the minor axis, so every texel is met
    // once; those starting off the grid enter it further on.
    float minor = float(id.x) - (slope > 0 ? float(n) * slope : 0);
    bool forward = (x_major ? d.x : d.y) > 0;
    float fall = length(d) * sweep.texel * sweep.fall;
    float h = -1e9;
    for (int i = 0; i < n; i++, minor += slope) {
        h -= fall;
        int m = int(floor(minor + 0.5));
        if (m < 0 || m >= n) continue;
        int major = forward ? i : n - 1 - i;
        int2 t = x_major ? int2(major, m) : int2(m, major);
        shade_heights[t.y * n + t.x] = h;
        h = max(h, heightAt(heights, terrain, sweep.origin + (float2(t) + 0.5) * sweep.texel));
    }
}
