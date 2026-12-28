// Draws grains into sums that shaders/grainlay.slang lays over the picture: how much each hides of the pixels it goes over
// while the shutter is open, and the light it sends from there. Adding does not care which comes first, so nothing is
// sorted. One too small to see hides its share of a pixel, so none flicker. Those many pixels wide are only lit here
// and left to shaders/grainlarge.slang.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import drops;
import grain;
import flow;
import extras;

ConstantBuffer<Flight> flight;
ConstantBuffer<View> view;
ConstantBuffer<View> before; // the last frame's
Texture2D<float> depth; // the scene's, reversed
StructuredBuffer<Grain> grains;
RWStructuredBuffer<Atomic<uint>> sums;
RWStructuredBuffer<uint> reached;
RWStructuredBuffer<Atomic<uint>> tally;
RWStructuredBuffer<LargeGrain> large;
RWStructuredBuffer<uint2> large_tiles;
ConstantBuffer<Flow> flow;
Texture3D<float4> lit; // shaders/flowlight.slang's
Texture3D<float4> frost; // shaders/flowfrost.slang's
SamplerState air_sampler;
RWStructuredBuffer<Atomic<uint>> veil; // how thick grains lie before the sun, a square across its way

/// Metres before the eye at which grains are gone.
static const float NEAREST = 0.08;
/// Close by, some of what a puff stands for shows as this many specks, and the air holds the rest.
static const uint SPECKS = 40;
static const float SPECK_PART = 0.35;
/// Pixels a grain may fill here, one thread for all.
static const float MOST = 640;

/// The share of a grain `ahead` metres off that shows at `p`, pixels.
float shows(float2 p, float ahead, float radius) {
    float d = depth.Load(int3(int2(p * flight.scene / view.size), 0));
    if (d <= 0) return 1;
    return saturate(1.5 + (view.near / d - ahead) / (radius + 0.002 * ahead));
}

void lay(uint2 p, float hidden, float3 light, float loose) {
    layThick(p, -log(1 - min(hidden, 0.996)), light, loose);
}

void layThick(uint2 p, float thick, float3 light, float loose) {
    uint i = sumAt(p, flight.tiles);
    // Rounded up or down by the grain's own number, so that the faintest count as much as they should.
    uint t = uint(thick * THICK_UNIT + loose);
    if (t == 0) return;
    uint2 tile = p / GRAIN_TILE;
    reached[tile.y * flight.tiles.x + tile.x] = flight.stamp;
    uint3 l = uint3(min(light, 400) * (float(t) / THICK_UNIT * LIGHT_UNIT) + loose);
    sums[i].add(t);
    sums[i + 1].add(l.r);
    sums[i + 2].add(l.g);
    sums[i + 3].add(l.b);
}

/// Its shadow on what is seen, which shaders/grainlay.slang lays. That of a puff is the air's to throw.
void shade(float3 at, float radius, float many) {
    if (many > 1) return;
    float2 p = veilAt(at - view.eye.xyz, sky.sun_direction.xyz);
    float px = radius / VEIL_TEXEL;
    if (any(p < px + 2) || any(p > float(VEIL_SIDE) - px - 2)) return;
    float area = PI * px * px * many;
    if (px < 1) {
        float2 corner = floor(p - 0.5);
        float2 f = p - 0.5 - corner;
        uint i = uint(corner.y) * VEIL_SIDE + uint(corner.x);
        veil[i].add(uint(area * (1 - f.x) * (1 - f.y) * THICK_UNIT));
        veil[i + 1].add(uint(area * f.x * (1 - f.y) * THICK_UNIT));
        veil[i + VEIL_SIDE].add(uint(area * (1 - f.x) * f.y * THICK_UNIT));
        veil[i + VEIL_SIDE + 1].add(uint(area * f.x * f.y * THICK_UNIT));
        return;
    }
    // The sun is half a degree wide: what flies high over the ground leaves next to nothing on it.
    float blurred = 0.00465 / VEIL_TEXEL * max(at.y - flight.ground, 0) / max(sky.sun_direction.y, 0.05);
    many *= px * px / ((px + blurred) * (px + blurred));
    px = min(px, 12);
    int2 from = int2(p - px);
    int2 to = int2(p + px);
    [loop] for (int y = from.y; y <= to.y; y++)
        [loop] for (int x = from.x; x <= to.x; x++) {
            float hidden = saturate(0.85 * px + 0.5 - length(float2(x, y) + 0.5 - p));
            if (hidden > 0) veil[uint(y) * VEIL_SIDE + uint(x)].add(uint(hidden * many * 4 * THICK_UNIT));
        }
}

