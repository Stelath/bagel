import shared;
import seawaves;
import live;
import livelip;

ConstantBuffer<View> view;
ConstantBuffer<Sea> sea;
Texture2D<float4> shore_map;
SamplerState shore_sampler;
ConstantBuffer<Live> live;
Texture2D<float4> live_shape;
Texture2D<float4> live_flow;
Texture2D<float4> live_way;

#ifdef THROWS
static const bool THROWN = true;
#else
static const bool THROWN = false;
#endif

struct Point {
    float4 position : SV_Position;
    float2 moved : TEXCOORD0;
};

[shader("vertex")]
Point vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint across = uint(sea.mesh.y);
    uint column = iid % across * LOT + vid % (LOT + 1);
    float angle = sea.grid.x + sea.grid.y * float(column);
    float r = ringRadius(sea, iid / across * LOT + vid / (LOT + 1));
    float spacing = gridSpacing(sea, r);
    float2 rest = r * float2(cos(angle), sin(angle));
    float2 xz = view.eye.xz + rest;
    float4 m = shore_map.SampleLevel(shore_sampler, mapUv(sea, xz), 0);
    float share = liveShare(live, xz);
    float height = shoreWave(sea.shore, xz, m.r, -m.g).height;
    float2 moved = 0;
    if (share > 0) {
        height = lerp(height, live_shape.SampleLevel(shore_sampler, liveUv(live, xz), 0).r, share);
        if (THROWN && live.lively == 2) moved = share * live_way.SampleLevel(shore_sampler, liveUv(live, xz), 0).rg;
        else moved = share * liveLean(live_flow.SampleLevel(shore_sampler, liveUv(live, xz), 0).rg, height - m.g, live.cell);
        Lip lip = lipAt<THROWN>(live, live_shape, live_way, shore_sampler, xz, -m.ba, m.g, spacing);
        height += share * lip.raised;
        moved += share * lip.moved;
    }
    float loose = sea.grid.w * (sea.mesh.z > 0 ? min(float(min(column, across * LOT - column)) / float(LOT), 1) : 1);
    Point o;
    float deep = height - m.g;
    float carried = carries(deep);
    for (uint i = 0; i < (deep > 0 ? LIFTING : 0); i++) {
        float4 w = sea.waves[i];
        float k = length(w.xy);
        if (spacing * k > 2.4) break;
        float a = carried * w.z * shallow(k, deep) * lifted(k, spacing);
        float phase = dot(w.xy, rest) + w.w;
        height += a * cos(phase);
        moved -= w.xy / k * a * sin(phase);
    }
    moved *= loose;
    o.moved = moved;
    height *= sea.grid.w;
    float3 offset = float3(rest.x + moved.x, sea.map.z - view.eye.y + height - r * r / (2 * sea.map.w), rest.y + moved.y);
    o.position = projectRelative(view, offset);
    return o;
}

[shader("fragment")]
float4 fs_main(Point v) : SV_Target {
    return float4(v.moved, 0, 1);
}
