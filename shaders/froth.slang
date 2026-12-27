// The froth that white water leaves lying on water and on sand, as what it is: a layer of bubbles, millimetres to centimetres
// thick. How thick it lies, what one sees of it and through it, and what light it leaves to what is under it. Sea foam
// stands 1 to 3.5 cm high (Reul and Chapron 2003), and whitens layer by layer of bubbles as a pile of glass plates does.
// shaders/sea.slang lays it where shaders/livefoam.slang's flecks are. No globals.
import shared;

/// Texels a side of `speckle`, four channels of chance that whoever draws foam hands in.
static const float NOISE_SIDE = 256;

/// Four channels of smooth noise, 1 a cell, at the price of one look: worked out, foam's took 2 ms at 2560x1440 on an RTX 5060.
float4 noises(Texture2D<float4> speckle, SamplerState repeating, float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    return speckle.SampleLevel(repeating, (i + f * f * (3 - 2 * f) + 0.5) / NOISE_SIDE, 0);
}

/// The share of the water that so many layers of flecks hide, which lie as chance has it.
float hides(float layers) {
    return 1 - exp(-0.6 * layers);
}

/// Metres that a lump of it stands high.
static const float LUMP = 0.024;
/// How much of its height shows as relief: steeper, its flanks would show the bubbles drawn out.
static const float STANDS = 0.6;
/// Metres of it that hide as much as one bubble does.
static const float BUBBLE = 0.0026;
/// The lumps' sizes in metres, how each is turned, so that no two lie on one lattice, and how high it stands among the others.
static const float LUMPS[5] = { 0.9, 0.31, 0.125, 0.057, 0.027 };
static const float2x2 TURNED[5] = { float2x2(1, 0, 0, 1), float2x2(0.921, -0.389, 0.389, 0.921), float2x2(-0.129, -0.992, 0.992, -0.129), float2x2(-0.971, -0.239, 0.239, -0.971), float2x2(-0.401, 0.916, -0.916, -0.401) };
static const float HEIGHTS[5] = { 0.68, 1.1, 1.7, 1.45, 0.61 };

/// How the froth lies about one place, metres from it told by `off`.
struct Froth {
    float2 rest[3]; // the place in each of three patterns that go with the water, and how much of each shows
    float3 shows;
    float2x2 drawn[3]; // where a metre of each pattern along its x, and along its y, leads in the world
    float amount; // how much of it there is: over 1 a whole blanket, under 0 threads, under -1.2 none
    float behind; // metres behind the front of a wash, which piles it up before itself
    float2 inward; // how that grows along x and z
    float piled; // how high, metres
    float left; // the share of it that lies there without water, left by an earlier wash
    float size; // metres that a pixel covers: lumps smaller than a few of them are evened out
};

/// The amount that hides as much as so many layers of flecks do, strewn as chance has it. Fitted.
float frothOf(float layers) {
    layers = clamp(layers, 1e-3, 4);
    return 0.187 * log(layers) + 0.613 * layers - 0.181;
}

/// Metres across the patches that the smaller lumps drift in, and those that the bubbles do. Water that draws the froth out sets them
/// further apart, and does not draw them out themselves: only the large lumps are.
static const float DRIFT = 0.3;
static const float PATCH = 0.15;

/// How much more or less there is of it at `p` of a pattern, `drawn` so, than about it: lumps on lumps, pushed over one another, each
/// leaning over what lies before it.
float lumpy(Texture2D<float4> speckle, SamplerState repeating, float2 p, float2x2 drawn, float4 seen) {
    float4 wide = noises(speckle, repeating, p / LUMPS[0]) - 0.5;
    float4 bent = noises(speckle, repeating, mul(TURNED[1], p) / LUMPS[1] + 19) - 0.5;
    p += 0.2 * wide.xy + 0.09 * bent.zw;
    float a = noises(speckle, repeating, mul(TURNED[1], p) / LUMPS[1]).x - 0.5;
    p += 0.05 * a * float2(0.6, 1);
    float o = HEIGHTS[0] * wide.z + seen.x * HEIGHTS[1] * a;
    if (seen.y <= 0) return o;
    float2 at = p / DRIFT;
    float2 patch = floor(at);
    float2 over = smoothstep(0.3, 0.7, at - patch);
    float small = 0;
    float all = 0;
    [unroll] for (uint c = 0; c < 4; c++) {
        float2 corner = float2(c & 1, c >> 1);
        float share = lerp(1 - over.x, over.x, corner.x) * lerp(1 - over.y, over.y, corner.y);
        if (share < 0.02) continue;
        float2 q = mul((at - patch - corner) * DRIFT, drawn) + 1.73 * (patch + corner);
        float4 b = noises(speckle, repeating, mul(TURNED[2], q) / LUMPS[2]) - 0.5;
        float lump = seen.y * HEIGHTS[2] * b.y;
        if (seen.z > 0) {
            q += 0.02 * b.y * float2(0.5, 1) + 0.04 * b.zw;
            lump += seen.z * HEIGHTS[3] * (noises(speckle, repeating, mul(TURNED[3], q) / LUMPS[3]).x - 0.5);
            if (seen.w > 0) lump += seen.w * HEIGHTS[4] * (noises(speckle, repeating, mul(TURNED[4], q) / LUMPS[4]).y - 0.5);
        }
        small += share * lump;
        all += share * share;
    }
    return o + small * rsqrt(all);
}

