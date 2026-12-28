// `Environment.planet` from any height, the part `sky` of `bagel.planet`: along each sightline the air of air.slang, the
// clouds that stand in it as a volume, and the sea under both, lit by a sun that sets behind the ball's own edge.
//
// Lengths in km. The planet's middle is the origin and the frame its own, so that clouds stay over their sea while it turns
// under the camera (`World.turn`). 32 bits place a point on it to half a metre.
//
// shortcut: every sightline is marched whole where it is shaded, some milliseconds a million of them; draw it at half size and
// keep it from frame to frame once it looks right. No browser yet: every pass there must read every texture it has.
import shared;
import sky;
import air;
import lighting;

/// Mirrored by `World` in src/render/planet.zig.
struct World {
    Air air;
    float4 turn; // takes the world's directions to the planet's; all 0 where there is none, and the sky is the flat land's
    float4 clouds; // x the share of the sky they cover, y their foot, z the height of the tallest over it, w its optical depth
    float4 cirrus; // x its optical depth, y the share it covers, z its height, w radians across a pixel
    float4 map_right; // the weather maps' x on the ground, y (`map_ahead`) and the place in their middle, in the planet's frame
    float4 map_ahead;
    float4 map_up; // w km across a cell of the finest
    float4 sea; // rgb the light deep water sends back, of what falls on it; w how far its waves lean, the mean square
    float4 pane; // xyz the way to the middle of a window's veil, w one over the square of how wide that is
    float4 pane_light;
};

ConstantBuffer<World> world;
Texture2D<float4> air_through; // atmosphere.slang's transmittance
Texture2D<float4> air_again; // and its multiple scattering
Texture2D<float4> air_dome; // and the whole sky's light on level ground
Texture3D<float4> volume; // planetnoise.slang
SamplerState volume_sampler; // linear, repeating
Texture3D<float4> maps; // planetweather.slang

static const float MAP_SIDE = 1024;
static const uint MAP_LEVELS = 5;

/// The volume at `p`, a tile of it `size` km a side, turned out of line with the axes so that no repeat lies along a sightline.
float4 billowed(float3 p, float size) {
    float3 q = float3(dot(p, float3(0.36, 0.48, -0.8)), dot(p, float3(-0.8, 0.6, 0)), dot(p, float3(0.48, 0.64, 0.6)));
    return volume.SampleLevel(volume_sampler, q / size, 0);
}

/// Waves of a quarter, an eighth, a sixteenth and a thirty-second of `size` km, each with a spread of 1.
float4 wavesAt(float3 p, float size) { return (billowed(p, size) - 0.5) * 6; }

/// The weather's maps over the unit direction `n` from the planet's middle.
struct Forecast {
    float4 first;
    float4 second;

    static Forecast over(float3 n) {
        float ground = world.air.ground_radius;
        float2 flat = float2(dot(n, world.map_right.xyz), dot(n, world.map_ahead.xyz));
        float s = length(flat);
        flat *= s > 1e-6 ? atan2(s, dot(n, world.map_up.xyz)) / s * ground : ground;
        float cell = world.map_up.w;
        // Each level as far as nine tenths of its half side, and over the last of that into the next.
        float level = log2(max(max(abs(flat.x), abs(flat.y)) / (0.45 * MAP_SIDE * cell), 0.5)) + 1;
        uint low = min(uint(level), MAP_LEVELS - 1);
        Forecast f = at(flat / cell, low);
        float next = smoothstep(0.85, 1, frac(level));
        if (next > 0 && low + 1 < MAP_LEVELS) {
            Forecast g = at(flat / cell, low + 1);
            f.first = lerp(f.first, g.first, next);
            f.second = lerp(f.second, g.second, next);
        }
        return f;
    }

