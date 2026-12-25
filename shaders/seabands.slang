// The heights of the sea's shorter waves (src/render/sea.zig) over a tile, once a frame, for shaders/sea.slang to march
// its view rays through. The fine tile holds analytic slopes of two shorter bands.
import shared;
import seawaves;

ConstantBuffer<Sea> sea;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
#ifdef FINE
    float2 p = position.xy * (FINE_TILE / TILE_TEXELS);
    float4 slopes = 0;
    // Split each spectral sample between three directions at the same frequency. Snap to the
    // reciprocal lattice so phase agrees on opposite edges, including when the eye crosses a tile.
    [loop] for (uint i = TILED + 4 * BAND; i < WAVES; i++) {
        float4 w = sea.waves[i];
        float phase = w.w - dot(w.xy, sea.tile.xy);
        float2 sum = w.xy * sin(dot(w.xy, p) + phase);
        float angle = 0.25 + 0.45 * frac(float(i) * 0.618034);
        float2 across = float2(-w.y, w.x) * sin(angle);
        [unroll] for (int j = -1; j <= 1; j += 2) {
            float2 k = round((cos(angle) * w.xy + j * across) * (FINE_TILE / (2 * PI))) * (2 * PI / FINE_TILE);
            sum += k * sin(dot(k, p) + phase + float(i * i) * (j < 0 ? 1.17 : 2.31));
        }
        float2 slope = -w.z * rsqrt(3.0) * sum;
        if (i < TILED + 6 * BAND) slopes.xy += slope;
        else slopes.zw += slope;
    }
    return slopes;
#else
    float2 rest = position.xy * (TILE / TILE_TEXELS) - sea.tile.xy;
    float4 height = 0;
    [loop] for (uint i = 0; i < 4 * BAND; i++) {
        float4 w = sea.waves[TILED + i];
        height[i / BAND] += w.z * cos(dot(w.xy, rest) + w.w);
    }
    return height;
#endif
}