/// How bright a ball of matter that scatters light evenly off its face looks on the whole, against a white card's 1, with
/// `c` the cosine between the ways to the sun and to the eye.
float ball(float c) {
    float a = acos(clamp(c, -1, 1));
    return 2.0 / 3.0 * (sin(a) + (PI - a) * c) / PI;
}

/// The flash of a grain's faces: three, that turn slowly as it flies and stand still where it lies.
float flash(Grain g, float3 between) {
    uint seed = g.seed;
    float3 axis = anyWay(seed);
    float turn = lies(g) ? 0 : ageOf(g) * (1 + 2.5 * random(seed));
    float s, c;
    sincos(turn, s, c);
    float most = 0;
    [unroll] for (uint k = 0; k < 3; k++) {
        float3 n = anyWay(seed);
        n = n * c + cross(axis, n) * s + axis * dot(axis, n) * (1 - c);
        most = max(most, abs(dot(n, between)));
    }
    return smoothstep(0.991, 0.999, most);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= flight.total) return;
    Grain g = grains[id.x];
    float radius = radiusOf(g);
    if (radius <= 0) return;
    float3 away = g.at - view.eye.xyz;
    float4 clip = projectRelative(view, away);
    float ahead = clip.w;
    if (ahead < NEAREST) return;
    GrainKind k = flight.kinds[kindOf(g)];
    float age = ageOf(g);
    float there = smoothstep(NEAREST, 3 * NEAREST, ahead) * (lies(g) ? saturate(3 * (1 - age / k.look.w)) : saturate(5 * (1 - age / k.look.z)));
    float4 last = projectRelative(before, g.at - velocityOf(g) * flight.seconds - before.eye.xyz);
    float2 now = (clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * view.size;
    float2 was = last.w > NEAREST ? (last.xy / last.w * float2(0.5, -0.5) + 0.5) * view.size : now;
    shade(g.at, radius, there * k.many);
    float2 swept = 0.5 * flight.open * (now - was);
    swept *= min(1, 0.1 * view.size.y / max(length(swept), 1e-3));
    // Many grains that one stands for lie loosely round it.
    float wide = wideOf(k, age);
    float px = max(radius, wide) * view.proj_px / ahead;
    float2 lo = now - abs(swept) - px - 1;
    float2 hi = now + abs(swept) + px + 1;
    if (any(hi < 0) || any(lo >= view.size) || there <= 0) return;
    if (wide > 0 && px > 5) {
        // Wide puffs lie over one another by the hundred: the wider, the fewer are drawn, each for more.
        float keep = max(5 / px, 0.12);
        uint seed = g.seed;
        float some = saturate(4 * (1 - random(seed) / keep));
        if (some <= 0) return;
        there *= some / (0.875 * keep);
    }

    float3 to_eye = normalize(-away);
    float3 to_sun = sky.sun_direction.xyz;
    float c = dot(to_eye, to_sun);
    float4 air = airTo(g.at);
    float3 at = flowUv(flow, g.at);
    Lit l = litOf(float4(0, 1, 1, 0));
    if (inFlow(at)) l = litOf(lit.SampleLevel(air_sampler, at, 0));
    else l.seen = sunAt(view.eye.xyz, g.at);
    if (ahead < FROST_REACH) {
        float4 hangs = frost.SampleLevel(air_sampler, float3(now / view.size, sqrt(ahead / FROST_REACH) - 0.5 / float(FROST_SIZE.z)), 0);
        air = float4(air.rgb * hangs.a + hangs.rgb, air.a * hangs.a);
    }
    float3 sun = sky.sun_illuminance.rgb * l.seen * exp(-l.deep);
    float3 around = giAt(g.at) * lerp(1, l.open, 0.8) + sky.sun_illuminance.rgb * PI * (scattered(l, 0));
    float4 cloud = PLUMES ? fromVeil(g.at) : float4(0, 0, 0, 1);
    if (PLUMES) around = around * cloud.a + cloud.rgb;
    float3 pale = k.colour.rgb / PI;
    // Out of the box most thins out as well: puffs that flew alike would stand there as one smooth ball.
    if (wide > 0) there *= 1 - goneOver(wide, at, 0.75);
    float loose = hash01(uint2(g.seed, 0), 5);

    if (px < 3 || wide > 0) {
        float phase = lerp(ball(c) / PI, 0.85 * hgPhase(0.72, -c) + 0.15 * hgPhase(-0.2, -c), k.look.x);
        float3 light = k.colour.rgb * (sun * phase + around / PI);
        if (k.look.y > 0) light += sun * (k.look.y * 0.9 * flash(g, normalize(to_eye + to_sun)));
        light = seenThrough(air, light);
        if (px < 1) {
            float2 far = 2 * abs(swept);
            uint steps = uint(clamp(ceil(max(far.x, far.y)), 1, 320));
            float small = radius * view.proj_px / ahead;
            float share = there * PI * small * small * k.many / float(steps);
            [loop] for (uint n = 0; n < steps; n++) {
                float2 p = now + swept * ((2 * float(n) + 1) / float(steps) - 1);
                if (any(p < 1) || any(p >= view.size - 1)) continue;
                float some = share * shows(p, ahead, radius);
                if (some <= 0) continue;
                float2 corner = floor(p - 0.5);
                float2 f = p - 0.5 - corner;
                uint2 q = uint2(corner);
                if (steps > 2) {
                    // A line: its steps are smooth along it already.
                    bool flat = far.x > far.y;
                    q = flat ? uint2(uint(p.x), q.y) : uint2(q.x, uint(p.y));
                    float over = flat ? f.y : f.x;
                    lay(q, some * (1 - over), light, loose);
                    lay(q + (flat ? uint2(0, 1) : uint2(1, 0)), some * over, light, loose);
                    continue;
                }
                lay(q, some * (1 - f.x) * (1 - f.y), light, loose);
                lay(q + uint2(1, 0), some * f.x * (1 - f.y), light, loose);
                lay(q + uint2(0, 1), some * (1 - f.x) * f.y, light, loose);
                lay(q + uint2(1, 1), some * f.x * f.y, light, loose);
            }
            return;
        }
        if (wide > 0 && ahead < 2.2) {
            float share = there * asAir(ahead) * SPECK_PART * PI * k.many * pow(radius * view.proj_px / ahead, 2) / float(SPECKS);
            uint seed = g.seed;
            float way = 2 * length(swept);
            uint steps = uint(clamp(ceil(way), 1, 32));
            [loop] for (uint n = 0; n < SPECKS; n++) {
                float2 o = anyWay(seed).xy * px * pow(random(seed), 0.6);
                float some = share * -log(max(random(seed), 1e-3)) / float(steps);
                [loop] for (uint m = 0; m < steps; m++) {
                    float2 p = now + o + swept * ((2 * float(m) + 1) / float(steps) - 1);
                    if (any(p < 1) || any(p >= view.size - 1)) continue;
                    lay(uint2(p), some * shows(p, ahead, wide), light, loose);
                }
            }
        }
        int2 from = int2(max(lo, 0));
        int2 to = int2(min(hi, view.size - 1));
        // shortcut: a cloud of them is no wider than this; leave the near ones to the air's volume.
        if (any(to - from > 48)) return;
        there *= 1 - asAir(ahead);
        float thick = 3 * there * k.many * radius * radius / max(wide * wide, 1e-12);
        [loop] for (int y = from.y; y <= to.y; y++)
            [loop] for (int x = from.x; x <= to.x; x++) {
                float2 q;
                float2 p = float2(x, y) + 0.5;
                float hidden = there * hides(p, now - swept, now + swept, px, q);
                if (wide > 0) {
                    float bell = max(1 - dot(q, q), 0);
                    // Torn, not a ball.
                    bell *= smoothstep(0.15, 0.7, valueNoise(q * 1.6 + 40, 4096, g.seed & 0xffff)) * 1.25;
                    float some = thick * bell * bell * (hidden > 0 ? min(hidden / max(sqrt(bell), 0.2), 1) : 0) * shows(p, ahead, wide);
                    if (some * THICK_UNIT > 0.5) layThick(uint2(x, y), some, light, loose);
                } else if (hidden > 0.002) lay(uint2(x, y), hidden * shows(p, ahead, radius), light, loose);
            }
        return;
    }

    LargeGrain it;
    float3x3 axes = float3x3(normalize(view.ray_x.xyz), normalize(view.ray_y.xyz), -normalize(view.ray_z.xyz));
    if (wideOf(view.view_proj) != 0) {
        // Seen along its own ray, which a wide lens turns far from the axis.
        float3 d = normalize(away), between = (d - axes[2]) / max(1 - dot(axes[2], d), 1e-3);
        axes = float3x3(axes[0] - dot(axes[0], d) * between, axes[1] - dot(axes[1], d) * between, -d);
    }
    it.way = float4(now - swept, now + swept);
    it.size = float4(px, 1 / ahead, radius, there);
    it.sun = float4(pale * sun, lies(g) ? hash01(uint2(g.seed, 0), 6) * 6.28 : age * (2 + 6 * hash01(uint2(g.seed, 0), 6)));
    it.above = float4(pale * lerp(around, skyIrradiance(float3(0, 1, 0)) * cloud.a + cloud.rgb, 0.5), 0);
    it.below = float4(pale * lerp(around, skyIrradiance(float3(0, -1, 0)) * cloud.a + cloud.rgb, 0.5) + pale * sun * 0.06, 0);
    it.air = air;
    it.to_sun = float4(mul(axes, to_sun), float(g.seed & 0xffff));
    it.up = float4(mul(axes, float3(0, 1, 0)), 0);
    int2 from = int2(max(lo, 0));
    int2 to = int2(min(hi, view.size - 1));
    float2 extent = float2(to - from + 1);
    if (extent.x * extent.y <= MOST) {
        [loop] for (int y = from.y; y <= to.y; y++)
            [loop] for (int x = from.x; x <= to.x; x++) {
                float2 q;
                float2 p = float2(x, y) + 0.5;
                float hidden = there * hides(p, it.way.xy, it.way.zw, px, q);
                if (hidden <= 0.002) continue;
                hidden *= shows(p, ahead, radius);
                if (hidden <= 0.002) continue;
                float4 lump = lumpAt(it, q * float2(1, -1));
                if (lump.a > 0.002) lay(uint2(x, y), hidden * lump.a, lump.rgb, loose);
            }
        return;
    }
    uint2 first = uint2(from) / GRAIN_TILE;
    uint2 count = uint2(to) / GRAIN_TILE - first + 1;
    uint slot = tally[TALLY_LARGE].add(1);
    if (slot >= MAX_LARGE) return;
    large[slot] = it;
    uint base = tally[TALLY_TILES].add(count.x * count.y);
    if (base + count.x * count.y > MAX_LARGE_TILES) tally[TALLY_TILES].min(MAX_LARGE_TILES);
    [loop] for (uint n = 0; n < count.x * count.y; n++)
        if (base + n < MAX_LARGE_TILES) large_tiles[base + n] = uint2(slot, (first.y + n / count.x) * flight.tiles.x + first.x + n % count.x);
}
