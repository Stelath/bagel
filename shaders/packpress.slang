// Solids press into loose ground and plough it aside (src/render/pack.zig): each cell under one gives way down to it, some of
// that packs down, and the rest is thrown to the side the solid drives it to, in lumps. A tile new to the square takes up what
// the coarse one remembers of it, and every cell what has fallen on it.
import shared;
import grain;
import pack;

ConstantBuffer<Pack> pack;
Texture2D<float> heights;
Texture2D<float4> farther;
StructuredBuffer<GrainSolid> solids;
StructuredBuffer<int2> places;
StructuredBuffer<uint> list;
RWStructuredBuffer<uint2> heaps;
RWStructuredBuffer<Atomic<uint>> fallen;
RWStructuredBuffer<Atomic<uint>> lively;
#ifdef THROW
ConstantBuffer<Flight> flight;
RWStructuredBuffer<Grain> births;
RWStructuredBuffer<Atomic<uint>> tally;

/// What of `moved` units, off a face at `at` that goes at `moves` and drives it along unit `way`, flies: those taken.
uint thrown(uint moved, float3 at, float3 moves, float2 way, float late, uint seed) {
    float speed = length(moves);
    float violent = smoothstep(1, 7, speed);
    float slips = abs(dot(moves.xz, way));
    // It tears off in sheets and fingers.
    float2 along = float2(dot(at.xz, float2(-way.y, way.x)) / 0.09, (flight.time - late) / 0.03);
    float much = 0.6 * valueNoise(along + 300, 4096, 111) + 0.4 * valueNoise(along * 2.6 + 300, 4096, 112);
    float veer = valueNoise(along * 0.7 + 300, 4096, 113) - 0.5;
    float share = 0;
    for (uint i = 0; i < pack.flyers; i++) {
        PackFlyer f = pack.flies[i];
        GrainKind k = flight.kinds[f.kind];
        float part = min(violent * f.part * smoothstep(0.2, 0.6, much) * 1.6, 0.9 - share);
        if (part <= 0) continue;
        share += part;
        float weight = float(moved) * part * PACK_UNIT * pack.cell * pack.cell * pack.weighs;
        float radius = f.size.x * pow(f.size.y / f.size.x, random(seed));
        float one = k.many * k.colour.w * 4.0 / 3.0 * PI * radius * radius * radius;
        // However small the cell; big clods are as many at any quality.
        float most = 90000 * pack.cell * pack.cell * (f.size.y < 0.005 ? pack.detail : 1);
        uint n = min(uint(weight / one + random(seed)), uint(most + random(seed)));
        float each = max(one, weight / most);
        for (uint j = 0; j < n; j++) {
            uint b = tally[TALLY_BIRTHS].add(1);
            if (b >= MAX_BIRTHS) break;
            // Up the face that drives it, as fast as that goes: most of it low, a little as high as it can.
            float high = random(seed);
            float3 v = 0.4 * moves + float3(way.x, 0, way.y) * (0.6 + 0.75 * slips) + float3(0, 0.4 + 0.2 * speed + 0.9 * slips, 0) * (0.35 + 0.9 * high * high);
            v = v * (0.55 + 0.75 * much) + 0.35 * speed * veer * float3(-way.y, 0.6, way.x) + anyWay(seed) * (0.2 + 0.07 * speed) * random(seed);
            Grain g;
            g.at = at + anyWay(seed) * 0.02 + v * late;
            g.form = formOf(radius, f.kind, false);
            g.flight = flightOf(v, late);
            g.seed = seed;
            g.mass = each;
            births[b] = g;
        }
    }
    return uint(float(moved) * share);
}
#endif

/// The most steps that a frame's way is taken in.
static const int SWEEP = 24;
/// Metres round it that it reaches.
static const float RIM = 0.12;

