// One step of the live water (src/render/live.zig), and the textures it is drawn from. The shallow water equations over
// the terrain, second order in space and time with one flux a face (MUSCL-Hancock with hydrostatic reconstruction:
// Audusse et al. 2004, "A Fast and Stable Well-Balanced Scheme with Hydrostatic Reconstruction for Shallow Water Flows";
// Suryaraj and Kumar 2026, "A Well Balanced MUSCL-Hancock Scheme for Shallow Water Equations"): still water stays still
// over any bed, a wave steepens into a bore and runs up dry sand. Bores whiten where the water rises fast for its depth
// (after Kennedy et al. 2000, "Boussinesq Modeling of Wave Transformation, Breaking, and Runup"), and the foam rides on.
import shared;
import live;

ConstantBuffer<Live> live;
StructuredBuffer<LiveCell> from; // and past the last cell, in h, the steps taken this frame
StructuredBuffer<float> bed; // the ground's height, and after all of those the weight of what falls on the water
Texture2D<float4> still; // the streams' water unmoved: its height over live.level, its flow along x and z, 1 where there is any
RWStructuredBuffer<LiveCell> to;

static const float G = 9.81;
/// Under this depth the bed is as good as dry: slopes are not trusted and speeds die away.
static const float THIN = 0.004;
/// Seconds in which a stream is drawn back to its mapped level and flow.
static const float STREAM = 2.5;
/// Manning's roughness squared: n 0.05, of a thin sheet over rippled sand or a stony bed.
static const float ROUGH = 0.0025;
/// Metres a second that sink into the ground over the still level.
static const float SINK = 0.0012;

struct State {
    float h;
    float z;
    float2 u;
    float foam;
};

float2 speed(float h, float2 q) {
    float2 u = 2 * h * q / (h * h + max(h * h, THIN * THIN));
    // With the waves on it, no faster than the step can follow: half a cell.
    float most = max(0.48 * live.cell / live.step - sqrt(G * h), 0.5);
    return u * min(1, most / max(length(u), 1e-6));
}

/// A cell's water at one of its faces: `n` its speed along the face's axis, `s` across it.
struct Face {
    float h;
    float z;
    float n;
    float s;
    float foam;
};

struct Faces {
    Face w;
    Face e;
    Face n;
    Face s;
};

/// Half of the slope between neighbours that differ by `a` and `b`, 0 at an extreme (van Leer's limiter).
float slope(float a, float b) {
    return a * b <= 0 ? 0 : 0.5 * sign(a) * min(0.5 * abs(a + b), 2 * min(abs(a), abs(b)));
}

Face moved(float h, float z, float2 u, float foam, float3 change, bool along_x) {
    Face f;
    f.h = max(h + change.x, 0);
    f.z = z;
    float2 v = speed(f.h, h * u + change.yz);
    f.n = along_x ? v.x : v.y;
    f.s = along_x ? v.y : v.x;
    f.foam = foam;
    return f;
}

/// The water of `c` at its four faces half a step on, from its neighbours to the west (-x), east, north (-z) and south.
Faces halfway(State c, State w, State e, State n, State s) {
    float2 dh = 0;
    float2 dz = 0;
    float2 dux = 0;
    float2 duz = 0;
    float2 df = 0;
    if (min(c.h, min(min(w.h, e.h), min(n.h, s.h))) > THIN) {
        dz = float2(slope(c.z - w.z, e.z - c.z), slope(c.z - n.z, s.z - c.z));
        float2 top = float2(slope(c.h + c.z - w.h - w.z, e.h + e.z - c.h - c.z), slope(c.h + c.z - n.h - n.z, s.h + s.z - c.h - c.z));
        dh = clamp(top - dz, -c.h, c.h);
        dux = float2(slope(c.u.x - w.u.x, e.u.x - c.u.x), slope(c.u.y - w.u.y, e.u.y - c.u.y));
        duz = float2(slope(c.u.x - n.u.x, s.u.x - c.u.x), slope(c.u.y - n.u.y, s.u.y - c.u.y));
        df = float2(slope(c.foam - w.foam, e.foam - c.foam), slope(c.foam - n.foam, s.foam - c.foam));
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
    o.w = moved(hw, c.z - dz.x, uw, c.foam - df.x, change, true);
    o.e = moved(he, c.z + dz.x, ue, c.foam + df.x, change, true);
    o.n = moved(hn, c.z - dz.y, un, c.foam - df.y, change, false);
    o.s = moved(hs, c.z + dz.y, us, c.foam + df.y, change, false);
    return o;
}

struct Flux {
    float mass;
    float push; // the momentum along the axis
    float shear; // and across it, which goes with the water
    float foam;
    float below; // what the bed's step at the face adds to the momentum of the cell on its low side of the axis
    float above; // and on its high side
};

/// Through the face between `a`, at the end of a cell with `ha` metres of water, and `b`, at the start of one with `hb`
/// (Harten, Lax and van Leer's flux).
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
    // No cell gives more than it has.
    float most = 0.25 * live.cell / live.step;
    f.mass = clamp(both.x, -most * hb, most * ha);
    f.push = both.y;
    f.shear = f.mass * (f.mass > 0 ? a.s : b.s);
    f.foam = f.mass * (f.mass > 0 ? a.foam : b.foam);
    return f;
}

