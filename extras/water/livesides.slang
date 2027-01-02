import shared;
import seawaves;
import live;

ConstantBuffer<Live> live;
StructuredBuffer<float> bed;
Texture2D<float4> still;
Texture2D<float4> shore_map;
SamplerState shore_sampler;
RWStructuredBuffer<LiveCell> to;
StructuredBuffer<LiveCell> from;

static const float DRAWN = 0.15;

LiveCell around(int2 c, float z, float t) {
    LiveCell o = { 0, 0, 0, 0, 0, 0, 0, 0, float2(0), float2(0), float2(0) };
    float4 s = still.Load(int3(c, 0));
    if (s.w > 0) {
        o.h = max(s.x + live.level - z, 0);
        o.qx = s.y * o.h;
        o.qz = s.z * o.h;
        o.film = o.h > 0 ? 1 : 0;
        o.damp = o.film;
        return o;
    }
    float2 xz = live.corner + (float2(c) + 0.5) * live.cell;
    float depth = live.map.z - z;
    if (depth < -max(1.5 * live.tide, 4 * live.shore.w) - 0.1) return o;
    float4 m = shore_map.SampleLevel(shore_sampler, (xz - live.map.x) * live.map.y, 0);
    float4 shore = float4(t, live.shore.yzw);
    ShoreWave w = shoreWave(shore, xz, m.r, depth);
    o.h = max(depth + w.height, 0);
    float2 q = -m.ba * (w.height * sqrt(9.81 * clamp(depth, 0.02, LIVE_DEEPEST)));
    o.qx = q.x;
    o.qz = q.y;
    o.foam = w.foam;
    o.film = o.h > 0 ? 1 : exp(-runUp(shore, xz, -depth).y / LIVE_DRAIN);
    o.damp = o.h > 0 ? 1 : dampAt(live.tide, xz, -depth);
    return o;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_sides(uint3 id : SV_DispatchThreadID) {
    uint sides = live.side / 32;
    uint band = id.x / (sides * live.side);
    int along = int(id.x % live.side);
    int deep = int(id.x / live.side % sides);
    int last = int(live.side) - 1;
    int2 c = band == 0 ? int2(along, deep) : band == 1 ? int2(along, last - deep) : band == 2 ? int2(deep, along) : int2(last - deep, along);
    if (band >= 2 && min(along, last - along) < int(sides)) return;
    int2 inside = min(c, last - c);
    float side = 1 - float(min(inside.x, inside.y)) / float(sides);
    float k = DRAWN * side * side;
    uint i = liveAt(c, live.side);
    LiveCell o = to[i];
    LiveCell a = around(c, bed[i], live.shore.x + to[live.cells].h * live.step);
    o.h = lerp(o.h, a.h, k);
    o.qx = lerp(o.qx, a.qx, k);
    o.qz = lerp(o.qz, a.qz, k);
    o.foam = lerp(o.foam, a.foam, k);
    o.air = lerp(o.air, 0, k);
    to[i] = o;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_move(uint3 id : SV_DispatchThreadID) {
    int2 c = int2(int(id.x % live.side), int(id.x / live.side));
    int2 old = c + live.shift;
    if (live.fresh != 0 || any(old < 0) || any(old >= int(live.side))) to[id.x] = around(c, bed[id.x], live.shore.x);
    else to[id.x] = from[liveAt(old, live.side)];
    if (id.x == 0) {
        LiveCell none = { 0, 0, 0, 0, 0, 0, 0, 0, float2(0), float2(0), float2(0) };
        to[live.cells] = none;
    }
}
