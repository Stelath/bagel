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

/// Metres that a whole blanket of it is thick.
static const float BLANKET = 0.028;
/// How much of its height shows as relief: the rest lies in the water.
static const float STANDS = 0.45;
/// Metres of it that hide as much as one bubble does.
static const float BUBBLE = 0.0026;
/// The sizes in metres of the hollows in it, how each is turned, so that no two lie on one lattice, how much more or less froth there is
/// by chance and how much more on the ridges that join about them, and what it all varies by, squared, with the openings.
static const float4 HOLLOWS = float4(0.31, 0.15, 0.079, 0.041);
static const float2x2 TURNED[4] = { float2x2(0.921, -0.389, 0.389, 0.921), float2x2(-0.129, -0.992, 0.992, -0.129), float2x2(-0.971, -0.239, 0.239, -0.971), float2x2(-0.401, 0.916, -0.916, -0.401) };
static const float4 CHANCE = float4(0.68, 1.13, 1.5, 1.13);
static const float4 RIDGES = float4(0.68, 1.13, 1.05, 0);
static const float4 VARIES = float4(0.03, 0.08, 0.14, 0.11);
/// What each size counts for where the skin tears.
static const float4 TEARS = float4(0, 0.35, 1, 1.3);

/// How the froth lies about one place, metres from it told by `off`.
struct Froth {
    float2 rest[3]; // the place in each of three patterns that go with the water, and how much of each shows
    float3 shows;
    float2x2 drawn[3]; // where a metre of each pattern along its x, and along its y, leads in the world
    float amount; // how much of it there is: 0 a blanket with few openings, under -1.5 laces, under -3 none
    float behind; // metres behind the front of a wash, which piles it up before itself
    float2 inward; // how that grows along x and z
    float piled; // how high, metres
    float left; // the share of it that lies there without water, left by an earlier wash
    float sunk; // how far the last of that water has gone, 0 to 1, and with it all but single clumps
    float size; // metres that a pixel covers: hollows smaller than a few of them are evened out
    float2 bent[3]; // how far its hollows are shifted here, so that they lie in no rows; `strewn` works it out
    float wide; // and how much more or less of it there is than round about
    float heaves; // metres that the churned water under it bulges by, 0 where it is calm
};

/// The amount that hides as much as so many layers of flecks do, strewn as chance has it. Fitted. However many there are, it lies in ridges
/// and hollows.
float frothOf(float layers) {
    layers = clamp(layers, 1e-3, 2.2);
    return 0.298 * log(layers) + 0.664 * layers - 1.719;
}

/// Metres across the patches that the hollows drift in, and those that the bubbles do. Water that draws the froth out sets them further
/// apart, and does not draw them out themselves: only what is larger is.
static const float DRIFT = 0.6;
static const float PATCH = 0.15;

/// Metres across the eddies that lift churned water.
static const float4 EDDIES = float4(0.34, 0.15, 0.065, 0.028);
/// How high the churned water under `f` bulges `off` metres from the place that `f` is told for, in metres, by the first `sizes` of its eddies as far as a
/// pixel can show them: round on top, with creases between.
float bulged(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 off, uint sizes = 4) {
    static const float HIGH[4] = { 1, 0.6, 0.4, 0.22 };
    static const float APART[4] = { 2.3, 5.1, 0.7, 9.2 };
    if (f.heaves <= 0) return 0;
    float4 seen = 1 - smoothstep(0.15, 0.5, f.size / EDDIES);
    float o = 0;
    [unroll] for (uint b = 0; b < 2; b++) if (f.shows[b] > 0.01) {
        [unroll] for (uint k = 0; k < sizes; k++) if (seen[k] > 0) {
            float a = 2 * noises(speckle, repeating, (f.rest[b] + off) / EDDIES[k] + APART[k])[k] - 1;
            o += f.shows[b] * seen[k] * HIGH[k] * sqrt(a * a + 0.012);
        }
    }
    return f.heaves * o;
}

/// 1 for each size of hollows that a pixel of `size` metres can show, 0 for those it evens out.
float4 shown(float size) {
    return 1 - smoothstep(0.1, 0.35, size / HOLLOWS);
}

/// Round openings side by side in cells of about `size` metres, large and small ones: how open it is at `p`, from 0 on their walls to 1.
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

