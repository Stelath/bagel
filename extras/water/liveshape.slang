import shared;
import live;

// fs_flow, fs_way and fs_nets read the first two alone, as WebGPU's automatic layouts need.
StructuredBuffer<LiveCell> cells;
ConstantBuffer<Live> live;
StructuredBuffer<float> bed;
Texture2D<float4> still;

float top(int2 c, float here) {
    uint i = liveAt(clamp(c, 0, int(live.side) - 1), live.side);
    return cells[i].h > LIVE_THIN ? cells[i].h + bed[i] : here;
}

float beside(int2 c, float level) {
    float2 sum = float2(level, 1) * 1e-3;
    for (int k = 0; k < 25; k++) {
        uint i = liveAt(clamp(c + int2(k % 5, k / 5) - 2, 0, int(live.side) - 1), live.side);
        if (cells[i].h > LIVE_THIN) sum += float2(cells[i].h + bed[i], 1);
    }
    return sum.x / sum.y;
}

float2 lean(int2 c) {
    LiveCell q = cells[liveAt(clamp(c, 0, int(live.side) - 1), live.side)];
    return liveLean(float2(q.qx, q.qz) / max(q.h, 0.01), q.h, live.cell);
}

static const int EDGE_REACH = 4;
static const float EDGE_WIDE = 1.6;
static const float EDGE = 0.01;

float edged(int2 c, float h) {
    float2 sum = 0;
    [loop] for (int k = -EDGE_REACH; k <= EDGE_REACH; k++) [loop] for (int i = -EDGE_REACH; i <= EDGE_REACH; i++) {
        uint n = liveAt(clamp(c + int2(i, k), 0, int(live.side) - 1), live.side);
        if (bed[n] < LIVE_POST) sum += exp(-float(i * i + k * k) / (2 * EDGE_WIDE * EDGE_WIDE)) * float2(cells[n].h, 1);
    }
    float about = sum.x / max(sum.y, 1e-6);
    return lerp(about - EDGE, h, smoothstep(EDGE, 6 * EDGE, about)) - 0.04 * (1 - smoothstep(0, 0.02 * EDGE, about));
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_shape(float4 position : SV_Position) : SV_Target {
    int2 c = int2(position.xy);
    uint i = liveAt(c, live.side);
    float h = cells[i].h;
    float here = bed[i] + (h < 0.3 ? edged(c, h) : h);
    float4 s = still.Load(int3(c, 0));
    float level = s.w > 0 ? s.x + live.level : live.map.z;
    if (bed[i] >= LIVE_POST) here = beside(c, level);
    float2 rise = 0;
    if (h > LIVE_THIN) {
        static const float SHARE[3] = { 0.25, 0.5, 0.25 };
        [unroll] for (int k = 0; k < 3; k++) {
            rise.x += SHARE[k] * (top(c + int2(1, k - 1), here) - top(c + int2(-1, k - 1), here));
            rise.y += SHARE[k] * (top(c + int2(k - 1, 1), here) - top(c + int2(k - 1, -1), here));
        }
        rise /= 2 * live.cell;
        if (s.w <= 0) {
            float2 dx = (lean(c + int2(1, 0)) - lean(c - int2(1, 0))) / (2 * live.cell);
            float2 dz = (lean(c + int2(0, 1)) - lean(c - int2(0, 1))) / (2 * live.cell);
            float area = max((1 + dx.x) * (1 + dz.y) - dx.y * dz.x, 0.3);
            rise = float2((1 + dz.y) * rise.x - dx.y * rise.y, (1 + dx.x) * rise.y - dz.x * rise.x) / area;
        }
    }
    return float4(clamp(here - level, -50, 50), rise, cells[i].foam);
}

[shader("fragment")]
float4 fs_flow(float4 position : SV_Position) : SV_Target {
    LiveCell c = cells[liveAt(int2(position.xy), live.side)];
    float2 u = float2(c.qx, c.qz) / max(c.h, 0.01);
    return float4(u, c.film, c.damp);
}

[shader("fragment")]
float4 fs_way(float4 position : SV_Position) : SV_Target {
    int2 at = int2(position.xy);
    LiveCell c = cells[liveAt(at, live.side)];
    return float4(live.lively == 2 ? lean(at) : c.way, c.air, c.curl);
}

[shader("fragment")]
float4 fs_nets(float4 position : SV_Position) : SV_Target {
    LiveCell c = cells[liveAt(int2(position.xy), live.side)];
    return float4(c.net_a, c.net_b);
}
