// The heights of the sea's shorter waves (src/render/sea.zig) over a tile, once a frame, for shaders/sea.slang to march
// its view rays through: a band of them in each channel, longest in the first. With FINE, of
// the shortest waves over their smaller tile.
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
    static const float SIDE = FINE_TILE;
    static const uint FIRST = TILED + 4 * BAND;
#else
    static const float SIDE = TILE;
    static const uint FIRST = TILED;
#endif
    float2 rest = position.xy * (SIDE / TILE_TEXELS) - sea.tile.xy;
    float4 height = 0;
    [loop] for (uint i = 0; i < min(4 * BAND, WAVES - FIRST); i++) {
        float4 w = sea.waves[FIRST + i];
        height[i / BAND] += w.z * cos(dot(w.xy, rest) + w.w);
    }
    return height;
}
