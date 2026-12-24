// Moves every grain by a frame (src/render/grains.zig): its weight, the air's drag, the wind and its eddies, and what it
// meets, which is the solids the game names and whatever the last frame's depth shows.
import shared;
import fromdepth;
import grain;
import flow;

ConstantBuffer<Flight> flight;
ConstantBuffer<View> before; // the last frame's
Texture2D<float> depth; // likewise
StructuredBuffer<GrainSolid> solids;
RWStructuredBuffer<Atomic<uint>> tally;
RWStructuredBuffer<Grain> grains;
RWStructuredBuffer<Landing> landings;
ConstantBuffer<Flow> flow; // this frame's box, which the last one's air is moved into
Texture3D<float4> air;
SamplerState air_sampler;
RWStructuredBuffer<Atomic<uint>> handed;

static const float G = 9.81;

/// The wind's eddies at `p`: waves that each blow across the way they run, so that none piles the air up.
float3 eddies(float3 p, float t) {
    float3 v = 0;
    v += float3(0.8, 0.0, -0.6) * sin(dot(p, float3(0.9, 1.1, 1.2)) + 1.3 * t);
    v += float3(-0.3, 0.9, 0.3) * sin(dot(p, float3(2.1, 0.3, 1.2)) - 1.9 * t + 1.7);
    v += 0.6 * float3(0.5, 0.5, -0.7) * sin(dot(p, float3(2.6, 3.0, 4.0)) + 2.9 * t + 4.1);
    v += 0.4 * float3(-0.7, 0.4, 0.6) * sin(dot(p, float3(5.2, 7.6, 1.0)) - 4.3 * t + 2.6);
    return v;
}