    static Forecast at(float2 cells, uint level) {
        float2 uv = clamp(cells / (MAP_SIDE * float(1u << level)) + 0.5, 0.5 / MAP_SIDE, 1 - 0.5 / MAP_SIDE);
        Forecast f;
        f.first = maps.SampleLevel(volume_sampler, float3(uv, (level + 0.5) / (2 * MAP_LEVELS)), 0);
        f.second = maps.SampleLevel(volume_sampler, float3(uv, (level + MAP_LEVELS + 0.5) / (2 * MAP_LEVELS)), 0);
        return f;
    }
};

/// How much cloud the weather makes at a place, 0 to 1.
float weatherAt(float3 p) { return saturate(Forecast.over(normalize(p)).first.x); }

/// The highest cloud there is, km over the ground.
float cloudTops() { return world.clouds.y + world.clouds.z; }

/// What the weather makes of one point, for one who sees nothing smaller than `fine` km.
struct Matter {
    float past; // how far past the cut between air and cloud, the height told in: the higher, the more it takes
    float spread; // of what is too small to see, and so how soft the cut is
    float height; // over the foot, km
    float depth; // of the whole cloud straight up and down here, in optical depths
    float water; // times the usual drops: where a cloud begins it is thin, whatever its shape

    static Matter at(float3 p, float fine) {
        float r = length(p);
        Forecast f = Forecast.over(p / r);
        float rough = f.first.y, heap = f.second.y, full = world.clouds.z * f.first.w;
        // A sheet thins out over some km, however near one looks, and a heap ends in round sides.
        float taper = lerp(0.12, 0.05, heap);
        Matter m = { f.first.x, taper, r - world.air.ground_radius - world.clouds.y, 0, 0 };
        float h = max(m.height, 0);
        // Waves of 4, 2, 1 and 0.5 km, as strong as the kind of cloud says.
        float4 strength = rough * float4(1, 0.85, 0.45, 0.2);
        float apart = 0.25 * heap;
        if (f.first.x + 3 * (length(strength) + taper + apart) - f.first.z * h / full < 0) {
            m.past = -9 * taper;
            return m;
        }
        // The waves the maps are too coarse for, read from two boxes that lie differently, so that neither shows where it begins
        // again. They stand in all three directions: this is what makes tops bulge and sides overhang.
        float4 wide = wavesAt(p, 64), close = wavesAt(p.yzx, 16);
        float4 shown = smoothstep(1, 3, float4(4, 2, 1, 0.5) / fine);
        float seen = smoothstep(1, 3, 8 / fine);
        float x = f.first.x + dot(strength * shown, float4(wide.zw, close.zw)) + apart * seen * wide.y;
        // What is too small to see is not dropped: its spread softens the cut, as its mean over the pixel does.
        float4 lost = strength * (1 - shown);
        apart *= 1 - seen;
        float finest = 0.7 * strength.w;
        if (fine < 0.12) {
            float4 closer = 0.57 * strength.w * float4(1, 0.574, 0.33, 0.19);
            float4 near = smoothstep(1, 3, float4(0.25, 0.125, 0.0625, 0.03125) / fine);
            x += dot(closer * near, wavesAt(p.yzx, 1));
            finest = length(closer * (1 - near));
        }
        m.spread = sqrt(dot(lost, lost) + apart * apart + finest * finest + taper * taper);
        float thick = full * (1 - exp(-max(x, 0) / f.first.z));
        // A sheet's middle holds four times what its rim's air does (30 to 60 optical depths a km in a real one), so it runs from grey to white.
        m.water = lerp(min(0.1 + 1.5 * pow(max(x, 0), 1.5), 4), saturate(x / 1.2 + 0.1), heap);
        m.depth = world.clouds.w / world.clouds.z * m.water * thick * min(1, pow(thick / 0.2, 0.67));
        // Its top is lumpy by some tens of metres, more in some regions than in others: smooth, it would show a low sun nothing but
        // its edges.
        h -= min(h / 0.15, 1) * (f.second.w * dot(float3(0.35, 0.8, 0.6) * shown.xyz, float3(wide.zw, close.z)) + f.second.x);
        // The farther past the cut the ground is, the higher its cloud.
        m.past = x + f.first.z * log(clamp(1 - h / full, 1e-4, 1));
        return m;
    }

