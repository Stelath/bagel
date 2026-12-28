// The foam on the live water (src/render/live.zig): flecks a few centimetres wide, born where a crest breaks, that ride
// the water one by one (after Ihmsen et al. 2012, "Unified Spray, Foam and Air Bubbles for Particle-Based Fluids"). What
// boils up under them after a breaker drives them to the edges of its cells, so the white sheet opens into a net, and they
// push each other apart where they crowd, so the net keeps its threads. cs_flecks moves them, bears and buries them and lays
// each into `laid`, of which shaders/livelay.slang makes a map for whatever draws water.
import shared;
import live;

ConstantBuffer<Live> live;
StructuredBuffer<LiveCell> cells; // shaders/livestep.slang's, with its count past the last
Texture2D<float4> before; // that map as it was last
SamplerState before_sampler; // linear, clamped to the edges
RWStructuredBuffer<Fleck> flecks;
RWStructuredBuffer<Atomic<uint>> laid; // two counters per texel, 256 per layer
StructuredBuffer<Clump> clumps;

/// Whether the sea throws white water. It has a variant of its own, so that without it nothing changes, not by a last bit.
#ifdef THROWS
static const bool THROWN = true;
#else
static const bool THROWN = false;
#endif

/// Steps of the water a step of the foam. Mirrored in src/render/live.zig.
static const float STEPS = 2;
/// How often a second one that lies idle comes up where a crest breaks with all its might: the more there are, the more foam.
static const float BORN = 37.5;
/// Sizes in metres of the cells that boil up, and how fast each drives the foam to its edge at first, metres a second.
static const float3 BOIL = float3(0.95, 0.38, 0.15);
static const float3 DRIVE = float3(0.24, 0.2, 0.11);

/// The same where white water rolls at 1 m/s, and the more the faster: a roller's cross-section grows as the square of its
/// wave's height (Svendsen 1984), so what it leaves on each metre it runs over grows as the height, as the water's speed does.
static const float LEFT = 4;
/// How many more bubbles deep than one the froth is that white water leaves.
static const float DEEP = 4;
/// Sizes in metres of the eddies that breaking leaves in the water, and their speed as a share of a long wave's: 0.1 m/s each
/// way where waves are half a metre high, as drifters in the surf show (Spydell and Feddersen 2009).
static const float2 EDDY = float2(3.2, 1.3);
static const float STIRS = 0.09;

/// How often a second foam goes under where the water is white with air.
static const float SINKS = 6;

float random(inout uint seed) {
    seed = seed * 747796405u + 2891336453u;
    uint h = ((seed >> ((seed >> 28) + 4)) ^ seed) * 277803737u;
    return float(((h >> 22) ^ h) >> 8) / 16777216.0;
}

/// The way from the middle of `p`'s cell towards its edge, in cells: 1 long at the middle, nothing at the edge.
float2 outward(float2 p, uint salt) {
    int2 at = int2(floor(p));
    float near = 9;
    float next = 9;
    float2 way = 0;
    [loop] for (int c = 0; c < 9; c++) {
        int2 cell = at + int2(c % 3, c / 3) - 1;
        float2 off = p - float2(cell) - float2(hashCell(cell, 4096, salt), hashCell(cell, 4096, salt + 1));
        float d = dot(off, off);
        if (d < near) {
            next = near;
            near = d;
            way = off;
        } else next = min(next, d);
    }
    near = sqrt(near);
    return way / max(near, 1e-3) * saturate(1.6 * (sqrt(next) - near));
}

/// How those eddies turn at `p`, `t` seconds on: they part nothing and gather nothing, so old foam is drawn out into streaks.
float2 eddies(float2 p, float t) {
    static const float E = 0.05;
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 2; i++) {
        float2 q = (p + 3 * float2(0.031, 0.047) * t) / EDDY[i];
        sum += (i == 0 ? 1 : 0.6) / (2 * E) * float2(valueNoise(q + float2(0, E), 4096, 120 + i) - valueNoise(q - float2(0, E), 4096, 120 + i),
            valueNoise(q - float2(E, 0), 4096, 120 + i) - valueNoise(q + float2(E, 0), 4096, 120 + i));
    }
    return sum;
}

