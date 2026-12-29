// The live water (src/render/live.zig) as textures, for whatever draws water to read between its cells: fs_shape its
// shape, fs_flow what moves on it and what it leaves, fs_way and fs_nets where what rides on it came from.
import shared;
import live;

// fs_flow, fs_way and fs_nets read the first two alone, as WebGPU's automatic layouts need.
StructuredBuffer<LiveCell> cells; // shaders/livestep.slang's
ConstantBuffer<Live> live;
StructuredBuffer<float> bed;
Texture2D<float4> still;

/// The surface at `c`, or `here` where it is dry.
float top(int2 c, float here) {
    uint i = liveAt(clamp(c, 0, int(live.side) - 1), live.side);
    return cells[i].h > LIVE_THIN ? cells[i].h + bed[i] : here;
}

/// The surface where a post stands: as it is about it.
float beside(int2 c, float level) {
    float2 sum = float2(level, 1) * 1e-3;
    for (int k = 0; k < 25; k++) {
        uint i = liveAt(clamp(c + int2(k % 5, k / 5) - 2, 0, int(live.side) - 1), live.side);
        if (cells[i].h > LIVE_THIN) sum += float2(cells[i].h + bed[i], 1);
    }
    return sum.x / sum.y;
}

/// Where the sea's water at `c` is drawn, from its cell.
float2 lean(int2 c) {
    LiveCell q = cells[liveAt(clamp(c, 0, int(live.side) - 1), live.side)];
    return liveLean(float2(q.qx, q.qz) / max(q.h, 0.01), q.h, live.cell);
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// r metres the surface stands over the still water's, gb its rise per metre along x and z, a the share that is white.
[shader("fragment")]
float4 fs_shape(float4 position : SV_Position) : SV_Target {
    int2 c = int2(position.xy);
    uint i = liveAt(c, live.side);
    float h = cells[i].h;
    float about = h, least = h, full = h;
    for (int k = 0; k < 9; k++) {
        uint n = liveAt(clamp(c + int2(k % 3, k / 3) - 1, 0, int(live.side) - 1), live.side);
        about = max(about, cells[n].h);
        if (bed[n] < LIVE_POST) least = min(least, cells[n].h);
        if (cells[n].h > LIVE_THIN) full = max(full, cells[n].h + bed[n] - bed[i]);
    }
    // A front fills one cell after another. By their depths alone its edge would leap nearly all of a cell as the first water came in, and then
    // wait: it goes on evenly by how full they are, of what fills them level with the water behind.
    float front = 1 - smoothstep(0, 0.5, least / max(h, LIVE_THIN));
    float here = bed[i] + drawnDepth(h, about) - front * (full - h);
    float4 s = still.Load(int3(c, 0));
    float level = s.w > 0 ? s.x + live.level : live.map.z;
    if (bed[i] >= LIVE_POST) here = beside(c, level);
    float2 rise = 0;
    if (h > LIVE_THIN) {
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
    return float4(clamp(here - level, -50, 50), rise, cells[i].foam);
}

/// rg the water's speed along x and z, b the film on it or on the ground it has left, a how damp that ground is.
[shader("fragment")]
float4 fs_flow(float4 position : SV_Position) : SV_Target {
    LiveCell c = cells[liveAt(int2(position.xy), live.side)];
    float2 u = float2(c.qx, c.qz) / max(c.h, 0.01);
    return float4(u, c.film, c.damp);
}

/// rg the grid's lean for white water, otherwise `LiveCell.way`. b its air, a its curl.
[shader("fragment")]
float4 fs_way(float4 position : SV_Position) : SV_Target {
    int2 at = int2(position.xy);
    LiveCell c = cells[liveAt(at, live.side)];
    return float4(live.lively == 2 ? lean(at) : c.way, c.air, c.curl);
}

/// rg `LiveCell.net_a`, ba its `net_b`.
[shader("fragment")]
float4 fs_nets(float4 position : SV_Position) : SV_Target {
    LiveCell c = cells[liveAt(int2(position.xy), live.side)];
    return float4(c.net_a, c.net_b);
}