    /// Optical depths to the km. Drops grow with the height over the foot.
    float thick() {
        float u = past / spread;
        if (height <= 0 || height >= world.clouds.z || u < -3) return 0;
        // The normal curve's sum at `u` (Bowling 2009).
        return world.clouds.w / world.clouds.z * water * min(1, 1.667 * pow(height / 0.2, 0.667)) / (1 + exp(-u * (1.5976 + 0.07056 * u * u)));
    }
};

/// The clouds' optical depth along `dir` from `from` to `to` km off `p`, in `steps` even steps, for one who sees nothing smaller
/// than `fine` km.
float cloudsAlong(float3 p, float3 dir, float from, float to, uint steps, float dither, float fine) {
    float dt = (to - from) / steps, depth = 0;
    for (uint i = 0; i < steps && depth < 34; i++) depth += Matter.at(p + dir * (from + (i + dither) * dt), fine).thick() * dt;
    return depth;
}

/// The share of the sun that reaches `p` past the clouds between. Half of what drops scatter goes on as good as straight, which
/// is as if it had met nothing.
float sunPast(float3 p, float3 sun, uint most, float dither, float fine) {
    float r = length(p), up = dot(p, sun) / r;
    float low = world.air.ground_radius + world.clouds.y;
    float from = r < low ? distanceOut(r, up, low) : 0;
    float to = distanceOut(r, up, world.air.ground_radius + cloudTops());
    uint steps = uint(clamp((to - from) / max(fine, 0.25), 8, most));
    return exp(-0.5 * cloudsAlong(p, sun, from, to, steps, dither, max(fine, 0.5 * (to - from) / steps)));
}

/// The air's light along `length` km from `from`, into `seen` behind what it holds already. `lit` as in `integrate`.
void through(inout Scattering seen, Air a, float3 from, float3 dir, float length, uint steps, float lit = 1) {
    Scattering s = integrate(a, air_through, air_again, sky_sampler, from, dir, length, steps, false, true, true, false, lit);
    seen.light += seen.transmittance * s.light;
    seen.transmittance *= s.transmittance;
}

float3 sunAt(Air a, float3 p) {
    float r = length(p);
    return transmittanceToSun(air_through, sky_sampler, a.ground_radius, a.top_radius, r, dot(p, a.sun_direction.xyz) / r);
}

/// The whole sky's light on level ground at `p`.
float3 domeAt(Air a, float3 p) {
    float r = length(p);
    return air_dome.SampleLevel(sky_sampler, domeUv(a, r, dot(p, a.sun_direction.xyz) / r), 0).rgb;
}

/// The sky's light at `p` from along `dir`, up.
float3 skyFrom(Air a, float3 p, float3 dir) {
    float r = length(p);
    return integrate(a, air_through, air_again, sky_sampler, p, dir, distanceOut(r, dot(p, dir) / r, a.top_radius), 8, true, true, true, false).light;
}

/// The share of the light falling on a layer of drops of optical depth `depth` at a slope of cosine `m` that it sends back up
/// (two-stream, asymmetry 0.86, nothing swallowed).
float sentBack(float m, float depth) {
    float x = 0.118 * depth;
    return 1 - (2 + 3 * m + (2 - 3 * m) * exp(-x / m)) / (4 + 3 * x);
}

