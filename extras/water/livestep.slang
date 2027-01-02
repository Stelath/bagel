// Audusse et al. 2004, "A Fast and Stable Well-Balanced Scheme with Hydrostatic Reconstruction for Shallow Water Flows";
// Suryaraj and Kumar 2026, "A Well Balanced MUSCL-Hancock Scheme for Shallow Water Equations"; breaking after Kennedy et
// al. 2000, "Boussinesq Modeling of Wave Transformation, Breaking, and Runup".
import shared;
import live;
import livelip;

ConstantBuffer<Live> live;
StructuredBuffer<LiveCell> from;
StructuredBuffer<float> bed;
Texture2D<float4> still;
StructuredBuffer<float> held;
RWStructuredBuffer<LiveCell> to;

static const float G = 9.81;
static const float STREAM = 2.5;
/// Manning's roughness squared: n 0.05, of a thin sheet over rippled sand or a stony bed.
static const float ROUGH = 0.0025;
static const float OVERTAKES = 1.25;
static const float SINK = 0.0012;

static const float FORGOTTEN = 20;

struct State {
    float h;
    float z;
    float2 u;
    float4 foam;
    float4 nets;
};

float2 speed(float h, float2 q) {
    float2 u = 2 * h * q / (h * h + max(h * h, LIVE_THIN * LIVE_THIN));
    float most = max(0.48 * live.cell / live.step - sqrt(G * h), 0.5);
    return u * min(1, most / max(length(u), 1e-6));
}

struct Face {
    float h;
    float z;
    float n;
    float s;
    float4 foam;
};

struct Faces {
    Face w;
    Face e;
    Face n;
    Face s;
};

float slope(float a, float b) {
    return a * b <= 0 ? 0 : 0.5 * sign(a) * min(0.5 * abs(a + b), 2 * min(abs(a), abs(b)));
}

Face moved(float h, float z, float2 u, float4 foam, float3 change, bool along_x) {
    Face f;
    f.h = max(h + change.x, 0);
    f.z = z;
    float2 v = speed(f.h, h * u + change.yz);
    f.n = along_x ? v.x : v.y;
    f.s = along_x ? v.y : v.x;
    f.foam = foam;
    return f;
}

Faces halfway(State c, State w, State e, State n, State s) {
    float2 dh = 0;
    float2 dz = 0;
    float2 dux = 0;
    float2 duz = 0;
    float4 dfx = 0;
    float4 dfz = 0;
    if (min(c.h, min(min(w.h, e.h), min(n.h, s.h))) > LIVE_THIN) {
        dz = float2(slope(c.z - w.z, e.z - c.z), slope(c.z - n.z, s.z - c.z));
        float2 top = float2(slope(c.h + c.z - w.h - w.z, e.h + e.z - c.h - c.z), slope(c.h + c.z - n.h - n.z, s.h + s.z - c.h - c.z));
        dh = clamp(top - dz, -c.h, c.h);
        dux = float2(slope(c.u.x - w.u.x, e.u.x - c.u.x), slope(c.u.y - w.u.y, e.u.y - c.u.y));
        duz = float2(slope(c.u.x - n.u.x, s.u.x - c.u.x), slope(c.u.y - n.u.y, s.u.y - c.u.y));
        [unroll] for (int i = 0; i < 4; i++) {
            dfx[i] = slope(c.foam[i] - w.foam[i], e.foam[i] - c.foam[i]);
            dfz[i] = slope(c.foam[i] - n.foam[i], s.foam[i] - c.foam[i]);
        }
    }
    float hw = c.h - dh.x;
    float he = c.h + dh.x;
    float hn = c.h - dh.y;
    float hs = c.h + dh.y;
    float2 uw = c.u - dux;
    float2 ue = c.u + dux;
    float2 un = c.u - duz;
    float2 us = c.u + duz;
    float3 change = float3(he * ue.x, he * ue.x * ue.x + 0.5 * G * he * he, he * ue.x * ue.y) - float3(hw * uw.x, hw * uw.x * uw.x + 0.5 * G * hw * hw, hw * uw.x * uw.y);
    change += float3(hs * us.y, hs * us.x * us.y, hs * us.y * us.y + 0.5 * G * hs * hs) - float3(hn * un.y, hn * un.x * un.y, hn * un.y * un.y + 0.5 * G * hn * hn);
    change.yz += 2 * G * c.h * dz;
    change *= -0.5 * live.step / live.cell;
    Faces o;
    o.w = moved(hw, c.z - dz.x, uw, c.foam - dfx, change, true);
    o.e = moved(he, c.z + dz.x, ue, c.foam + dfx, change, true);
    o.n = moved(hn, c.z - dz.y, un, c.foam - dfz, change, false);
    o.s = moved(hs, c.z + dz.y, us, c.foam + dfz, change, false);
    return o;
}

