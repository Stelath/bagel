// Wind drives the top of loose ground along (src/render/pack.zig): in streaks that run with its gusts, off crests before
// hollows, and off what lies loose before what has settled.
// shortcut: what it lifts is not taken off the ground, some 0.1 mm a minute; do so once a storm must bare a ridge.
import shared;
import grain;
import pack;
import flow;

ConstantBuffer<Pack> pack;
ConstantBuffer<Flight> flight;
Texture2D<float> heights;
Texture2D<float4> shape;
Texture2D<float4> farther;
RWStructuredBuffer<Grain> births;
RWStructuredBuffer<Atomic<uint>> tally;

/// Metres a second, some metres up, from which loose matter and settled matter go.
static const float STIRS = 4.5;
static const float TEARS = 7;
/// Metres it reaches round the middle of the square.
static const float REACH = 9.5;

float surfaceAt(float2 xz) { return laidAt(heights, pack, xz).x + lieAt(shape, farther, pack, xz).height; }

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    float blows = length(flight.wind.xyz);
    uint seed = id.x * 7919u ^ pack.frame * 104729u;
    random(seed);
    float2 middle = (float2(pack.corner) + 0.5 * float(PACK_TILES)) * float(PACK_TILE) * PACK_CELL;
    float a = 2 * PI * random(seed);
    float2 xz = middle + REACH * pow(random(seed), 0.8) * float2(cos(a), sin(a));
    if (any(xz < pack.ground.xy) || any(xz > pack.ground.xy + (float2(pack.size) - 1) * pack.ground.z)) return;
    float2 way = flight.wind.xz / max(blows, 1e-3);
    float2 run = float2(dot(xz, way) - 0.7 * blows * flight.time, dot(xz, float2(-way.y, way.x)));
    float gust = 0.6 + 0.5 * valueNoise(run * float2(0.25, 0.5) + 500, 4096, 101) + 0.5 * valueNoise(run * float2(0.8, 5) + 500, 4096, 102);
    Lie l = lieAt(shape, farther, pack, xz);
    float y = laidAt(heights, pack, xz).x + l.height;
    float stands = clamp((y - 0.5 * (surfaceAt(xz + 0.5 * way) + surfaceAt(xz - 0.5 * way))) / 0.05, -1, 3);
    float over = blows * gust / lerp(TEARS, STIRS, smoothstep(0, 0.004, l.loose) * (1 - l.pressed)) * (1 + 0.15 * stands);
    if (random(seed) > 0.35 * (over * over - 1)) return;
    PackFlyer f = pack.flies[random(seed) < 0.3 ? 0 : min(1, pack.flyers - 1)];
    GrainKind k = flight.kinds[f.kind];
    uint n = tally[TALLY_BIRTHS].add(1);
    if (n >= MAX_BIRTHS) return;
    // Only the finest, or a puff of many would show by itself.
    float radius = f.size.x * pow(min(f.size.y / f.size.x, k.many > 1 ? 1.3 : 3), random(seed));
    Grain g;
    g.at = float3(xz.x, y + 0.01 + 0.04 * random(seed) * random(seed), xz.y);
    g.form = formOf(radius, f.kind, false);
    // Puffs as wide as they start to go over to the air.
    float grown = k.many > 1 ? max(0.4 * FLOW_CELL - k.touch.z, 0) / max(k.touch.w, 1e-3) : 0;
    g.flight = flightOf(flight.wind.xyz * gust * (0.35 + 0.3 * random(seed)) + float3(0, 0.1 + 0.5 * random(seed), 0), grown * grown);
    g.seed = seed;
    g.mass = k.many * k.colour.w * 4.0 / 3.0 * PI * radius * radius * radius;
    births[n] = g;
}