/// Metres of froth `off` metres from the place it is told for.
float thickness(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 off) {
    float4 seen = 1 - smoothstep(0.15, 0.5, f.size / float4(LUMPS[1], LUMPS[2], LUMPS[3], LUMPS[4]));
    float lumps = 0;
    float2 lobes = 0;
    bool front = f.behind + dot(f.inward, off) < 1;
    [unroll] for (uint i = 0; i < 3; i++) {
        if (f.shows[i] <= 0.01) continue;
        float2 at = f.rest[i] + off;
        lumps += f.shows[i] * lumpy(speckle, repeating, at, f.drawn[i], seen);
        if (!front) continue;
        float3 round = noises(speckle, repeating, at / 0.27 + 4).xyz;
        // Round outward, with notches between.
        lobes += f.shows[i] * float2(0.3 * (noises(speckle, repeating, at / 0.8).z - 0.5) + 0.13 * (abs(2 * round.x - 1) - 0.4) + 0.04 * (abs(2 * noises(speckle, repeating, at / 0.1).y - 1) - 0.4), round.z);
    }
    // Patterns together are as rough as one.
    lumps *= rsqrt(max(dot(f.shows, f.shows), 1e-3));
    // What is evened out thins the edges instead: they are as soft as those lumps would have made them ragged.
    float4 lost = (1 - seen) * float4(HEIGHTS[1], HEIGHTS[2], HEIGHTS[3], HEIGHTS[4]);
    float sharp = rsqrt(0.0204 + 0.0142 * dot(lost, lost));
    float wide = 0.17 * length(lost);
    // Thick ridges and heaps, and between them a raft of one or two bubbles.
    float t = LUMP * (log(1 + exp(sharp * (lumps + f.amount - 0.55))) / sharp + 0.16 * smoothstep(-0.35 - 1.6 * wide, 0.6 + 1.6 * wide, f.amount + 0.8 * lumps));
    if (!front) return t;
    // The front of a wash runs slower than the water behind it, which heaps froth there: a rounded, lobed bolster.
    float behind = f.behind + dot(f.inward, off) + lobes.x;
    if (behind <= 0) return t * f.left;
    float up = saturate(behind / 0.05);
    float bolster = f.piled * sqrt(up * (2 - up)) * exp(-max(behind - 0.05, 0) / 0.06) * (0.5 + lobes.y + 0.3 * lumps);
    return t * max(smoothstep(0, 0.06, behind), f.left) + max(bolster, 0);
}

/// The bubbles side by side in cells of about `size` metres, large and small ones: how far one sees through them at `p`, from 0 on their
/// walls to 1.
float bubbles(Texture2D<float4> speckle, float2 p, float size, int salt, float spread) {
    p /= size;
    int2 at = int2(floor(p));
    float2 nearest = 9;
    float lot = 0;
    [unroll] for (int c = 0; c < 9; c++) {
        int2 cell = at + int2(c % 3, c / 3) - 1;
        float4 chance = speckle.Load(int3((cell + salt * int2(3, 1)) & 255, 0));
        float away = length(p - float2(cell) - chance.xy) - spread * chance.z * chance.z * chance.z;
        if (away < nearest.x) {
            nearest = float2(away, nearest.x);
            lot = chance.w;
        } else nearest.y = min(nearest.y, away);
    }
    return smoothstep(0, 0.24, min(0.5 * (nearest.y - nearest.x), 0.52 - nearest.x)) * lerp(0.55, 1, lot);
}

/// Likewise at `rest` of a pattern that is `drawn` so: small ones everywhere, larger ones in clusters.
float bubbly(Texture2D<float4> speckle, SamplerState repeating, float2 rest, float2x2 drawn) {
    float2 patch = floor((rest + 0.05 * noises(speckle, repeating, rest / 0.03).zw) / PATCH);
    float2 p = mul(rest - (patch + 0.5) * PATCH, drawn) + 0.37 * patch;
    float o = bubbles(speckle, p, 0.0052, 11, 0.55);
    float clusters = smoothstep(0.5, 0.72, noises(speckle, repeating, rest / 0.11).w);
    return clusters > 0 ? lerp(o, bubbles(speckle, mul(TURNED[2], p), 0.0078, 29, 0.4), clusters) : o;
}

/// What one sees of it.
struct FrothSeen {
    float cover; // the share of light that it sends back rather than let through
    float3 light; // what comes back of it, were it that alone
    float sun; // the share of the sun that reaches what lies under it, past it and through it
    float open; // likewise of the sky
    float up; // metres over what it lies on that the eye meets it
};