/// The share a steradian of what drops of 10 um scatter by the angle, every 3 degrees from straight on to straight back, with
/// the bow at 142 (the Mie series at 0.55 um over a cloud's own sizes, the peak within 2 degrees left out).
static const float DROPS[62] = {
    31.2, 4.84, 1.37, 1.06, 0.829, 0.708, 0.593, 0.504, 0.415, 0.348, 0.288, 0.237, 0.194, 0.158, 0.128, 0.104,
    0.0841, 0.0644, 0.051, 0.0423, 0.0326, 0.0255, 0.0198, 0.0154, 0.0118, 0.00907, 0.00722, 0.00582, 0.00468, 0.00382, 0.00333, 0.0031,
    0.00252, 0.00245, 0.00279, 0.00244, 0.00265, 0.00283, 0.0029, 0.00364, 0.00515, 0.00634, 0.00622, 0.00534, 0.00559, 0.00952, 0.0246, 0.0453,
    0.0309, 0.0181, 0.0203, 0.0179, 0.0169, 0.0155, 0.0149, 0.0144, 0.0144, 0.0149, 0.0173, 0.0273, 0.0722, 0,
};
float dropPhase(float c) {
    float at = acos(clamp(c, -1, 1)) * 60 / PI;
    uint k = uint(at);
    return lerp(DROPS[k], DROPS[k + 1], at - k);
}

/// What the drops at `p`, where the weather makes `c`, send along `-dir` of the sun and the sky, to the unit of what they
/// scatter: once, bent a little on its way, and many times over as from the side of a layer that faces where the cloud thins out.
float3 cloudLight(Air a, float3 p, float3 dir, Matter c, float fine, float dither) {
    float3 s = a.sun_direction.xyz, n = normalize(p);
    float3 right = normalize(cross(n, abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0))), ahead = cross(n, right);
    float d = max(fine, 0.15);
    float3 rise = float3(Matter.at(p + right * d, d).past, Matter.at(p + ahead * d, d).past, Matter.at(p + n * d, d).past) - Matter.at(p, d).past;
    float3 side = -normalize(right * rise.x + ahead * rise.y + n * rise.z + n * 1e-5);
    // The higher the sun, the less a slope turned away from it is dark: light comes through the cloud from above.
    float sunny = saturate(dot(n, s)), lid = sunny * sunny;
    float m = lerp(max(dot(side, s), 0.02), sunny, lid), high = dot(side, n);

    float3 light = sunAt(a, p);
    if (any(light > 0)) {
        // Close by in ever longer steps, then as from afar.
        float near = 0, far = 0, from = 0;
        for (int i = 0; i < 5; i++) {
            float to = 0.07 * (exp2(i + 1) - 1);
            near += cloudsAlong(p, s, from, to, 1, dither, max(fine, 0.5 * (to - from)));
            from = to;
        }
        float leaves = distanceOut(length(p), dot(n, s), a.ground_radius + cloudTops());
        if (leaves > from) {
            uint steps = uint(clamp((leaves - from) / 0.5, 4, 40));
            far = cloudsAlong(p, s, from, leaves, steps, dither, max(fine, 0.5 * (leaves - from) / steps));
        }
        float towards = dot(dir, s), all = near + far;
        // Dimmed by half the depth on its way in as on its way to the eye: the other half goes on as good as straight.
        float once = dropPhase(towards) * exp(-0.5 * all);
        float wide = hgPhase(0.58, towards) * (exp(-0.118 * all) - exp(-0.5 * all));
        float straight = exp(-0.118 * near), x = 0.118 * c.depth;
        float through = (2 + 3 * m + (2 - 3 * m) * exp(-x / m)) / (4 + 3 * x);
        float even = 2 * m * (1 - through) + 3 * m * m * (1 - straight) + 2.29 * m * (straight - through) * lerp(-dot(dir, side), 1, lid);
        // Light that grazes a cloud leaves it again before it is scattered wide, and thin cloud has little that is (photons counted
        // through level layers and real clouds, drops by the Mie series, sun from 2 to 69 degrees up).
        light *= once + 1.1 * m / (m + 0.1) * (wide + max(even, 0) / (4 * PI) * exp(-0.118 * far) * (1 - exp(-1.5 * c.depth)));
    }
    // A side sees half of the sky, and there the bright part of it, low down; a hollow sees less than it is open.
    float before = cloudsAlong(p, side, 0, 0.6, 2, dither, max(fine, 0.2));
    return light + domeAt(a, p) / PI * sentBack(0.67, c.depth) * (0.75 + 0.25 * high) * (0.4 + 0.6 * exp(-0.118 * before));
}