/// Single clumps a centimetre or two wide about `p`, one to a cell of 4 cm for a `share` of those, longer the way that `along` runs: 1 on them.
float clumps(Texture2D<float4> speckle, float2 p, float share, float2 along) {
    p /= 0.04;
    int2 at = int2(floor(p));
    float o = 0;
    [unroll] for (int c = 0; c < 9; c++) {
        int2 cell = at + int2(c % 3, c / 3) - 1;
        float4 chance = speckle.Load(int3((cell + int2(93, 31)) & 255, 0));
        if (chance.z > share) continue;
        float2 off = p - float2(cell) - chance.xy;
        off -= 0.4 * dot(off, along) * along;
        o = max(o, 1 - smoothstep(0.6, 1, length(off) / (0.1 + 0.16 * chance.w * chance.w)));
    }
    return o;
}

/// How `f` lies in the large: openings a metre or two wide, which grow as it thins until laces are all there is between them.
void strewn(Texture2D<float4> speckle, SamplerState repeating, inout Froth f) {
    f.wide = 0;
    [unroll] for (uint i = 0; i < 3; i++) {
        f.bent[i] = 0;
        if (f.shows[i] <= 0.01) continue;
        float4 a = noises(speckle, repeating, f.rest[i] / 2.3) - 0.5;
        float4 b = noises(speckle, repeating, f.rest[i] / 0.9 + 7) - 0.5;
        f.bent[i] = 0.22 * b.xy;
        float2 q = f.rest[i] + 0.5 * a.xy + 0.3 * b.xy;
        f.wide += f.shows[i] * (1.2 * a.z + 0.8 * b.z - 2.5 * (bubbles(speckle, mul(TURNED[0], q), 2.1, 17, 0.55) - 0.355) - 1.3 * (bubbles(speckle, mul(TURNED[1], q), 0.8, 41, 0.55) - 0.355));
    }
    f.wide *= rsqrt(max(dot(f.shows, f.shows), 1e-3));
    // However thick it lies, it keeps its hollows.
    f.wide -= log(1 + exp(3 * (f.amount + f.wide + 0.2))) / 3;
}

/// How much more or less there is of it at `p` of a pattern, `drawn` so, than about it, by its ridges and hollows; and how far it is from
/// tearing there.
float2 uneven(Texture2D<float4> speckle, SamplerState repeating, float2 p, float2x2 drawn, float4 seen) {
    if (seen.x <= 0) return 0;
    float2 o = 0;
    float2 at = p / DRIFT;
    float2 patch = floor(at);
    float2 over = smoothstep(0.4, 0.6, at - patch);
    float all = 0;
    [unroll] for (uint c = 0; c < 4; c++) {
        float2 corner = float2(c & 1, c >> 1);
        float share = lerp(1 - over.x, over.x, corner.x) * lerp(1 - over.y, over.y, corner.y);
        if (share < 0.02) continue;
        float2 q = mul((at - patch - corner) * DRIFT, drawn) + 1.73 * (patch + corner);
        float2 sum = 0;
        [unroll] for (uint i = 0; i < 4; i++) {
            if (seen[i] <= 0) break;
            float4 a = noises(speckle, repeating, mul(TURNED[i], q) / HOLLOWS[i]) - 0.5;
            // A ridge, blunt on top, runs where the noise passes its middle.
            sum += seen[i] * (CHANCE[i] * a.x + RIDGES[i] * (0.415 - sqrt(4 * a.y * a.y + 0.03))) * float2(1, TEARS[i]);
            // Openings lie together, in strings.
            if (i == 0) sum.y += 1.8 * seen.y * a.z;
            q += 0.33 * HOLLOWS[i] * a.zw;
        }
        o += share * sum;
        all += share * share;
    }
    return o * rsqrt(all);
}

