import shared;
import sky;
import air;
import lighting;

struct World {
    Air air;
    float4 turn;
    float4 clouds;
    float4 cirrus;
    float4 map_right;
    float4 map_ahead;
    float4 map_up;
    float4 sea;
    float4 pane;
    float4 pane_light;
};

ConstantBuffer<World> world;
Texture2D<float4> air_through;
Texture2D<float4> air_again;
Texture2D<float4> air_dome;
Texture3D<float4> volume;
SamplerState volume_sampler;
Texture3D<float4> maps;

static const float MAP_SIDE = 1024;
static const uint MAP_LEVELS = 6;

float4 billowed(float3 p, float size) {
    float3 q = float3(dot(p, float3(0.36, 0.48, -0.8)), dot(p, float3(-0.8, 0.6, 0)), dot(p, float3(0.48, 0.64, 0.6)));
    return volume.SampleLevel(volume_sampler, q / size, 0);
}

float4 wavesAt(float3 p, float size) { return (billowed(p, size) - 0.5) * 6; }

struct Forecast {
    float4 first;
    float4 second;

    static Forecast over(float3 n) {
        float ground = world.air.ground_radius;
        float2 flat = float2(dot(n, world.map_right.xyz), dot(n, world.map_ahead.xyz));
        float s = length(flat);
        flat *= s > 1e-6 ? atan2(s, dot(n, world.map_up.xyz)) / s * ground : ground;
        float cell = world.map_up.w;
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

float weatherAt(float3 p) { return saturate(Forecast.over(normalize(p)).first.x); }

float cloudTops() { return world.clouds.y + world.clouds.z; }

struct Matter {
    float past;
    float spread;
    float height;
    float depth;
    float water;

    static Matter at(float3 p, float fine) {
        float r = length(p);
        Forecast f = Forecast.over(p / r);
        float rough = f.first.y, heap = f.second.y, full = world.clouds.z * f.first.w;
        float taper = lerp(0.12, 0.05, heap);
        Matter m = { f.first.x, taper, r - world.air.ground_radius - world.clouds.y, 0, 0 };
        float h = max(m.height, 0);
        float4 strength = rough * float4(1, 0.85, 0.45, 0.2);
        float apart = 0.25 * heap;
        if (f.first.x + 3 * (length(strength) + taper + apart) - f.first.z * h / full < 0) {
            m.past = -9 * taper;
            return m;
        }
        float4 wide = wavesAt(p, 64), close = wavesAt(p.yzx, 16);
        float4 shown = smoothstep(1, 3, float4(4, 2, 1, 0.5) / fine);
        float seen = smoothstep(1, 3, 8 / fine);
        float x = f.first.x + dot(strength * shown, float4(wide.zw, close.zw)) + apart * seen * wide.y;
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
        m.water = lerp(min(0.1 + 1.5 * pow(max(x, 0), 1.5), 4), max(saturate(x / 1.2) * saturate(x / 1.2), 0.012), heap);
        m.depth = world.clouds.w / world.clouds.z * m.water * thick * min(1, pow(thick / 0.2, 0.67));
        h -= min(h / 0.15, 1) * (f.second.w * dot(float3(0.35, 0.8, 0.6) * shown.xyz, float3(wide.zw, close.z)) + f.second.x);
        m.past = x + f.first.z * log(clamp(1 - h / full, 1e-30, 1));
        return m;
    }

    float thick() {
        float u = past / spread;
        if (height <= 0 || height >= world.clouds.z || u < -3) return 0;
        // The normal curve's sum (Bowling 2009).
        return world.clouds.w / world.clouds.z * water * min(1, 1.667 * pow(height / 0.2, 0.667)) / (1 + exp(-u * (1.5976 + 0.07056 * u * u)));
    }
};

float cloudsAlong(float3 p, float3 dir, float from, float to, uint steps, float dither, float fine) {
    float dt = (to - from) / steps, depth = 0;
    for (uint i = 0; i < steps && depth < 34; i++) depth += Matter.at(p + dir * (from + (i + dither) * dt), fine).thick() * dt;
    return depth;
}

float sunPast(float3 p, float3 sun, uint most, float dither, float fine) {
    float r = length(p), up = dot(p, sun) / r;
    float low = world.air.ground_radius + world.clouds.y;
    float from = r < low ? distanceOut(r, up, low) : 0;
    float to = distanceOut(r, up, world.air.ground_radius + cloudTops());
    uint steps = uint(clamp((to - from) / max(fine, 0.25), 8, most));
    return exp(-0.5 * cloudsAlong(p, sun, from, to, steps, dither, max(fine, 0.5 * (to - from) / steps)));
}

void through(inout Scattering seen, Air a, float3 from, float3 dir, float length, uint steps, float lit = 1) {
    Scattering s = integrate(a, air_through, air_again, sky_sampler, from, dir, length, steps, false, true, true, false, lit);
    seen.light += seen.transmittance * s.light;
    seen.transmittance *= s.transmittance;
}

float3 sunAt(Air a, float3 p) {
    float r = length(p);
    return transmittanceToSun(air_through, sky_sampler, a.ground_radius, a.top_radius, r, dot(p, a.sun_direction.xyz) / r);
}

float3 domeAt(Air a, float3 p) {
    float r = length(p);
    return air_dome.SampleLevel(sky_sampler, domeUv(a, r, dot(p, a.sun_direction.xyz) / r), 0).rgb;
}

float3 skyFrom(Air a, float3 p, float3 dir) {
    float r = length(p);
    return integrate(a, air_through, air_again, sky_sampler, p, dir, distanceOut(r, dot(p, dir) / r, a.top_radius), 8, true, true, true, false).light;
}

float sentBack(float m, float depth) {
    float x = 0.118 * depth;
    return 1 - (2 + 3 * m + (2 - 3 * m) * exp(-x / m)) / (4 + 3 * x);
}

/// Mie series for drops of 10 um at 0.55 um, the share a steradian every 3 degrees, without the peak within 2 degrees of straight on.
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

float3 cloudLight(Air a, float3 p, float3 dir, Matter c, float fine, float dither) {
    float3 s = a.sun_direction.xyz, n = normalize(p);
    float3 right = normalize(cross(n, abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0))), ahead = cross(n, right);
    float d = max(fine, 0.15);
    float3 rise = float3(Matter.at(p + right * d, d).past, Matter.at(p + ahead * d, d).past, Matter.at(p + n * d, d).past) - Matter.at(p, d).past;
    float3 side = -normalize(right * rise.x + ahead * rise.y + n * rise.z + n * 1e-5);
    float sunny = saturate(dot(n, s)), lid = sunny * sunny;
    float m = lerp(max(dot(side, s), 0.02), sunny, lid), high = dot(side, n);

    float3 light = sunAt(a, p);
    if (any(light > 0)) {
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
        float once = dropPhase(towards) * exp(-0.5 * all);
        float wide = hgPhase(0.58, towards) * (exp(-0.118 * all) - exp(-0.5 * all));
        float straight = exp(-0.118 * near), x = 0.118 * c.depth;
        float through = (2 + 3 * m + (2 - 3 * m) * exp(-x / m)) / (4 + 3 * x);
        float even = 2 * m * (1 - through) + 3 * m * m * (1 - straight) + 2.29 * m * (straight - through) * lerp(-dot(dir, side), 1, lid);
        light *= once + 1.1 * m / (m + 0.1) * (wide + max(even, 0) / (4 * PI) * exp(-0.118 * far) * (1 - exp(-1.5 * c.depth)));
    }
    float before = cloudsAlong(p, side, 0, 0.6, 2, dither, max(fine, 0.2));
    return light + domeAt(a, p) / PI * sentBack(0.67, c.depth) * (0.75 + 0.25 * high) * (0.4 + 0.6 * exp(-0.118 * before));
}

float hidden(float c) {
    float a = c / sqrt((1 - c * c) * world.sea.w);
    return a < 1.6 ? (1 - 1.259 * a + 0.396 * a * a) / (3.535 * a + 2.181 * a * a) : 0;
}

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
    float unseen = hidden(cos_v) + hidden(max(dot(n, s), 0.01));
    float3 light = sun * shade * fresnel * slopes / (4 * cos_v * pow(up, 4) * (1 + unseen)) * saturate(dot(n, s) * 20);
    float3 mirror = normalize(reflect(dir, n) + n * 1.5 * sqrt(world.sea.w));
    float3 open = skyFrom(a, p, mirror);
    float glance = 0.02 + 0.98 * pow(1 - max(cos_v, 0.25 * sqrt(world.sea.w) + cos_v), 5);
    light += open * glance;
    light += world.sea.rgb / PI * (sun * shade * saturate(dot(n, s)) + domeAt(a, p)) * (1 - glance);
    return light;
}