/// How many slopes stand before one seen from cosine `c` with straight up, for each that is seen.
float hidden(float c) {
    float a = c / sqrt((1 - c * c) * world.sea.w);
    return a < 1.6 ? (1 - 1.259 * a + 0.396 * a * a) / (3.535 * a + 2.181 * a * a) : 0;
}

/// The sea at `p`, seen along `dir`: the sun on the slopes of its waves (Cox and Munk 1954), the sky in them, and the
/// light that comes back out of the water.
float3 seaAt(Air a, float3 p, float3 dir, float dither, float fine) {
    float3 n = normalize(p);
    float3 s = a.sun_direction.xyz;
    float3 v = -dir;
    float3 sun = sunAt(a, p);
    float shade = any(sun > 0) ? sunPast(p, s, 64, dither, fine) : 0;
    float3 h = normalize(v + s);
    float up = max(dot(n, h), 1e-3);
    float lean = (1 - up * up) / (up * up);
    float slopes = exp(-lean / world.sea.w) / (PI * world.sea.w);
    float cos_v = max(dot(n, v), 0.02);
    float fresnel = 0.02 + 0.98 * pow(1 - saturate(dot(v, h)), 5);
    // What of the slopes others do not hide, from the eye and from the sun (Smith 1967).
    float unseen = hidden(cos_v) + hidden(max(dot(n, s), 0.01));
    float3 light = sun * shade * fresnel * slopes / (4 * cos_v * pow(up, 4) * (1 + unseen)) * saturate(dot(n, s) * 20);
    // Waves lean towards who sees them at a glance, so that the mirror looks higher up than flat water's.
    float3 mirror = normalize(reflect(dir, n) + n * 1.5 * sqrt(world.sea.w));
    float3 open = skyFrom(a, p, mirror);
    float glance = 0.02 + 0.98 * pow(1 - max(cos_v, 0.25 * sqrt(world.sea.w) + cos_v), 5);
    light += open * glance;
    light += world.sea.rgb / PI * (sun * shade * saturate(dot(n, s)) + domeAt(a, p)) * (1 - glance);
    return light;
}

/// A way to look, in the planet's own frame, and what of the planet it meets.
struct Sightline {
    float3 eye;
    float3 dir;
    float3 sun;
    float up; // the cosine with straight up
    float2 air; // km to where it enters the air and to where it ends, on the ground or in space; the same where it misses
    bool lands;

    static Sightline along(float3 dir_world) {
        Air a = world.air;
        float r = a.camera_radius;
        Sightline l;
        l.eye = rotate(world.turn, float3(0, r, 0));
        l.dir = rotate(world.turn, dir_world);
        l.sun = rotate(world.turn, a.sun_direction.xyz);
        l.up = dir_world.y;
        l.lands = l.up < -horizonDip(a.ground_radius, r);
        l.air = l.within(a.top_radius);
        return l;
    }

    float3 at(float t) { return eye + t * dir; }

    /// How near the planet's middle its whole line comes, km.
    float lowest() { return world.air.camera_radius * sqrt(max(1 - up * up, 0)); }

    /// km to where it enters the sphere of radius `radius` round the planet's middle and to where it leaves it or lands.
    float2 within(float radius) {
        float r = world.air.camera_radius;
        float2 t = r > radius ? across(r, up, radius) : float2(0, distanceOut(r, up, radius));
        return lands ? float2(t.x, distanceToGround(world.air.ground_radius, r, up)) : t;
    }

    /// The height `t` km along, as a difference of small numbers.
    float height(float t) {
        float r = world.air.camera_radius, ground = world.air.ground_radius;
        float rise = (r - ground) * (r + ground) + t * (t + 2 * r * up);
        return rise / (sqrt(max(rise + ground * ground, 0)) + ground);
    }
};

