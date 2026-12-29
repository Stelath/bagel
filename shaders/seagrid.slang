// The sea's grid (src/render/sea.zig), drawn into a depth of its own for shaders/sea.slang to shade a pixel at a time:
// far off its triangles are thinner than pixels. A polar grid around the eye, out to the horizon, lifted by the long waves.
import shared;
import seawaves;
import live;
import livelip;

ConstantBuffer<View> view;
ConstantBuffer<Sea> sea;
Texture2D<float4> shore_map; // shaders/sea.slang's
SamplerState shore_sampler; // linear, clamped to the edges
ConstantBuffer<Live> live;
Texture2D<float4> live_shape; // shaders/liveshape.slang's
Texture2D<float4> live_flow;
Texture2D<float4> live_way;

/// Whether the sea throws white water. It has a variant of its own, so that without it nothing changes, not by a last bit.
#ifdef THROWS
static const bool THROWN = true;
#else
static const bool THROWN = false;
#endif

struct Point {
    float4 position : SV_Position;
    float2 moved : TEXCOORD0; // metres along x and z from where the live water has it to where it is drawn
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
        // Interpolate the same limited shifts as the parcels, especially where the flow reverses.
        if (THROWN && live.lively == 2) moved = share * live_way.SampleLevel(shore_sampler, liveUv(live, xz), 0).rg;
        else moved = share * liveLean(live_flow.SampleLevel(shore_sampler, liveUv(live, xz), 0).rg, height - m.g, live.cell);
        Lip lip = lipAt<THROWN>(live, live_shape, live_way, shore_sampler, xz, -m.ba, m.g, spacing);
        height += share * lip.raised;
        moved += share * lip.moved;
    }
    // Its sides stay where they are, just out of view: a wave that leans would leave a gap there.
    float loose = sea.grid.w * (sea.mesh.z > 0 ? min(float(min(column, across * LOT - column)) / float(LOT), 1) : 1);
    Point o;
    float deep = height - m.g;
    float carried = carries(deep);
    // Under the land there is nothing to lift.
    for (uint i = 0; i < (deep > 0 ? LIFTING : 0); i++) {
        float4 w = sea.waves[i];
        float k = length(w.xy);
        if (spacing * k > 2.4) break; // the rest are shorter: `lifted` has them at 0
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
