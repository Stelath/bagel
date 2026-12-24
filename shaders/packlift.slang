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
ConstantBuffer<Flow> flow;
RWStructuredBuffer<Atomic<uint>> handed;

/// Metres a second, some metres up, from which loose matter and settled matter go.
static const float STIRS = 4.5;
static const float TEARS = 7;
/// Metres it reaches round the middle of the square.
static const float REACH = 9;

float surfaceAt(float2 xz) { return laidAt(heights, pack, xz).x + lieAt(shape, farther, pack, xz).height; }

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    float blows = length(flight.wind.xyz);
    uint seed = id.x * 7919u ^ pack.frame * 104729u;
    random(seed);
    float2 middle = (float2(pack.corner) + 0.5 * float(PACK_TILES)) * float(PACK_TILE) * pack.cell;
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
    uint other = min(1, pack.flyers - 1);
    PackFlyer f = pack.flies[random(seed) * (pack.flies[0].part + pack.flies[other].part) < pack.flies[0].part ? 0 : other];
    GrainKind k = flight.kinds[f.kind];
    float radius = f.size.x * pow(min(f.size.y / f.size.x, 3), random(seed));
    float3 at = float3(xz.x, y + 0.01 + 0.04 * random(seed) * random(seed), xz.y);
    if (k.many > 1) {
        // Dust hangs in the air from the start: puffs of their own would show one by one.
        float3 uv = flowUv(flow, at);
        if (inFlow(uv)) handed[flowAt(uint3(uv * float3(FLOW_SIZE))) * FLOW_WORDS + 5].add(uint(k.many * PI * radius * radius / GIVE_FACE));
        return;
    }
    uint n = tally[TALLY_BIRTHS].add(1);
    if (n >= MAX_BIRTHS) return;
    Grain g;
    g.at = at;
    g.form = formOf(radius, f.kind, false);
    g.flight = flightOf(flight.wind.xyz * gust * (0.35 + 0.3 * random(seed)) + float3(0, 0.1 + 0.5 * random(seed), 0), 0);
    g.seed = seed;
    g.mass = k.many * k.colour.w * 4.0 / 3.0 * PI * radius * radius * radius;
    births[n] = g;
}