/// The ice high up where `l` crosses it `t` km along: a sheet without thickness, from a breath to what hides the ground, which it
/// does where the weather is wet.
void iceAt(inout Scattering seen, Air a, Sightline l, float t) {
    float3 p = l.at(t);
    float3 n = normalize(p);
    float much = max(Forecast.over(n).second.z - lerp(1.8, -0.6, world.cirrus.y), 0);
    float depth = world.cirrus.x * much * exp(1.2 * much);
    // Half of what ice scatters goes on as good as straight.
    float hides = 1 - exp(-0.5 * depth / max(abs(dot(n, l.dir)), 0.05));
    float m = max(dot(n, l.sun), 0.02);
    // What comes back after many times, for a layer seen aslant: ice turns light round more than drops do (asymmetry 0.77).
    float many = hides / (1 - exp(-0.75 * depth - 1e-5)) / PI;
    float3 back = sunAt(a, p) * m * sentBack(m, 1.6 * depth) + domeAt(a, p) * sentBack(0.67, 1.6 * depth);
    seen.light += seen.transmittance * (sunAt(a, p) * 0.65 * hides * hgPhase(0.75, dot(l.dir, l.sun)) + many * back);
    seen.transmittance *= 1 - hides;
}

struct WholePlanet : ISky {
    static float3 behind(float3 dir) {
        if (all(world.turn == 0)) return skyRadiance(dir);
        Sightline l = Sightline.along(dir);
        Scattering seen = { 0, 1, 0 };
        if (l.air.y > l.air.x) {
            Air a = world.air;
            a.sun_direction.xyz = l.sun;
            float dither = hash01(asuint(dir.xz * 7919), uint(sky.eye.w));
            // The shell the clouds stand in, as far as the ground: from above it, below it or inside.
            float2 shell = l.within(a.ground_radius + cloudTops());
            float before = shell.y > shell.x ? shell.x : l.air.y;
            float t = l.air.x;
            float ice = l.within(a.ground_radius + world.cirrus.z).x;
            if (world.cirrus.x > 0 && ice > t && ice < before) {
                through(seen, a, l.at(t), l.dir, ice - t, 16);
                iceAt(seen, a, l, ice);
                t = ice;
            }
            through(seen, a, l.at(t), l.dir, before - t, 24);
            if (shell.y > shell.x) {
                uint steps = uint(clamp((shell.y - shell.x) / max(0.08, shell.x * world.cirrus.w * 0.7), 24, 640));
                float dt = (shell.y - shell.x) / steps;
                for (uint i = 0; i < steps && seen.transmittance.g > 0.004; i++) {
                    t = shell.x + (i + dither) * dt;
                    float fine = max(t * world.cirrus.w, 0.05);
                    Matter c = Matter.at(l.at(t), fine);
                    float depth = 0.5 * c.thick() * dt;
                    if (depth > 1e-4) {
                        seen.light += seen.transmittance * cloudLight(a, l.at(t), l.dir, c, fine, dither) * (1 - exp(-depth));
                        seen.transmittance *= exp(-depth);
                    }
                    if ((i & 7) == 7 || i + 1 == steps) {
                        uint done = (i & 7) + 1;
                        float3 from = l.at(shell.x + (i + 1 - done) * dt);
                        // The clouds' shadows hang in the haze as well.
                        through(seen, a, from, l.dir, done * dt, 1, sunPast(from + 0.5 * done * dt * l.dir, l.sun, 24, dither, 0.5));
                    }
                }
                if (!l.lands) through(seen, a, l.at(shell.y), l.dir, l.air.y - shell.y, 16);
            }
            if (l.lands) seen.light += seen.transmittance * seaAt(a, l.at(l.air.y), l.dir, dither, max(l.air.y * world.cirrus.w, 0.1));
        }
        float3 light = seen.light * sky.top_illuminance;
        if (!l.lands && dot(dir, sky.sun_direction.xyz) > cos(SUN_RADIUS)) light += sunDisc(sky.top_illuminance * seen.transmittance);
        // Dust on glass throws light as a power of how far off it is.
        float3 off = dir - world.pane.xyz;
        return light + world.pane_light.rgb * pow(1 + dot(off, off) * world.pane.w, -2);
    }
};
