// The live water (src/render/live.zig) as textures, for whatever draws water to read between its cells: fs_shape its
// shape, fs_flow what moves on it and what it leaves.
import shared;
import live;

// fs_flow reads the first alone, as WebGPU's automatic layouts need.
StructuredBuffer<LiveCell> cells; // shaders/livestep.slang's
ConstantBuffer<Live> live;
StructuredBuffer<float> bed;
Texture2D<float4> still;

/// The surface at `c`, or `here` where it is dry.
float top(int2 c, float here) {
    uint i = liveAt(clamp(c, 0, int(LIVE_SIDE) - 1));
    return cells[i].h > 0.004 ? cells[i].h + bed[i] : here;
}

/// Where the sea's water at `c` is drawn, from its cell.
float2 lean(int2 c) {
    LiveCell q = cells[liveAt(clamp(c, 0, int(LIVE_SIDE) - 1))];
    return liveLean(float2(q.qx, q.qz) / max(q.h, 0.01), q.h);
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// r metres the surface stands over the still water's, gb its rise per metre along x and z, a the share that is white.
[shader("fragment")]
float4 fs_shape(float4 position : SV_Position) : SV_Target {
    int2 c = int2(position.xy);
    uint i = liveAt(c);
    float h = cells[i].h;
    float here = bed[i] + h;
    float4 s = still.Load(int3(c, 0));
    float level = s.w > 0 ? s.x + live.level : live.map.z;
    float2 rise = 0;
    if (h > 0.004) {
        // Sobel's, which leaves no single cell's corner in a reflection.
        static const float SHARE[3] = { 0.25, 0.5, 0.25 };
        [unroll] for (int k = 0; k < 3; k++) {
            rise.x += SHARE[k] * (top(c + int2(1, k - 1), here) - top(c + int2(-1, k - 1), here));
            rise.y += SHARE[k] * (top(c + int2(k - 1, 1), here) - top(c + int2(k - 1, -1), here));
        }
        rise /= 2 * live.cell;
        if (s.w <= 0) {
            // The slope of the surface as it is drawn: over ground that its lean draws together or apart.
            float2 dx = (lean(c + int2(1, 0)) - lean(c - int2(1, 0))) / (2 * live.cell);
            float2 dz = (lean(c + int2(0, 1)) - lean(c - int2(0, 1))) / (2 * live.cell);
            float area = max((1 + dx.x) * (1 + dz.y) - dx.y * dz.x, 0.3);
            rise = float2((1 + dz.y) * rise.x - dx.y * rise.y, (1 + dx.x) * rise.y - dz.x * rise.x) / area;
        }
    }
    // Where it thins to a film it goes under the ground, which is then drawn wet.
    return float4(clamp(here - level - 0.05 * (1 - smoothstep(0.004, 0.02, h)), -50, 50), rise, cells[i].foam);
}

/// rg the water's speed along x and z, b the film on it or on the ground it has left, a how damp that ground is.
[shader("fragment")]
float4 fs_flow(float4 position : SV_Position) : SV_Target {
    LiveCell c = cells[liveAt(int2(position.xy))];
    float2 u = float2(c.qx, c.qz) / max(c.h, 0.01);
    return float4(u, c.film, c.damp);
}