void lay(Fleck f, uint id, bool submerged) {
    // Laid over the nine texels about it.
    float2 p = (f.at - live.corner) / LIVE_WINDOW * float(live.foam_side) - 0.5;
    int2 middle = int2(floor(p + 0.5));
    if (any(middle < 1) || any(middle > int(live.foam_side) - 2)) return;
    float size = lerp(0.65, 1.1, frac(float(id) * 0.618034));
    float much = 300 * lerp(0.3, 1, frac(float(id) * 0.754878)) * saturate(f.life / 1.2) * (submerged ? 1 : saturate(0.4 + 4 * f.age));
    // What white water leaves is froth many bubbles deep, which drains within seconds to one.
    if (THROWN && !submerged) much *= 1 + DEEP * exp(-f.age / 2);
    [unroll] for (int j = 0; j < 9; j++) {
        int2 at = middle + int2(j % 3, j / 3) - 1;
        float2 off = float2(at) - p;
        uint n = uint(much * exp(-dot(off, off) / (2 * size * size)));
        if (n > 0) laid[2 * (uint(at.y) * live.foam_side + uint(at.x)) + (submerged ? 0 : 1)].add(n);
    }
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_flecks(uint3 id : SV_DispatchThreadID) {
    float t = live.shore.x + cells[live.cells].h * live.step;
    float dt = STEPS * live.step;
    uint seed = id.x * 1973u ^ asuint(t) * 9277u;
    random(seed);
    Fleck f = flecks[id.x];
    if (live.fresh != 0 && cells[live.cells].h <= STEPS) f.life = 0;
    if (f.life <= 0) {
        // Each of these looks at a cell, all cells equally often: whether foam comes up there now.
        uint i = (id.x * 40503u + asuint(t) * 2654435u) % live.cells;
        // One landing can seed several bubbles without taking a live fleck away.
        Clump impact = clumps[id.x % live.clumps];
        bool landed = impact.age < 0 && random(seed) < 0.35;
        float air = cells[i].air;
        float chance = BORN * dt * air * air;
        if (THROWN) chance = LEFT * dt * smoothstep(0.05, 0.35, air) * length(float2(cells[i].qx, cells[i].qz)) / max(cells[i].h, 0.01);
        if (!landed && (cells[i].h < 0.01 || random(seed) >= chance)) {
            if (f.life < 0) return;
            f.life = -1;
            flecks[id.x] = f;
            return;
        }
        f.at = live.corner + (float2(float(i % live.side), float(i / live.side)) + float2(random(seed), random(seed))) * live.cell;
        if (landed) f.at = impact.at.xz + impact.size * (2 * float2(random(seed), random(seed)) - 1);
        float lasts = random(seed);
        f.life = 1.5 + 9 * lasts * lasts * lasts;
        // Under white water it lies until the next wave.
        if (THROWN) f.life *= 1.4;
        // Entrained bubbles follow the bulk flow until they rise to the surface.
        float depth = random(seed) * min(0.12, 0.35 * cells[i].h);
        if (landed) depth = random(seed) * min(0.12, -impact.velocity.y * dt);
        f.age = -depth / lerp(0.12, 0.3, random(seed));
    }
    float2 q = (f.at - live.corner) / live.cell - 0.5;
    if (any(q < 2) || any(q > float(live.side) - 4)) {
        f.life = -1;
        flecks[id.x] = f;
        return;
    }
    int2 c = int2(q);
    float2 w = q - float2(c);
    float deep = 0;
    float2 flow = 0;
    float2 way = 0;
    float beaten = 0;
    [unroll] for (uint k = 0; k < 4; k++) {
        LiveCell n = cells[liveAt(c + int2(k & 1, k >> 1), live.side)];
        float share = ((k & 1) != 0 ? w.x : 1 - w.x) * ((k >> 1) != 0 ? w.y : 1 - w.y);
        deep += share * n.h;
        flow += share * float2(n.qx, n.qz);
        way += share * n.h * n.way;
        beaten += share * n.air;
    }
    flow /= max(deep, LIVE_THIN);
    f.age += dt;
    if (f.age < 0 && deep > LIVE_THIN) {
        f.at += flow * dt;
        lay(f, id.x, true);
        flecks[id.x] = f;
        return;
    }
    f.age = max(f.age, 0);
    // Where a roll churns the water, what lay on it goes under, if there is any depth to go to: the bubbles that come up behind it are new.
    if (THROWN && random(seed) < SINKS * dt * smoothstep(0.1, 0.5, beaten) * smoothstep(0.1, 0.3, deep)) {
        f.life = -1;
        flecks[id.x] = f;
        return;
    }
    // In a roller the foam on top runs with the wave, faster than the water under it. White water that rolls by itself
    // (shaders/surfparcel.slang) runs over the foam and leaves it behind instead, or each wave would take all of it ashore.
    float fast = length(flow);
    if (!THROWN) flow *= lerp(1, (fast + sqrt(9.81 * max(deep, 0))) / max(fast, 0.3), smoothstep(0.35, 0.8, beaten) * smoothstep(0.1, 0.4, fast));
    way /= max(deep, 1e-4);
    float2 rest = f.at - way;
    float stirred = exp(-f.age / 2.2) + 0.12;
    float wet = smoothstep(0.004, 0.03, deep);
    float2 drive = 0;
    [unroll] for (uint b = 0; b < 3; b++) drive += DRIVE[b] * outward(rest / BOIL[b], 110 + 2 * b);
    float2 uv = (f.at - live.corner) / LIVE_WINDOW;
    float texel = 1.0 / float(live.foam_side);
    float crowd = before.SampleLevel(before_sampler, uv, 0).g;
    float2 press = float2(before.SampleLevel(before_sampler, uv + float2(texel, 0), 0).g - before.SampleLevel(before_sampler, uv - float2(texel, 0), 0).g,
        before.SampleLevel(before_sampler, uv + float2(0, texel), 0).g - before.SampleLevel(before_sampler, uv - float2(0, texel), 0).g);
    drive = drive * stirred - 0.12 * saturate(crowd - 0.6) * press / max(length(press), 0.5);
    if (THROWN) drive += STIRS * sqrt(9.81 * max(deep, 0)) * eddies(f.at, t);
    f.at += (flow + drive * wet) * dt;
    // A lone bubble bursts sooner than one among others, and on sand all do a little.
    f.life -= dt * lerp(2.2, 0.75, saturate(crowd)) * lerp(1.8, 1, wet);
    if (f.life <= 0) f.life = -1;
    flecks[id.x] = f;
    if (f.life <= 0) return;

    lay(f, id.x, false);
}