/// Metres of froth `off` metres from the place it is told for, and how much of it there is there, by the largest `sizes` of its hollows.
float2 thickness(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 off, uint sizes = 4) {
    float4 seen = shown(f.size);
    float4 told = seen * float4(1, 1, sizes > 2 ? 1 : 0, sizes > 3 ? 1 : 0);
    float2 lumps = 0;
    float2 lobes = 0;
    float holes = 0;
    bool front = f.behind + dot(f.inward, off) < 1;
    [unroll] for (uint i = 0; i < 3; i++) {
        if (f.shows[i] <= 0.01) continue;
        float2 at = f.rest[i] + off;
        lumps += f.shows[i] * uneven(speckle, repeating, at + f.bent[i], f.drawn[i], told);
        if (!front) continue;
        if (f.left > 0) holes += f.shows[i] * (bubbles(speckle, mul(TURNED[2], at + f.bent[i]), 0.19, 23, 0.55) - 0.355);
    }
    if (front) {
        // Round outward, with notches between. By where it lies and not by the patterns: where one takes over from another its edge would jump.
        float2 at = f.rest[2] + off;
        float2 round = 2 * float2(noises(speckle, repeating, at / 0.47 + 4).x, noises(speckle, repeating, at / 0.19).y) - 1;
        // Keep the offset's slope below one so the moving edge cannot fold back on itself.
        lobes = float2(dot(float2(0.055, 0.016), sqrt(round * round + 0.06) - 0.46), noises(speckle, repeating, at / 0.27 + 1).z);
    }
    // Patterns together are as rough as one.
    lumps *= rsqrt(max(dot(f.shows, f.shows), 1e-3));
    // An even skin with small ragged openings, as on film. Cut only here: cut before they mix, each pattern would leave the ghosts of its own.
    float much = f.amount + f.wide + 0.4 * lumps.x + 2.5 * min(lumps.y + 0.6, 0) + 0.158 * seen.z;
    // Blunt ridges, and hollows sunk to a raft of a bubble or two, then to nothing.
    float t = BLANKET * (0.78 / (1 + exp(-2.5 * (much - 0.37))) * smoothstep(-1.88, -0.48, much) + 0.22 * smoothstep(-1.48, -0.23, much));
    if (!front) return float2(t, much);
    // The front of a wash runs slower than the water behind it, which heaps froth there: a rounded, lobed bolster.
    float behind = f.behind + dot(f.inward, off) + lobes.x;
    // What it leaves on the sand has drained to a raft of a bubble or two, laces about round holes.
    float drained = much - 1.8 * holes;
    float lies = smoothstep(-1.5, -1.05, drained);
    float raft = 0.004 * f.left * lies * (1 - f.sunk);
    if (f.left * f.sunk > 0 && behind < 0.06) {
        // As that sinks the laces burst, and only clumps lie on.
        float share = 0.5 * smoothstep(-3, -1.2, f.amount + f.wide);
        raft = max(raft, 0.006 * f.left * f.sunk * lerp(clumps(speckle, f.rest[2] + off, share, f.inward), 0.05, smoothstep(0.012, 0.03, f.size)));
    }
    if (behind <= 0) return float2(raft, lerp(-5, drained, lies * (1 - f.sunk)));
    float up = saturate(behind / 0.05);
    float bolster = f.piled * sqrt(up * (2 - up)) * exp(-max(behind - 0.05, 0) / 0.05) * (0.55 + 0.9 * lobes.y);
    return float2(lerp(raft, t, smoothstep(0, 0.06, behind)) + bolster * saturate(1.2 - t / BLANKET), much);
}

/// The bubbles at `rest` of a pattern that is `drawn` so: small ones everywhere, larger ones in clusters.
float bubbly(Texture2D<float4> speckle, SamplerState repeating, float2 rest, float2x2 drawn) {
    float2 patch = floor((rest + 0.05 * noises(speckle, repeating, rest / 0.03).zw) / PATCH);
    float2 p = mul(rest - (patch + 0.5) * PATCH, drawn) + 0.37 * patch;
    float o = bubbles(speckle, p, 0.0052, 11, 0.55);
    float clusters = smoothstep(0.5, 0.72, noises(speckle, repeating, rest / 0.11).w);
    return clusters > 0 ? lerp(o, bubbles(speckle, mul(TURNED[1], p), 0.0078, 29, 0.4), clusters) : o;
}

/// What one sees of it.
struct FrothSeen {
    float cover; // the share of light that it sends back rather than let through
    float3 light; // what comes back of it, were it that alone
    float sun; // the share of the sun that reaches what lies under it, past it and through it
    float open; // likewise of the sky
    float up; // metres over what it lies on that the eye meets it
    float rims; // the share of what water between it would mirror that its rims hide
};