/// The lowest that `s`, as it stood `back` of a frame ago, reaches over `xz`; far up where it does not.
float lowest(GrainSolid s, float2 xz, float back) {
    // The way back from how it was turned: the turn undone, after what it has turned since.
    float3 since = 0.5 * back * pack.seconds * s.spin.xyz;
    float4 un = normalize(float4(s.turn.w * since - s.turn.xyz - cross(s.turn.xyz, since), s.turn.w + dot(s.turn.xyz, since)));
    float3 from = rotate(un, float3(xz.x, 0, xz.y) - (s.at.xyz - s.velocity.xyz * back * pack.seconds) * float3(1, 0, 1));
    float3 up = rotate(un, float3(0, 1, 0));
    float3 box = s.half.xyz + s.at.w;
    float3 way = select(abs(up) < 1e-5, float3(1e-5), up);
    float3 a = (-box - from) / way, b = (box - from) / way;
    float3 lo = min(a, b), hi = max(a, b);
    float enter = max(lo.x, max(lo.y, lo.z));
    return enter < min(hi.x, min(hi.y, hi.z)) ? enter + s.at.y - s.velocity.y * back * pack.seconds : 1e9;
}

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 group : SV_GroupID, uint own : SV_GroupIndex) {
    uint entry = list[group.x];
    uint slot = entry & 0xffff;
    int2 cell = places[slot] * PACK_TILE + int2(int(own & 15), int(own >> 4));
    float2 xz = (float2(cell) + 0.5) * pack.cell;
    uint i = slot * PACK_IN_TILE + own;
    Heap h;
    if ((entry >> 31) != 0) {
        Lie l = readLie(farther, xz, pack.cell * float(PACK_FAR), true);
        h.firm = int(round(l.height / PACK_UNIT));
        h.loose = 0;
        h.churned = l.churned;
        h.pressed = l.pressed;
    } else h = heapOf(heaps[i]);
    uint whole = fallen[i].load() / PACK_PART;
    if (whole != 0) {
        fallen[i].add(0 - whole * PACK_PART);
        h.loose = min(h.loose + whole, 65535);
        float some = saturate(float(whole) / 48);
        h.churned = lerp(h.churned, 1, some);
        h.pressed *= 1 - some;
    }
    float laid = laidAt(heights, pack, xz).x;
    float top = laid + float(h.firm + int(h.loose)) * PACK_UNIT;
    for (uint n = 0; n < pack.solids; n++) {
        GrainSolid s = solids[n];
        float3 x = rotate(s.turn, float3(s.half.x + s.at.w, 0, 0)), y = rotate(s.turn, float3(0, s.half.y + s.at.w, 0)), z = rotate(s.turn, float3(0, 0, s.half.z + s.at.w));
        float3 longest = dot(x.xz, x.xz) > dot(z.xz, z.xz) ? x : z;
        if (dot(y.xz, y.xz) > dot(longest.xz, longest.xz)) longest = y;
        float2 along = normalize(longest.xz + float2(1e-5, 0));
        float2 across = float2(-along.y, along.x);
        float2 reach = float2(dot(abs(float3(dot(x.xz, along), dot(y.xz, along), dot(z.xz, along))), 1), dot(abs(float3(dot(x.xz, across), dot(y.xz, across), dot(z.xz, across))), 1));
        float low = 1e9;
        float back = 0;
        // Close enough that the ground under it does not show them.
        int steps = clamp(int(ceil((length(s.velocity.xz) + abs(s.spin.y) * max(reach.x, reach.y)) * pack.seconds / pack.cell)), 1, SWEEP);
        [loop] for (int k = 0; k < steps; k++) {
            // Round about it, its sides slope as steeply as the ground stands, or its rim would show the cells.
            float before = float(k) / float(steps);
            float2 middle = s.at.xz - s.velocity.xz * before * pack.seconds;
            float less = s.spin.y * before * pack.seconds;
            float2 a = along - less * float2(along.y, -along.x), b = across - less * float2(across.y, -across.x);
            float2 local = float2(dot(xz - middle, a), dot(xz - middle, b));
            float2 inner = clamp(local, -0.97 * reach, 0.97 * reach);
            float off = length(local - inner);
            if (off > RIM) continue;
            float under = lowest(s, middle + a * inner.x + b * inner.y, before) + off * pack.ways.y;
            if (under < low) {
                low = under;
                back = before;
            }
        }
        if (low > 1e8) continue;
        int down = int(ceil((max(low, laid - pack.ways.w) - laid) / PACK_UNIT));
        int over = h.firm + int(h.loose) - down;
        if (over <= 0) continue;
        int taken = min(over, int(h.loose));
        h.loose -= uint(taken);
        h.firm -= over - taken;
        uint moved = uint(taken) + uint(float(over - taken) * (1 - pack.ways.z));
        h.pressed = 1;
        h.churned *= 0.6;
        // Out over the edge it is driven to: across what is long, along the way it slips, or else to the nearer side.
        float2 local = xz - (s.at.xz - s.velocity.xz * back * pack.seconds);
        float2 part = float2(dot(local, along), dot(local, across)) / max(reach, 1e-3);
        float2 way = across;
        float inside = part.y;
        float edge = reach.y;
        if (reach.x < 2 * reach.y && abs(part.x) > abs(part.y)) {
            way = along;
            inside = part.x;
            edge = reach.x;
        }
        float slips = dot(s.velocity.xz, way);
        float side = abs(slips) > 0.4 ? sign(slips) : (inside < 0 ? -1.0 : 1.0);
#ifdef THROW
        uint seed = asuint(cell.x) * 7919u ^ asuint(cell.y) * 104729u ^ pack.frame * 26699u;
        // They join the others a frame from now.
        moved -= thrown(moved, float3(xz.x, top, xz.y), s.velocity.xyz, way * side, (1 + back) * pack.seconds, seed);
#endif
        // Lumps of several sizes go together, most to the edge and some far.
        float reaches = 0.03 + 0.4 * float(over) * PACK_UNIT + 0.018 * abs(slips);
        for (uint piece = 0; piece < 4 && moved > 0; piece++) {
            uint share = piece == 3 ? moved : min(moved, (moved + 3) / 4);
            uint2 lump = uint2(cell / int(2 + 2 * piece) + 32768);
            uint seed = 81 + 5 * piece + 32 * (pack.frame & 1023);
            float to = edge * (1 - side * inside) - reaches * log(max(1 - hash01(lump, seed), 0.1));
            float2 stray = (float2(hash01(lump, seed + 1), hash01(lump, seed + 2)) - 0.5) * (0.04 + 0.5 * to);
            int2 there = int2(floor((xz + way * side * to + stray) / pack.cell));
            if (!inSquare(pack, there)) continue;
            fallen[heapAt(there)].add(share * PACK_PART);
            lively[slotAt(there)].max(pack.frame + 20);
            moved -= share;
        }
        h.loose += moved;
        lively[slot].max(pack.frame + 20);
    }
    heaps[i] = packHeap(h);
}
