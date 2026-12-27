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
    float4 clouds; // x the share of the sky they cover, y their foot, z the height of the tallest over it, w extinction per km
    float4 cirrus; // x its optical depth, y the share it covers, z its height, w radians across a pixel
    float4 sea; // rgb the light deep water sends back, of what falls on it; w how far its waves lean, the mean square
};

ConstantBuffer<World> world;
Texture2D<float4> air_through; // atmosphere.slang's transmittance
Texture2D<float4> air_again; // and its multiple scattering
Texture2D<float4> air_dome; // and the whole sky's light on level ground
Texture3D<float4> volume; // planetnoise.slang
SamplerState volume_sampler; // linear, repeating

/// The volume at `p`, a tile of it `size` km a side, turned out of line with the axes so that no repeat lies along a sightline.
float4 billowed(float3 p, float size) {
    float3 q = float3(dot(p, float3(0.36, 0.48, -0.8)), dot(p, float3(-0.8, 0.6, 0)), dot(p, float3(0.48, 0.64, 0.6)));
    return volume.SampleLevel(volume_sampler, q / size, 0);
}

/// The way the wind blows, in the planet's frame.
/// shortcut: one for all of it, so its weather has streaks along one line; let it turn with the latitude for a whole globe.
static const float3 DOWNWIND = float3(0.62, 0.21, 0.755);

/// `p` with `share` of the way along the wind taken out, for noise drawn out along it.
float3 drawnOut(float3 p, float share) { return p - DOWNWIND * dot(p, DOWNWIND) * share; }

/// How much cloud the weather makes at a place, 0 to 1: none, then heaps, closer and closer, and a closed sheet at 1.
float weatherAt(float3 p) {
    // A soft noise read where another has stirred it to, drawn out along the wind.
    float4 far = billowed(p, 4200);
    float3 stirred = p + (float3(far.b, far.a, billowed(p.yzx, 4200).b) - 0.5) * 700;
    float3 q = drawnOut(stirred, 0.5);
    float much = 0.45 * billowed(q, 900).b + 0.35 * billowed(q.zxy, 260).b + 0.2 * billowed(q.yzx, 70).b;
    return saturate((much - lerp(0.72, 0.28, world.clouds.x)) * 4.5);
}

/// How thick the clouds are at `p`, `height` km over the ground, 0 to 1. The one place that says where cloud is: seen from
/// below, from above, and for what it shades. `fine` is the size in km below which nothing shows.
float cloudAt(float3 p, float height, float fine) {
    float x = (height - world.clouds.y) / world.clouds.z;
    if (x <= 0 || x >= 1) return 0;
    float much = weatherAt(p);
    if (much <= 0) return 0;
    float3 lumps = billowed(p.yzx, 14).rgb;
    float rolls = billowed(drawnOut(p + (lumps - 0.5) * 4, -1.2).zxy, 6.5).a;
    float streets = billowed(drawnOut(p, 0.8).yzx, 48).b;
    // How far inside a cloud's outline: heaps of every size that flock in streets and grow together to a sheet. Below 0
    // outside, so that nothing finer makes any there.
    float inside = saturate(2 * (0.4 * billowed(p, 9).b + 0.25 * billowed(p.yzx, 31).a + 0.35 * streets) - 0.5) - 1.1 + 1.3 * much;
    // How high it stands there: a heap as it is wide, lump on lump; a sheet low, its rolls and cells in relief.
    float sheet = smoothstep(0.55, 0.95, much);
    float top = saturate(inside * 2.2) * lerp(0.2 + 0.9 * lumps.r, 0.24 + 0.16 * rolls + 0.05 * lumps.r, sheet);
    float d = (inside > 0 ? top : inside) - x;
    if (d <= -0.2) return 0;
    if (fine < 1.2) d += (billowed(p.yzx, 6.5).g - 0.5) * lerp(0.35, 0.15, sheet) * smoothstep(1.2, 0.3, fine);
    if (fine < 0.3) d += (billowed(p, 1.9).g - 0.5) * lerp(0.16, 0.07, sheet) * smoothstep(0.3, 0.08, fine);
    // A sheet's top is thin mist far down, which a low sun shines through; a heap's is hard.
    return saturate(d * world.clouds.z / max(lerp(0.2, 0.5, sheet), 0.6 * fine)) * smoothstep(0, 0.05, x);
}