/// The froth `f` on a surface that rises by `rise` a metre along x and z, whose normal is `n`, seen from `v` where a pixel covers `pixel`
/// metres. `l`, `sun` and `around` are the way to the sun, its light and the sky's on level ground.
FrothSeen seeFroth(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 rise, float3 n, float3 v, float pixel, float3 l, float3 sun, float3 around) {
    FrothSeen o = { 0, float3(0), 1, 1, 0, 0 };
    strewn(speckle, repeating, f);
    if (f.amount + f.wide < -3 && f.piled <= 0) return o;
    // It stands thick along lines that join, and has drained to a film between them. New foam is thick all over, and so is the rim that a wash
    // pushes before itself. (Here, not where it is used: there the card has so much else to keep that it takes two milliseconds more.)
    float drains = lerp(2.4, 0.9, saturate(f.heaves / 0.05)) * smoothstep(0.05, 0.4, f.behind), veil = 0;
    if (drains > 0) [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) {
        float2 q = f.rest[i] + 1.4 * f.bent[i];
        float2 films = float2(bubbles(speckle, mul(TURNED[2], q), 0.52, 53, 0.55), bubbles(speckle, mul(TURNED[3], q), 0.21, 71, 0.5));
        veil += f.shows[i] * dot(lerp(films, 0.355, smoothstep(0.15, 0.5, f.size / float2(0.52, 0.21))), float2(1, 0.6));
    }
    float drained = exp(-drains * veil);
    float most = BLANKET * saturate(0.5 * (f.amount + f.wide) + 1.5) + 1.6 * (f.behind < 1 ? f.piled : 0);
    // Close by it stands up from what it lies on: down the ray until that runs into it.
    float2 off = 0;
    float relief = STANDS * (1 - smoothstep(0.004, 0.008, pixel));
    if (relief > 0 || f.heaves > 0) {
        static const uint STEPS = 10;
        float2 to = v.xz / max(v.y - dot(rise, v.xz), 0.12); // metres along for one up
        float high = most * relief + 1.5 * f.heaves;
        float over = high;
        float h = high;
        [loop] for (uint i = 1; i <= STEPS; i++) {
            float next = high * (1 - float(i) / STEPS);
            float gap = next - (relief > 0 ? relief * thickness(speckle, repeating, f, to * next, 3).x : 0) - bulged(speckle, repeating, f, to * next, 2);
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
    float2 there = thickness(speckle, repeating, f, off);
    float t = there.x;
    // How it leans, softened: light goes many bubbles deep and comes out beside where it went in.
    float e = max(0.006, 0.7 * pixel);
    float2 slope = 0;
    float deeper = 0;
    float shade = 0;
    // Where a pixel is coarser than the relief, that is a softer light and no more.
    float near = 1 - smoothstep(0.006, 0.02, pixel);
    if (near > 0) {
        slope = STANDS * (float2(thickness(speckle, repeating, f, off + float2(e, 0)).x, thickness(speckle, repeating, f, off + float2(0, e)).x) - t) / e;
        // The sky that the ridges about it hide. What is a hand away is told by its larger hollows: each look costs about half a millisecond at 2560x1440.
        [unroll] for (uint i = 0; i < 3; i++) {
            static const float REACH[3] = { 0.015, 0.027, 0.045 };
            float2 way = float2(cos(2.094 * float(i) + 0.6), sin(2.094 * float(i) + 0.6));
            deeper += STANDS * max(thickness(speckle, repeating, f, off + REACH[i] * way, 3).x - t, 0) / (3 * REACH[i]);
        }
        // The froth between it and the sun, which that shines through a little.
        float climbs = max(l.y, 0.02) / max(length(l.xz), 1e-3);
        float2 sunward = normalize(l.xz + 1e-6);
        float last = 0;
        [unroll] for (uint i = 0; i < 3; i++) {
            float reach = i == 0 ? 0.012 : i == 1 ? 0.04 : 0.12;
            shade += (reach - last) * saturate((STANDS * (thickness(speckle, repeating, f, off + reach * sunward, i < 2 ? 3 : 2).x - t) - reach * climbs) / 0.012);
            last = reach;
        }
    }
    slope *= near;
    o.open = lerp(0.85, exp(-2 * deeper), near);
    o.sun = lerp(0.75, exp(-shade / 0.03), near);
    if (f.heaves > 0) {
        // The bulges stand before one another, before the sun and before the sky.
        float here = bulged(speckle, repeating, f, off), large = bulged(speckle, repeating, f, off, 3), wide = max(0.008, 0.6 * pixel);
        slope += (float2(bulged(speckle, repeating, f, off + float2(wide, 0)), bulged(speckle, repeating, f, off + float2(0, wide))) - here) / wide;
        float2 sunward = normalize(l.xz + 1e-6);
        float climbs = max(l.y, 0.02) / max(length(l.xz), 1e-3), hidden = 0, sunk = 0;
        [unroll] for (uint i = 0; i < 4; i++) {
            float reach = 0.02 * float(1 << i);
            hidden = max(hidden, saturate((bulged(speckle, repeating, f, off + reach * sunward, 3) - large - reach * climbs) / (0.004 + 0.12 * reach)));
        }
        [unroll] for (uint i = 0; i < 3; i++) {
            float2 way = float2(cos(2.094 * float(i) + 0.2), sin(2.094 * float(i) + 0.2));
            sunk += max(bulged(speckle, repeating, f, off + 0.045 * way, 3) - large, 0) / (3 * 0.045);
        }
        o.sun *= 1 - 0.85 * hidden;
        o.open *= exp(-1.6 * sunk);
    }
    float layers = t / BUBBLE;
    layers *= drained;
    // Small openings travel with the sheet and close as the bubble layers build up.
    const float2 scales = float2(0.025, 0.011);
    float2 fine = smoothstep(0, 0.45, f.behind) * (1 - smoothstep(0.2, 0.5, f.size / scales));
    if (fine.x > 0 && layers > 0) {
        float2 grain = 0;
        [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) {
            float2 p = f.rest[i] + f.bent[i] + off;
            grain += f.shows[i] * (float2(noises(speckle, repeating, p / scales.x).w, noises(speckle, repeating, p / scales.y).z) - 0.5);
        }
        float gaps = dot(fine, grain) * rsqrt(max(dot(f.shows, f.shows), 1e-3));
        layers *= max(0, 1 + 2.1 * gaps / (1 + 0.18 * layers));
    }
    float film = 0.36;
    float single = (1 - smoothstep(0.0015, 0.0035, pixel)) * saturate(1.5 - length(slope));
    if (single > 0) {
        float bubbles = 0;
        [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) bubbles += f.shows[i] * bubbly(speckle, repeating, f.rest[i] + off, f.drawn[i]);
        film = lerp(film, bubbles / max(dot(f.shows, 1), 1e-3), single);
    }
    layers *= max(1 - 1.8 * (film - 0.36) / (1 + 0.22 * layers), 0.05);
    // Fitted: what hollows and ridges cover together that a pixel evens out.
    float gone = dot(1 - shown(f.size), VARIES) / dot(1, VARIES);
    o.cover = lerp(layers / (layers + 2.2), 0.76 / (1 + exp(-2.7 * (there.y + 0.9))) * 1.2 * drained / (drained + 0.2), gone);
    float3 up = normalize(n - float3(slope.x, 0, slope.y));
    // Thrown on from bubble to bubble, light goes some way round a ridge.
    float facing = saturate((dot(up, l) + 0.2) / 1.44);
    float dim = 1 - 0.16 * (film - 0.36);
    // Froth sends back nine tenths and passes the rest on inside: two fifths of what a place gives came in beside it, and what the ridges
    // about it hide of the sky they make up for with their own light.
    // A face that stands up sees less of the sky and as much more of the water before it, half of it white here, in the sun.
    float3 before = 0.5 * (sun * max(l.y, 0) + around);
    float3 level = sun * saturate(0.5 * (dot(n, l) + l.y)) + lerp(before, around, 0.5 + 0.5 * n.y);
    float3 here = sun * facing * o.sun + lerp(before, around * o.open, 0.5 + 0.5 * up.y);
    o.light = 0.95 * dim / PI * (lerp(here, level, 0.4) + 0.9 * 0.6 * (1 - o.open) * level);
    // What water in a hollow a hand wide would mirror at a low angle is its far rim. Openings a metre wide mirror the sky.
    o.rims = smoothstep(-1.5, -0.3, f.amount + f.wide) * exp(-v.y / max(length(v.xz), 1e-3) / 0.3);
    // What lies under it is lit through it, from beside likewise, and again by what it throws back.
    float through = (1 - o.cover) / (1 - 0.3 * o.cover);
    o.sun = through * lerp(o.sun, 1, 0.6);
    o.open = through * lerp(o.open, 1, 0.6);
    return o;
}