struct Flux {
    float mass;
    float push;
    float shear;
    float4 foam;
    float below;
    float above;
};

Flux between(Face a, Face b, float ha, float hb) {
    float z = max(a.z, b.z);
    float l = max(a.h + a.z - z, 0);
    float r = max(b.h + b.z - z, 0);
    Flux f;
    f.below = 0.5 * G * (l * l - a.h * a.h);
    f.above = 0.5 * G * (b.h * b.h - r * r);
    f.mass = 0;
    f.push = 0;
    f.shear = 0;
    f.foam = 0;
    if (l <= 0 && r <= 0) return f;
    float cl = sqrt(G * l);
    float cr = sqrt(G * r);
    float slow = l <= 0 ? b.n - 2 * cr : r <= 0 ? a.n - cl : min(a.n - cl, b.n - cr);
    float fast = r <= 0 ? a.n + 2 * cl : l <= 0 ? b.n + cr : max(a.n + cl, b.n + cr);
    float2 fl = float2(l * a.n, l * a.n * a.n + 0.5 * G * l * l);
    float2 fr = float2(r * b.n, r * b.n * b.n + 0.5 * G * r * r);
    float2 both = slow >= 0 ? fl : fast <= 0 ? fr : (fast * fl - slow * fr + slow * fast * float2(r - l, r * b.n - l * a.n)) / max(fast - slow, 1e-5);
    float most = 0.25 * live.cell / live.step;
    f.mass = clamp(both.x, -most * hb, most * ha);
    f.push = both.y;
    f.shear = f.mass * (f.mass > 0 ? a.s : b.s);
    f.foam = f.mass * (f.mass > 0 ? a.foam : b.foam);
    return f;
}

static const int2 AROUND[13] = { int2(0, 0), int2(-1, 0), int2(1, 0), int2(0, -1), int2(0, 1), int2(-2, 0), int2(2, 0), int2(0, -2), int2(0, 2), int2(-1, -1), int2(1, -1), int2(-1, 1), int2(1, 1) };