struct Sightline {
    float3 eye;
    float3 dir;
    float3 sun;
    float up;
    float2 air;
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

    float lowest() { return world.air.camera_radius * sqrt(max(1 - up * up, 0)); }

    float2 within(float radius) {
        float r = world.air.camera_radius;
        float2 t = r > radius ? across(r, up, radius) : float2(0, distanceOut(r, up, radius));
        return lands ? float2(t.x, distanceToGround(world.air.ground_radius, r, up)) : t;
    }

    float height(float t) {
        float r = world.air.camera_radius, ground = world.air.ground_radius;
        float rise = (r - ground) * (r + ground) + t * (t + 2 * r * up);
        return rise / (sqrt(max(rise + ground * ground, 0)) + ground);
    }
};

void iceAt(inout Scattering seen, Air a, Sightline l, float t) {
    float3 p = l.at(t);
    float3 n = normalize(p);
    float much = max(Forecast.over(n).second.z - lerp(1.8, -0.6, world.cirrus.y), 0);
    float depth = world.cirrus.x * much * exp(1.2 * much);
    float hides = 1 - exp(-0.5 * depth / max(abs(dot(n, l.dir)), 0.05));
    float m = max(dot(n, l.sun), 0.02);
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
                        through(seen, a, from, l.dir, done * dt, 1, sunPast(from + 0.5 * done * dt * l.dir, l.sun, 24, dither, 0.5));
                    }
                }
                if (!l.lands) through(seen, a, l.at(shell.y), l.dir, l.air.y - shell.y, 16);
            }
            if (l.lands) seen.light += seen.transmittance * seaAt(a, l.at(l.air.y), l.dir, dither, max(l.air.y * world.cirrus.w, 0.1));
        }
        float3 light = seen.light * sky.top_illuminance;
        if (!l.lands && dot(dir, sky.sun_direction.xyz) > cos(SUN_RADIUS)) light += sunDisc(sky.top_illuminance * seen.transmittance);
        float3 off = dir - world.pane.xyz;
        return light + world.pane_light.rgb * pow(1 + dot(off, off) * world.pane.w, -2);
    }
};
