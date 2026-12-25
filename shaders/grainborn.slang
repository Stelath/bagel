// Grains come into the pool (src/render/grains.zig): those the game's sources throw this frame, and those other shaders
// asked for by laying them in `births` since the last. Each kind has a range of the pool that it goes round, the oldest
// making room.
import shared;
import grain;

ConstantBuffer<Flight> flight;
StructuredBuffer<GrainSource> sources;
StructuredBuffer<Grain> births;
RWStructuredBuffer<Atomic<uint>> tally;
RWStructuredBuffer<Grain> grains;

/// How the many small to the few large go: grains over a radius fall as its power.
static const float SMALLER = 2.2;

void bear(Grain g) {
    uint kind = kindOf(g);
    GrainKind k = flight.kinds[kind];
    if (k.count == 0) return;
    grains[k.first + tally[TALLY_HEADS + kind].add(1) % k.count] = g;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= flight.born) {
        uint i = id.x - flight.born;
        if ((flight.fresh & 1) == 0 && i < min(tally[TALLY_BIRTHS].load(), MAX_BIRTHS)) bear(births[i]);
        return;
    }
    uint n = 0;
    while (n + 1 < flight.sources && id.x >= sources[n + 1].first) n++;
    GrainSource s = sources[n];
    uint seed = (id.x - s.first) * 2069u ^ s.seed * 7417u;
    random(seed);
    float when = random(seed); // of the frame it is born in
    float side = 2 * random(seed) - 1;
    // Matter tears off in clots and fingers, not evenly.
    float2 place = float2(side * length(s.along.xyz) / 0.06, (flight.time + when * flight.seconds) / 0.035) + 100 * float(s.kind);
    float much = 0.6 * valueNoise(place, 4096, 71) + 0.4 * valueNoise(place * 2.7, 4096, 72);
    float uneven = s.along.w;
    if (random(seed) < uneven * smoothstep(0.62, 0.3, much)) return;
    float3 veer = float3(valueNoise(place * 0.8, 4096, 73), valueNoise(place * 0.8, 4096, 74), valueNoise(place * 0.8, 4096, 75)) - 0.5;
    float3 v = s.velocity.xyz * (1 + uneven * 1.3 * (much - 0.5));
    v += s.moved.w * (2 * uneven * veer + anyWay(seed) * pow(random(seed), 0.7));
    float u = random(seed);
    float2 ends = pow(max(s.size, 1e-6), -SMALLER);
    float radius = pow(lerp(ends.x, ends.y, u), -1 / SMALLER);
    float3 round = anyWay(seed) * pow(random(seed), 1.0 / 3.0) * s.at.w;
    Grain g;
    float late = (1 - when) * flight.seconds;
    g.at = s.at.xyz + s.along.xyz * side + round - s.moved.xyz * (1 - when) + v * late;
    g.form = formOf(radius, s.kind, false);
    g.flight = flightOf(v, late);
    g.seed = seed;
    g.mass = flight.kinds[s.kind].many * flight.kinds[s.kind].colour.w * 4.0 / 3.0 * PI * radius * radius * radius;
    bear(g);
}