static const uint TILE = 8;
static const uint PATCH = TILE + 4;
groupshared State patch[PATCH * PATCH];

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_step(uint3 id : SV_DispatchThreadID, uint3 group : SV_GroupID, uint local : SV_GroupIndex) {
    int2 corner = int(TILE) * int2(int(group.x % (live.side / TILE)), int(group.x / (live.side / TILE)));
    [loop] for (uint k = local; k < PATCH * PATCH; k += TILE * TILE) {
        uint n = liveAt(clamp(corner + int2(int(k % PATCH), int(k / PATCH)) - 2, 0, int(live.side) - 1), live.side);
        LiveCell q = from[n];
        patch[k].h = q.h;
        patch[k].z = bed[n];
        patch[k].u = speed(q.h, float2(q.qx, q.qz));
        patch[k].foam = float4(q.foam, q.air, q.way);
        patch[k].nets = float4(q.net_a, q.net_b);
    }
    GroupMemoryBarrierWithGroupSync();
    int2 inside = int2(int(local % TILE), int(local / TILE));
    int2 c = corner + inside;
    uint own = liveAt(c, live.side);
    float steps = from[live.cells].h;
    float t = live.shore.x + steps * live.step;
    State s[13];
    LiveCell was = from[own];
    float wet = 0;
    [unroll] for (uint i = 0; i < 13; i++) {
        int2 n = inside + AROUND[i] + 2;
        s[i] = patch[uint(n.y) * PATCH + uint(n.x)];
        wet += s[i].h;
    }
    if (id.x == 0) {
        LiveCell count = { steps + 1, 0, 0, 0, 0, 0, 0, 0, float2(0), float2(0), float2(0) };
        to[live.cells] = count;
    }
    float4 stream = still.Load(int3(c, 0));
    if (wet <= 0 && stream.w <= 0) {
        was.foam = 0;
        was.air = 0;
        was.curl = 0;
        was.film *= exp(-live.step / LIVE_DRAIN);
        was.damp *= exp(-live.step / LIVE_DRY);
        if ((live.lively == 2 ? frothShare(t, 0.5) : netShare(t, 0.5)) > 0.5) was.net_b = was.net_a; else was.net_a = was.net_b;
        to[own] = was;
        return;
    }
    Faces here = halfway(s[0], s[1], s[2], s[3], s[4]);
    Faces west = halfway(s[1], s[5], s[0], s[9], s[11]);
    Faces east = halfway(s[2], s[0], s[6], s[10], s[12]);
    Faces north = halfway(s[3], s[9], s[10], s[7], s[0]);
    Faces south = halfway(s[4], s[11], s[12], s[0], s[8]);
    Flux fw = between(west.e, here.w, s[1].h, s[0].h);
    Flux fe = between(here.e, east.w, s[0].h, s[2].h);
    Flux fn = between(north.s, here.n, s[3].h, s[0].h);
    Flux fs = between(here.s, south.n, s[0].h, s[4].h);

    float ratio = live.step / live.cell;
    LiveCell o = was;
    o.h = max(was.h + ratio * (fw.mass - fe.mass + fn.mass - fs.mass), 0);
    float2 q = float2(was.qx, was.qz);
    q.x += ratio * (fw.push - fe.push + fe.below + fw.above + 0.5 * G * (here.w.h + here.e.h) * (here.w.z - here.e.z) + fn.shear - fs.shear);
    q.y += ratio * (fn.push - fs.push + fs.below + fn.above + 0.5 * G * (here.n.h + here.s.h) * (here.n.z - here.s.z) + fw.shear - fe.shear);
    float4 white = float4(was.foam, was.air, was.way);
    if (o.h > 1e-5) white = (was.h * white + ratio * (fw.foam - fe.foam + fn.foam - fs.foam)) / o.h;
    float4 nets = s[0].nets;
    if (o.h > 1e-5) nets = (was.h * nets + ratio * (fw.mass * (fw.mass > 0 ? s[1] : s[0]).nets - fe.mass * (fe.mass > 0 ? s[0] : s[2]).nets + fn.mass * (fn.mass > 0 ? s[3] : s[0]).nets - fs.mass * (fs.mass > 0 ? s[0] : s[4]).nets)) / o.h;
    float2 since = frac(t / NET_LASTS + float2(0, 0.5)) * NET_LASTS;
    if (live.lively == 2) since = frac(t / FROTH_LASTS + float2(0, 0.5)) * FROTH_LASTS;
    float4 hold = live.lively != 0 ? held[own] : 0;
    [unroll] for (int j = 0; j < 4; j++) {
        if (live.lively != 0 && s[1 + j].h > 0.03) hold[j] = held[liveAt(clamp(c + AROUND[1 + j], 0, int(live.side) - 1), live.side)];
    }
    q += 0.5 * ratio * G * o.h * float2(hold.y - hold.x, hold.w - hold.z);

    float weight = bed[live.cells + own];
    if (live.pours > 0) {
        float2 press = float2(bed[live.cells + liveAt(clamp(c + int2(1, 0), 0, int(live.side) - 1), live.side)] - bed[live.cells + liveAt(clamp(c - int2(1, 0), 0, int(live.side) - 1), live.side)],
            bed[live.cells + liveAt(clamp(c + int2(0, 1), 0, int(live.side) - 1), live.side)] - bed[live.cells + liveAt(clamp(c - int2(0, 1), 0, int(live.side) - 1), live.side)]);
        float2 xz = live.corner + (float2(c) + 0.5) * live.cell;
        float gust = 2 * valueNoise(float2(9 * t, dot(xz, float2(0.31, 0.47))), 4096);
        q -= 0.5 * ratio * G * o.h * press * gust;
    }

    float2 u = speed(o.h, q);
    q = o.h * u / (1 + live.step * G * ROUGH * length(u) / pow(max(o.h, 0.005), 1.3333));
    float ground = s[0].z;
    float level = stream.w > 0 ? stream.x + live.level : live.map.z;
    if (o.h < 0.05 && ground > level) o.h = max(o.h - SINK * live.step, 0);

    float rise = 0;
    float2 falls = 0;
    [unroll] for (int i = -2; i <= 2; i++) [unroll] for (int j = -1; j <= 1; j++) {
        if (i == 0) continue;
        float share = float(sign(i) * (abs(i) == 1 ? 2 : 1) * (2 - abs(j))) / (32 * live.cell);
        State x = patch[uint(inside.y + 2 + j) * PATCH + uint(inside.x + 2 + i)], z = patch[uint(inside.y + 2 + i) * PATCH + uint(inside.x + 2 + j)];
        rise -= share * (x.h * x.u.x + z.h * z.u.y);
        if (o.h > LIVE_THIN) falls -= share * float2(x.h > LIVE_THIN ? x.h + x.z - s[0].z - o.h : 0, z.h > LIVE_THIN ? z.h + z.z - s[0].z - o.h : 0);
    }
    float going = saturate(4 * white.y);
    float breaking = smoothstep(lerp(0.35, 0.1, going), lerp(0.6, 0.25, going), rise / sqrt(G * max(o.h, 0.02))) * smoothstep(0.1, 0.3, rise) * smoothstep(0.01, 0.05, o.h);
    breaking = max(breaking, saturate(6 * weight));
    o.air = saturate(white.y * exp(-live.step / 0.5) + (1 - white.y) * breaking * 12 * live.step);
    float curl = 0;
    if (live.lively != 0) {
        float fast = length(u), steep = length(falls);
        float2 sent = smoothstep(0.05, 0.25, fast) * u / max(fast, 1e-3);
        float2 fronts = live.lively == 2 ? falls / max(steep, 1e-3) * (smoothstep(0.08, 0.2, steep) * clamp(OVERTAKES * rise / max(steep, 1e-3), 0, 6)) : 0;
        [loop] for (int i = 0; i < (live.lively == 2 ? 3 : 1); i++) {
            float2 back = float2(c) - ratio * (i == 0 ? (sqrt(G * o.h) + fast) * sent : i == 1 ? 0.8 * sqrt(G * o.h) * sent : fronts);
            int2 b = int2(floor(back));
            float2 part = back - float2(b);
            float was_ = 0;
            [unroll] for (int k = 0; k < 4; k++) was_ += ((k & 1) != 0 ? part.x : 1 - part.x) * ((k >> 1) != 0 ? part.y : 1 - part.y) * from[liveAt(clamp(b + int2(k & 1, k >> 1), 0, int(live.side) - 1), live.side)].curl;
            curl = max(curl, was_);
        }
    }
    if (breaking <= 0 && (o.air < 0.05 || (live.lively == 2 && length(u) < 0.25 * sqrt(G * o.h)))) curl *= exp(-live.step / 0.15);
    else if (curl > 0.02 || breaking > 0.3) curl += live.step / throwLasts(live);
    o.curl = min(curl, 30);
    float foam = white.x * exp(-live.step * lerp(0.15, 1.1, smoothstep(0.15, 0.6, white.x)));
    float landed = live.lively == 2 ? lerp(0.1, 1, rolledOver(o.curl)) : 1;
    o.foam = saturate(foam + (1 - foam) * landed * max(4 * o.air, 6 * breaking) * live.step);

    if (stream.w > 0) {
        float k = live.step / STREAM;
        float h = max(level - ground, 0);
        o.h = lerp(o.h, h, k);
        q = lerp(q, stream.yz * h, k);
    }
    o.way = (white.zw + live.step * u) * exp(-live.step / FORGOTTEN);
    o.net_a = since.x < live.step ? 0 : clamp(nets.xy + live.step * u, -16, 16);
    o.net_b = since.y < live.step ? 0 : clamp(nets.zw + live.step * u, -16, 16);
    o.qx = q.x;
    o.qz = q.y;
    float full = o.h, least = o.h;
    [unroll] for (uint n = 1; n < 5; n++) {
        if (s[n].h > LIVE_THIN) full = max(full, s[n].h + s[n].z - s[0].z);
        if (s[n].z < LIVE_POST) least = min(least, s[n].h);
    }
    float behind = (1 - smoothstep(0, 0.5, least / max(o.h, LIVE_THIN))) * (full - o.h);
    float covered = coveredBy(max(min(was.h, o.h) - behind, 0));
    o.film = max(was.film * exp(-live.step / LIVE_DRAIN), covered);
    o.damp = max(was.damp * exp(-live.step / LIVE_DRY), covered);
    to[own] = o;
}
