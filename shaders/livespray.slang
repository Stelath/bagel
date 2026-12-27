// The spray over the live water (src/render/live.zig): clumps of drops thrown up where a breaker's lip lands and torn off
// its crest as it tumbles, which fly by themselves until they fall back in (Ihmsen et al. 2012, "Unified Spray, Foam and Air
// Bubbles for Particle-Based Fluids": where air is trapped at a crest and the water is fast). shaders/spray.slang draws
// each as the drops it is made of.
import shared;
import live;
import livelip;

ConstantBuffer<Live> live;
StructuredBuffer<LiveCell> cells; // shaders/livestep.slang's, with its count past the last
StructuredBuffer<float> bed;
RWStructuredBuffer<Clump> clumps;

/// Whether the sea throws white water. It has a variant of its own, so that without it nothing changes, not by a last bit.
#ifdef THROWS
static const bool THROWN = true;
#else
static const bool THROWN = false;
#endif

/// Steps of the water a step of the spray, `foam_steps` in src/render/live.zig.
static const float STEPS = 2;
static const float G = 9.81;
/// The share of its speed through the air that a clump loses a second.
static const float DRAG = 1.3;
/// Cells each clump that is not in the air looks at a step for somewhere to rise.
static const uint TRIES = 12;

float random(inout uint seed) {
    seed = seed * 747796405u + 2891336453u;
    uint h = ((seed >> ((seed >> 28) + 4)) ^ seed) * 277803737u;
    return float(((h >> 22) ^ h) >> 8) / 16777216.0;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_spray(uint3 id : SV_DispatchThreadID) {
    float t = live.shore.x + cells[live.cells].h * live.step;
    float dt = STEPS * live.step;
    uint seed = id.x * 2069u ^ asuint(t) * 7417u;
    random(seed);
    Clump c = clumps[id.x];
    bool flies = c.age > 0 && c.age < SPRAY_LASTS;
    if (live.fresh != 0 && cells[live.cells].h <= STEPS) flies = false;
    if (flies) {
        float3 wind = float3(live.wind.x, 0, live.wind.y) * 0.3;
        c.velocity = (c.velocity + dt * (DRAG * wind - float3(0, G, 0))) / (1 + DRAG * dt);
        c.at += c.velocity * dt;
        c.age += dt;
        int2 at = int2(floor((c.at.xz - live.corner) / live.cell));
        flies = all(at >= 0) && all(at < int(live.side));
        if (flies) {
            uint i = liveAt(at, live.side);
            flies = bed[i] >= LIVE_POST || c.at.y > bed[i] + cells[i].h - 0.02 || c.velocity.y > 0;
            if (!flies) c.age = cells[i].h > LIVE_THIN ? -dt : 0;
        } else c.age = 0;
        clumps[id.x] = c;
        return;
    }
    [loop] for (uint k = 0; k < TRIES; k++) {
        uint i = ((id.x * TRIES + k) * 40503u + asuint(t) * 2654435u) % live.cells;
        LiveCell w = cells[i];
        float2 flow = float2(w.qx, w.qz) / max(w.h, 0.05);
        float fast = length(flow);
        if (w.air < 0.1 || w.h < 0.08 || fast < 0.4) continue;
        flow /= fast;
        int2 cell = int2(i % live.side, i / live.side);
        uint before = liveAt(clamp(cell + int2(round(flow * 0.5 / live.cell)), 0, int(live.side) - 1), live.side);
        float here = bed[i] + w.h;
        float drop = here - bed[before] - cells[before].h;
        float2 at = live.corner + (float2(cell) + float2(random(seed), random(seed))) * live.cell;
        // Most of it where the lip has just landed. It comes in bursts, each a throw of its own.
        float phase = lipPhase(live, at);
        float lands = smoothstep(0.7, 1, phase) * (1 - smoothstep(1.2, 2, phase));
        float burst = smoothstep(0.4, 0.85, valueNoise(at / 0.45 + t * 1.7, 4096, 131));
        float chance = 5 * smoothstep(0.05, 0.25, drop) * w.air * smoothstep(0.4, 1.2, fast) * lerp(0.05, 1, lands) * burst;
        // White water has its own drops (shaders/surfparcel.slang): this is the finer spray that the lip knocks out where it lands,
        // while the crest still throws one.
        if (THROWN) chance *= lands * smoothstep(0.3, 0.7, w.air) * (1 - smoothstep(LIP_AGAIN - 1, LIP_AGAIN, w.curl));
        if (random(seed) >= chance) continue;
        float ahead = lands * random(seed);
        // About as fast as the wave, a few much faster, and a third of the way from upright to forward (Erinin et al. 2023,
        // who measured a breaker's); the middle of a burst highest.
        float up = sqrt(2 * G * drop) * lerp(0.35, 1.5, burst * random(seed) * random(seed)) * lerp(0.6, 1, lands);
        float2 aside = float2(-flow.y, flow.x) * (random(seed) - 0.5);
        float2 out_way = flow * up * lerp(0.2, 1.2, random(seed)) + aside * lerp(0.5, 1.4, burst);
        c.velocity = float3(out_way.x, up, out_way.y);
        // At any moment since the last step, so they do not leave in sheets.
        c.age = dt * random(seed) + 1e-4;
        c.at.xz = at + liveLean(flow * fast, w.h, live.cell) + flow * ahead * 1.2 * drop + c.velocity.xz * c.age;
        c.at.y = here - ahead * drop + up * c.age;
        // The same water in more of them is in smaller ones.
        c.size = lerp(0.02, 0.07, random(seed)) * lerp(0.7, 1.3, burst) * pow(16384 / float(live.clumps), 1.0 / 3);
        if (THROWN) {
            // Slower than the wave, which runs on under it, so it blows back over the crest.
            float2 back = flow * fast * 0.5 * random(seed) + aside;
            c.at.xz += (back - c.velocity.xz) * c.age;
            c.velocity.xz = back;
        }
        clumps[id.x] = c;
        return;
    }
    if (c.age != 0) {
        c.age = 0;
        clumps[id.x] = c;
    }
}