/// What came of meeting a face turned to `n` that moves at `moves`.
bool meet(inout float3 v, float3 n, float3 moves, GrainKind k, out float struck) {
    float3 rush = v - moves;
    float into = -dot(rush, n);
    struck = max(into, 0);
    if (into <= 0) return false;
    float3 slide = rush + n * into;
    float fast = length(slide);
    float held = k.touch.y * (into * (1 + k.touch.x));
    slide *= max(0, 1 - held / max(fast, 1e-4));
    v = moves + slide + n * (into * k.touch.x);
    return length(slide) < 0.12 && into * k.touch.x < 0.12 && n.y > 0.35;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= flight.total) return;
    Grain g = grains[id.x];
    if ((flight.fresh & 1) != 0) {
        g.form = 0;
        grains[id.x] = g;
        return;
    }
    float radius = radiusOf(g);
    if (radius <= 0) return;
    if (flight.count != 0) tally[TALLY_ABOUT].add(1);
    GrainKind k = flight.kinds[kindOf(g)];
    float dt = flight.seconds;
    float age = ageOf(g) + dt;
    float3 v = velocityOf(g);
    if (lies(g)) {
        if (age > k.look.w) g.form = 0;
        g.flight = flightOf(0, age);
        grains[id.x] = g;
        return;
    }
    if (age > k.look.z) {
        g.form = 0;
        grains[id.x] = g;
        return;
    }
    float3 blows = flight.wind.xyz;
    float3 uv = (g.at - flow.was.xyz) / (FLOW_CELL * float3(FLOW_SIZE));
    if (flow.fresh == 0 && inFlow(uv)) blows = air.SampleLevel(air_sampler, uv, 0).xyz;
    // What the cells are too coarse for: eddies as strong as the air there is torn along.
    blows += (flight.wind.w + 0.16 * length(blows - flight.wind.xyz)) * eddies(g.at, flight.time);
    float hold = dt * dragOn(radius, k.colour.w, length(blows - v));
    uint3 cell = uint3(clamp(flowUv(flow, g.at), 0, 0.999) * float3(FLOW_SIZE));
    if (inFlow(flowUv(flow, g.at))) {
        uint i = flowAt(cell) * FLOW_WORDS;
        float held = g.mass * hold / (1 + hold);
        handed[i].add(uint(held / GIVE_HOLD));
        int3 push = int3(held * v / GIVE_PUSH);
        handed[i + 1].add(asuint(push.x));
        handed[i + 2].add(asuint(push.y));
        handed[i + 3].add(asuint(push.z));
        float face = k.many * PI * radius * radius / GIVE_FACE;
        float gone = k.touch.z > 0 ? goneOver(wideOf(k, age), flowUv(flow, g.at)) : 0;
        handed[i + 4].add(uint(face * (1 - gone)));
        if (gone > 0) {
            handed[i + 5].add(uint(face * max(gone - goneOver(wideOf(k, age - dt), flowUv(flow, g.at)), 0)));
            if (gone >= 1) {
                g.form = 0;
                grains[id.x] = g;
                return;
            }
        }
    }
    v = (v + hold * blows - float3(0, dt * G, 0)) / (1 + hold);
    float3 at = g.at + v * dt;
    bool still = false;
    float struck = 0;

    for (uint i = 0; i < flight.solids; i++) {
        GrainSolid s = solids[i];
        float reach = s.at.w + min(radius, 0.01);
        float3 away = at - s.at.xyz;
        float bound = length(s.half.xyz) + reach + length(v - s.velocity.xyz) * dt;
        if (dot(away, away) > bound * bound) continue;
        // Along the way it came as the solid sees it, for a thin board that moves fast.
        float4 back = float4(-s.turn.xyz, s.turn.w);
        float3 moves = s.velocity.xyz + cross(s.spin.xyz, away);
        float3 now = rotate(back, away);
        float3 step = rotate(back, (v - moves) * dt) / 4;
        for (int j = 3; j >= 0; j--) {
            float3 p = now - step * float(j);
            float3 q = abs(p) - s.half.xyz;
            float out_by = length(max(q, 0)) + min(max(q.x, max(q.y, q.z)), 0) - reach;
            if (out_by >= 0) continue;
            float3 n = max(q.x, max(q.y, q.z)) > 0 ? max(q, 0) : (q.x >= max(q.y, q.z) ? float3(1, 0, 0) : (q.y >= q.z ? float3(0, 1, 0) : float3(0, 0, 1)));
            n = normalize(n * select(p < 0, float3(-1), float3(1)));
            float hit;
            still = meet(v, rotate(s.turn, n), moves, k, hit) && dot(moves, moves) < 0.01;
            struck = max(struck, hit);
            at = s.at.xyz + rotate(s.turn, p - n * out_by) + moves * dt * float(j) / 4;
            break;
        }
    }

    if (flight.known != 0) {
        float3 local = at - before.eye.xyz;
        float4 clip = projectRelative(before, local);
        int2 px = int2((clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * flight.scene);
        if (clip.w > before.near && all(px >= 0) && all(px < int2(flight.scene))) {
            float d = depth.Load(int3(px, 0));
            float over = clip.w + min(radius, 0.01) - before.near / max(d, 1e-7);
            // Well behind what is seen there may be room.
            if (d > 0 && over > 0 && over < 0.25 + 1.5 * length(v) * dt) {
                View seen = before;
                seen.size = flight.scene;
                float3 surface = relativeAt(seen, px, d);
                float3 n = surfaceNormal(depth, seen, px, surface);
                float under = min(radius, 0.01) - dot(local - surface, n);
                if (under > 0) {
                    float hit;
                    still = meet(v, n, 0, k, hit);
                    struck = max(struck, hit);
                    at += n * min(under, 0.3);
                }
            }
        }
    }

    if (still || struck > 0.3) {
        uint n = tally[TALLY_LANDINGS].add(1);
        if (n < MAX_LANDINGS) {
            Landing l;
            l.at = at;
            l.mass = still ? g.mass : 0;
            l.velocity = velocityOf(g);
            l.kind = kindOf(g);
            landings[n] = l;
        }
    }
    g.at = at;
    if (still) {
        g.form = k.look.w > 0 ? formOf(radius, kindOf(g), true) : 0;
        v = 0;
        age = 0;
    }
    g.flight = flightOf(v, age);
    grains[id.x] = g;
}