/// The froth `f` on a surface that rises by `rise` a metre along x and z, whose normal is `n`, seen from `v` where a pixel covers `pixel`
/// metres. `l`, `sun` and `around` are the way to the sun, its light and the sky's on level ground.
FrothSeen seeFroth(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 rise, float3 n, float3 v, float pixel, float3 l, float3 sun, float3 around) {
    FrothSeen o = { 0, float3(0), 1, 1, 0 };
    float most = LUMP * (max(f.amount, -1) + 1.1) + (f.behind < 1 ? 1.6 * f.piled : 0);
    if (most < 1e-4) return o;
    // Close by it stands up from what it lies on: down the ray until that runs into it.
    float2 off = 0;
    float relief = STANDS * (1 - smoothstep(0.004, 0.008, pixel));
    if (relief > 0) {
        static const uint STEPS = 12;
        float2 to = v.xz / max(v.y - dot(rise, v.xz), 0.12); // metres along for one up
        float high = most * relief;
        float over = high;
        float h = high;
        [loop] for (uint i = 1; i <= STEPS; i++) {
            float next = high * (1 - float(i) / STEPS);
            float gap = next - relief * thickness(speckle, repeating, f, to * next);
            if (gap <= 0) {
                h = lerp(h, next, saturate(over / max(over - gap, 1e-6)));
                break;
            }
            over = gap;
            h = next;
        }
        o.up = h;
        off = to * h;
    }
    float t = thickness(speckle, repeating, f, off);
    // How it leans, softened: light goes many bubbles deep and comes out beside where it went in.
    float e = max(0.006, 0.7 * pixel);
    float2 slope = 0;
    float deeper = 0;
    float shade = 0;
    float near = 1 - smoothstep(0.03, 0.06, pixel);
    if (near > 0) {
        slope = float2(thickness(speckle, repeating, f, off + float2(e, 0)) - thickness(speckle, repeating, f, off - float2(e, 0)),
            thickness(speckle, repeating, f, off + float2(0, e)) - thickness(speckle, repeating, f, off - float2(0, e))) / (2 * e);
        // The sky that the lumps about it hide.
        [unroll] for (uint i = 0; i < 6; i++) {
            float reach = i < 3 ? 0.015 : 0.045;
            float2 way = float2(cos(2.094 * float(i) + (i < 3 ? 0.6 : 1.6)), sin(2.094 * float(i) + (i < 3 ? 0.6 : 1.6)));
            deeper += max(thickness(speckle, repeating, f, off + reach * way) - t, 0) / (6 * reach);
        }
        // The froth between it and the sun, which that shines through a little.
        float climbs = max(l.y, 0.02) / max(length(l.xz), 1e-3);
        float2 sunward = normalize(l.xz + 1e-6);
        float last = 0;
        [unroll] for (uint i = 0; i < 5; i++) {
            float reach = 0.008 * exp2(float(i));
            shade += (reach - last) * saturate((thickness(speckle, repeating, f, off + reach * sunward) - t - reach * climbs) / 0.012);
            last = reach;
        }
    }
    slope *= near;
    o.open = exp(-2 * near * deeper);
    o.sun = 0.12 + 0.88 * exp(-near * shade / 0.03);
    float layers = t / BUBBLE;
    float film = 0.36;
    float single = (1 - smoothstep(0.0015, 0.0035, pixel)) * saturate(1.5 - STANDS * length(slope));
    if (single > 0) {
        float bubbles = 0;
        [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) bubbles += f.shows[i] * bubbly(speckle, repeating, f.rest[i] + off, f.drawn[i]);
        film = lerp(film, bubbles / max(dot(f.shows, 1), 1e-3), single);
    }
    layers *= max(1 - 1.8 * (film - 0.36) / (1 + 0.22 * layers), 0.05);
    // Fitted: what is evened out covers less than an even layer would.
    float4 lost = smoothstep(0.15, 0.5, f.size / float4(LUMPS[1], LUMPS[2], LUMPS[3], LUMPS[4])) * float4(HEIGHTS[1], HEIGHTS[2], HEIGHTS[3], HEIGHTS[4]);
    o.cover = layers / (layers + 2.2 + 0.18 * dot(lost, lost));
    float3 up = normalize(n - 0.75 * float3(slope.x, 0, slope.y));
    // Thrown on from bubble to bubble, light goes some way round a lump, and shines through a thin edge.
    float facing = saturate((dot(up, l) + 0.25) / 1.25);
    float dim = 1 - 0.16 * (film - 0.36);
    // And it fills its own shade: what the lumps beside it throw back, and what comes through them.
    o.light = 0.95 * dim / PI * (sun * (facing * o.sun + 0.35 * saturate(l.y) * (1 - o.sun * o.open)) + around * (o.open * (0.5 + 0.5 * up.y) + 0.45 * (1 - o.open)));
    // What lies under it is lit through it, and again by what it throws back.
    float through = (1 - o.cover) / (1 - 0.3 * o.cover);
    o.sun *= through;
    o.open *= through;
    return o;
}