/// The cells within two of the middle: itself, its neighbours, theirs along the axes and across.
static const int2 AROUND[13] = { int2(0, 0), int2(-1, 0), int2(1, 0), int2(0, -1), int2(0, 1), int2(-2, 0), int2(2, 0), int2(0, -2), int2(0, 2), int2(-1, -1), int2(1, -1), int2(-1, 1), int2(1, 1) };

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_step(uint3 id : SV_DispatchThreadID) {
    int2 c = int2(int(id.x % LIVE_SIDE), int(id.x / LIVE_SIDE));
    float steps = from[LIVE_CELLS].h;
    float t = live.shore.x + steps * live.step;
    State s[13];
    LiveCell was;
    float wet = 0;
    [loop] for (uint i = 0; i < 13; i++) {
        int2 n = clamp(c + AROUND[i], 0, int(LIVE_SIDE) - 1);
        LiveCell q = from[liveAt(n)];
        s[i].h = q.h;
        s[i].z = bed[liveAt(n)];
        s[i].u = speed(q.h, float2(q.qx, q.qz));
        s[i].foam = q.foam;
        wet += q.h;
        if (i == 0) was = q;
    }
    if (id.x == 0) {
        LiveCell count = { steps + 1, 0, 0, 0, 0, 0 };
        to[LIVE_CELLS] = count;
    }
    float4 stream = still.Load(int3(c, 0));
    if (wet <= 0 && stream.w <= 0) {
        was.foam = 0;
        was.film *= exp(-live.step / LIVE_DRAIN);
        was.damp *= exp(-live.step / LIVE_DRY);
        to[id.x] = was;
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
    float foam = o.h > 1e-5 ? (was.h * was.foam + ratio * (fw.foam - fe.foam + fn.foam - fs.foam)) / o.h : was.foam;

    // What falls on it presses it down, in gusts, and beats it white.
    float weight = bed[LIVE_CELLS + liveAt(c)];
    if (live.pours > 0) {
        float2 press = float2(bed[LIVE_CELLS + liveAt(clamp(c + int2(1, 0), 0, int(LIVE_SIDE) - 1))] - bed[LIVE_CELLS + liveAt(clamp(c - int2(1, 0), 0, int(LIVE_SIDE) - 1))],
            bed[LIVE_CELLS + liveAt(clamp(c + int2(0, 1), 0, int(LIVE_SIDE) - 1))] - bed[LIVE_CELLS + liveAt(clamp(c - int2(0, 1), 0, int(LIVE_SIDE) - 1))]);
        float2 xz = live.corner + (float2(c) + 0.5) * live.cell;
        float gust = 2 * valueNoise(float2(9 * t, dot(xz, float2(0.31, 0.47))), 4096);
        q -= 0.5 * ratio * G * o.h * press * gust;
    }

    float2 u = speed(o.h, q);
    q = o.h * u / (1 + live.step * G * ROUGH * length(u) / pow(max(o.h, 0.005), 1.3333));
    float ground = s[0].z;
    float level = stream.w > 0 ? stream.x + live.level : live.map.z;
    if (o.h < 0.05 && ground > level) o.h = max(o.h - SINK * live.step, 0);

    // A bore rises faster for its depth than a wave that keeps its shape; a low one hardly whitens, and a small one
    // spills here and there along its crest.
    float2 place = live.corner + (float2(c) + 0.5) * live.cell;
    float spill = smoothstep(0.45, 0.75, 0.65 * valueNoise(place / 1.9 + 0.13 * t, 4096, 90) + 0.35 * valueNoise(place / 0.5, 4096, 91) + 0.9 * max(o.h - 0.3, 0));
    float rise = (o.h - was.h) / live.step;
    float breaking = spill * smoothstep(0.25, 0.6, rise / sqrt(G * max(o.h, 0.02))) * smoothstep(0.2, 0.7, rise) * smoothstep(0.01, 0.05, o.h);
    breaking = max(breaking, saturate(6 * weight));
    // Thick foam falls together within a second or two, the lace it leaves lasts.
    foam *= exp(-live.step * lerp(0.3, 1.3, smoothstep(0.15, 0.6, foam)));
    o.foam = saturate(foam + (1 - foam) * breaking * 9 * live.step);

    if (stream.w > 0) {
        float k = live.step / STREAM;
        float h = max(level - ground, 0);
        o.h = lerp(o.h, h, k);
        q = lerp(q, stream.yz * h, k);
    }
    o.qx = q.x;
    o.qz = q.y;
    float covered = smoothstep(0.0004, 0.002, o.h);
    o.film = max(was.film * exp(-live.step / LIVE_DRAIN), covered);
    o.damp = max(was.damp * exp(-live.step / LIVE_DRY), covered);
    to[id.x] = o;
}