/// The clouds' optical depth from `p` towards the sun.
float cloudsTo(float3 p, float3 sun, uint steps, float first) {
    float ground = world.air.ground_radius;
    float depth = 0, t = 0, dt = first;
    for (uint i = 0; i < steps; i++) {
        float3 q = p + sun * (t + 0.5 * dt);
        float h = length(q) - ground;
        if (h > world.clouds.y + world.clouds.z && i > 0) break;
        depth += cloudAt(q, h, dt) * dt;
        t += dt;
        dt *= 1.55;
    }
    return depth * world.clouds.w;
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

/// The light the clouds send towards the eye per unit scattered at a place `tau` deep in them from the sun: each further
/// scattering reaches deeper and leans less forward (Wrenninge 2015, as Hillaire 2016).
float cloudPhase(float towards, float tau) {
    float sum = 0, share = 1, reach = 1, lean = 1;
    for (uint i = 0; i < 6; i++) {
        sum += share * exp(-tau * reach) * lerp(hgPhase(-0.2 * lean, towards), hgPhase(0.8 * lean, towards), 0.6);
        share *= 0.62;
        reach *= 0.4;
        lean *= 0.55;
    }
    return sum;
}

/// How many slopes stand before one seen from cosine `c` with straight up, for each that is seen.
float hidden(float c) {
    float a = c / sqrt((1 - c * c) * world.sea.w);
    return a < 1.6 ? (1 - 1.259 * a + 0.396 * a * a) / (3.535 * a + 2.181 * a * a) : 0;
}

/// The sea at `p`, seen along `dir`: the sun on the slopes of its waves (Cox and Munk 1954), the sky in them, and the
/// light that comes back out of the water.
float3 seaAt(Air a, float3 p, float3 dir, float dither) {
    float3 n = normalize(p);
    float3 s = a.sun_direction.xyz;
    float3 v = -dir;
    float3 sun = sunAt(a, p);
    float foot = world.clouds.y / max(dot(n, s), 0.03);
    float shade = any(sun > 0) ? exp(-cloudsTo(p + s * foot * 0.95, s, 14, 0.6 + 0.3 * dither)) : 0;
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

/// The thin ice high up where `l` crosses it `t` km along: a sheet without thickness.
void iceAt(inout Scattering seen, Air a, Sightline l, float t) {
    float3 p = l.at(t);
    float3 q = drawnOut(p, 0.85);
    float much = 0.5 * billowed(q, 700).a + 0.3 * billowed(q.yzx, 170).b + 0.2 * billowed(q.zxy, 45).a - 0.75 + 0.45 * world.cirrus.y;
    float hides = 1 - exp(-world.cirrus.x * saturate(much * 4) / max(abs(dot(normalize(p), l.dir)), 0.05));
    seen.light += seen.transmittance * hides * (sunAt(a, p) * cloudPhase(dot(l.dir, l.sun), 0.5) + domeAt(a, p) / (2 * PI));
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
            float2 shell = l.within(a.ground_radius + world.clouds.y + world.clouds.z);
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
                float towards = dot(l.dir, l.sun);
                uint steps = uint(clamp((shell.y - shell.x) / max(0.12, shell.x * world.cirrus.w * 0.9), 24, 320));
                float dt = (shell.y - shell.x) / steps;
                for (uint i = 0; i < steps && seen.transmittance.g > 0.004; i++) {
                    t = shell.x + (i + dither) * dt;
                    if (cloudAt(l.at(t), l.height(t), max(t * world.cirrus.w, 0.05)) > 0) {
                        // Finely, for light gets no deeper into a cloud than some tens of metres: only slopes that face a low
                        // sun shine.
                        for (uint j = 0; j < 8; j++) {
                            float near = t + (j / 8.0 - 0.5) * dt;
                            float height = l.height(near);
                            float3 p = l.at(near);
                            float extinction = cloudAt(p, height, max(t * world.cirrus.w, 0.05)) * world.clouds.w;
                            if (extinction <= 0) continue;
                            float tau = cloudsTo(p, l.sun, 11, 0.04);
                            float deep = saturate((height - world.clouds.y) / world.clouds.z);
                            float3 light = sunAt(a, p) * cloudPhase(towards, tau) + domeAt(a, p) / PI * 0.85 * (0.45 + 0.55 * deep);
                            float keeps = exp(-extinction * dt / 8);
                            seen.light += seen.transmittance * light * (1 - keeps);
                            seen.transmittance *= keeps;
                            if (seen.transmittance.g < 0.004) break;
                        }
                    }
                    if ((i & 7) == 7 || i + 1 == steps) {
                        uint done = (i & 7) + 1;
                        float3 from = l.at(shell.x + (i + 1 - done) * dt);
                        // The clouds' shadows hang in the haze as well.
                        through(seen, a, from, l.dir, done * dt, 1, exp(-cloudsTo(from + 0.5 * done * dt * l.dir, l.sun, 7, 0.7)));
                    }
                }
                if (!l.lands) through(seen, a, l.at(shell.y), l.dir, l.air.y - shell.y, 16);
            }
            if (l.lands) seen.light += seen.transmittance * seaAt(a, l.at(l.air.y), l.dir, dither);
        }
        float3 light = seen.light * sky.top_illuminance;
        if (!l.lands && dot(dir, sky.sun_direction.xyz) > cos(SUN_RADIUS)) light += sunDisc(sky.top_illuminance * seen.transmittance);
        return light;
    }
};
