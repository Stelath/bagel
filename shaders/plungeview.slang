// A plunging wave (src/render/plunge.zig) over the shaded sea: each sightline marched to its surface, on through its water to the
// other side, and off it into the tube again. Its colour is the way light goes through it, from the sun and the sky in at the
// back of the wave to the eye; its ripples lie on the water itself, which the flow draws out into streaks.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import watermedium;
import waterlight;
import seawaves;
import froth;
import plunge;

ConstantBuffer<View> view;
ConstantBuffer<Water> water;
ConstantBuffer<Sea> sea;
Texture3D<float> gap; // units to the surface, less than 0 in the water
Texture3D<float> label; // the mark of the water there
SamplerState linearClamp;
Texture2D<float4> speckle;
Texture2D<float4> scene; // the picture before any water, and its depth, reversed
Texture2D<float> depth;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position { return fullScreen(vid); }

/// Metres to the surface from `q`, a place in the wave, less than 0 in the water.
float gapAt(float3 q) {
    float d = gap.SampleLevel(linearClamp, cellOf(q, FINER), 0);
    // Past the texture there is air above, and water all the way down.
    return sea.plunge.at.w * (d + max(q.y - TOP, 0) - max(LOW - q.y, 0));
}

/// Which water is at `p`: metres along the still sea to where it once lay.
float marked(float3 p) { return label.SampleLevel(linearClamp, cellOf(inWave(sea.plunge, p), 1), 0) * sea.plunge.at.w; }

/// The way out of the water at `p`, in the world. `reach` metres to each side tell it.
float3 facing(float3 p, float reach) {
    float3 g;
    [unroll] for (uint i = 0; i < 3; i++) {
        float3 e = reach * float3(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0);
        g[i] = gapAt(inWave(sea.plunge, p + e)) - gapAt(inWave(sea.plunge, p - e));
    }
    return normalize(g);
}

/// Metres along `ray` from `p` to the surface, looking from the air (`side` 1) or from the water (-1), or `far` if none is met.
/// The slices know nothing of their neighbours, so what they say is shortened.
float reach(float3 p, float3 ray, float from, float far, float side, uint steps) {
    float s = from;
    float before = from;
    [loop] for (uint i = 0; i < steps && s < far; i++) {
        float d = side * gapAt(inWave(sea.plunge, p + s * ray));
        if (d < 0.001) {
            // Between the last two.
            float low = before;
            [unroll] for (uint k = 0; k < 5; k++) {
                float mid = 0.5 * (low + s);
                if (side * gapAt(inWave(sea.plunge, p + mid * ray)) < 0.001) s = mid; else low = mid;
            }
            return s;
        }
        before = s;
        s += max(0.65 * d, 0.004 + 0.002 * s);
    }
    return far;
}

/// How much of `metres` along `way` from `p` lies in the water, looked at closer the nearer it is.
float under(float3 p, float3 way, float metres) {
    float sum = 0;
    float from = 0;
    [unroll] for (uint k = 0; k < 6; k++) {
        float to = metres * float(1u << k) / 32;
        float d = gapAt(inWave(sea.plunge, p + 0.5 * (from + to) * way));
        sum += (to - from) * saturate(0.5 - d / (to - from));
        from = to;
    }
    return sum;
}

/// How high the water stands over its smooth shape where its place in still water is `m`, metres, and the slope of that: ripples of
/// the wind, all ways, that the flow has since drawn out. Those smaller than `pixel` metres are left out.
float3 rippled(float2 m, float pixel) {
    static const float SIZE[4] = { 0.83, 0.31, 0.115, 0.043 };
    static const float HIGH[4] = { 0.03, 0.017, 0.008, 0.003 };
    float3 sum = 0;
    [unroll] for (uint i = 0; i < 4; i++) {
        float kept = 1 - smoothstep(0.25, 1, pixel / SIZE[i]);
        if (kept <= 0) continue;
        // Each size turned against the last, so that their cells do not lie on one another. Worked out here: a sampler's own
        // steps between two texels are coarse enough to be seen in what the water mirrors.
        float2x2 turn = float2x2(cos(0.9 * float(i)), -sin(0.9 * float(i)), sin(0.9 * float(i)), cos(0.9 * float(i)));
        float2 q = mul(turn, m) / SIZE[i] + 17.3 * float(i);
        int2 c = int2(floor(q));
        float2 f = q - floor(q);
        float2 u = f * f * f * (f * (f * 6 - 15) + 10);
        float2 du = 30 * f * f * (f * (f - 2) + 1);
        int2 side = int(NOISE_SIDE) - 1;
        float4 v = float4(speckle.Load(int3(c & side, 0))[i], speckle.Load(int3((c + int2(1, 0)) & side, 0))[i], speckle.Load(int3((c + int2(0, 1)) & side, 0))[i], speckle.Load(int3((c + 1) & side, 0))[i]);
        float2 slope = du * float2(lerp(v.y - v.x, v.w - v.z, u.y), lerp(v.z - v.x, v.w - v.y, u.x));
        sum += kept * HIGH[i] * float3(lerp(lerp(v.x, v.y, u.x), lerp(v.z, v.w, u.x), u.y) - 0.5, mul(slope, turn) / SIZE[i]);
    }
    return sum;
}

/// What a metre of the lip's water throws out of the way of light, where it is fullest of air.
static const float BUBBLES = 6;

struct Face {
    float3 n; // the way out of the water, with its ripples
    float airy; // 0 to 1, how full of air the water behind it is
};

/// The surface at `p`, `pixel` metres of which are seen as one.
Face faceAt(float3 p, float pixel) {
    Plunge w = sea.plunge;
    float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
    float3 smooth_n = facing(p, max(0.03, pixel));
    float3 along = normalize(cross(smooth_n, crest));
    float3 across = cross(along, smooth_n);
    // The marks of the water on both sides: how far it has been drawn out, and with it its ripples.
    float e = max(0.07, pixel);
    float2 m = float2(marked(p), dot(p.xz, crestWay(w)));
    float2 by_along = float2((marked(p + e * along) - marked(p - e * along)) / (2 * e), dot(along, crest));
    float2 by_across = float2((marked(p + e * across) - marked(p - e * across)) / (2 * e), dot(across, crest));
    float2 slope = rippled(m, pixel).yz;
    Face o;
    o.n = normalize(smooth_n - dot(slope, by_along) * along - dot(slope, by_across) * across);
    // What went over with the lip has been beaten up on its way, the more the nearer its edge.
    float torn = smoothstep(1.3, 0.3, abs(m.x / w.at.w - THROWN_MARK)) * smoothstep(60, 86, inWave(w, p).z);
    o.airy = torn * saturate(0.6 + 25 * rippled(m * float2(0.5, 1) + 5, pixel).x);
    return o;
}

/// What stands beyond the wave along `ray`: the picture before the water where the screen has it, else the sky, and below the
/// horizon a sea that mirrors it.
float3 beyond(float3 p, float3 ray) {
    float3 up = float3(0, 1, 0);
    if (ray.y < 0.01) {
        float f = fresnelSchlick(saturate(-ray.y), float3(0.02)).x;
        float3 body = inScattered(water, 100, sky.sun_illuminance.rgb * saturate(sky.sun_direction.y) + skyIrradiance(up));
        return lerp(body, skyDiffuse(normalize(float3(ray.x, max(-ray.y, 0.02), ray.z)), false), max(f, smoothstep(-0.05, 0.01, ray.y)));
    }
    float4 c = mul(view.view_proj, float4(p + 1000 * ray, 1));
    if (c.w > 0) {
        float2 px = toPixel(view, c);
        if (all(px > 1) && all(px < view.size - 1) && depth.Load(int3(int2(px), 0)) <= 0) return scene.SampleLevel(linearClamp, px / view.size, 0).rgb;
    }
    return skyDiffuse(ray, false);
}

/// The light that comes from the water at `p` along -`ray`, where `ray` has just gone in, and from what is behind it. `airy` as in
/// `Face`, `pixel` metres are seen as one.
float3 within(float3 p, float3 ray, float airy, float pixel, uint steps, uint looks) {
    static const float FAR = 14;
    float path = reach(p, ray, 0.02, FAR, -1, steps);
    float3 lost = water.absorption.rgb + water.scattering.rgb;
    // Most of what the water scatters goes on nearly as before, so the light deep down has lost less than a straight ray.
    float3 dims = water.absorption.rgb + 0.35 * water.scattering.rgb;
    float mean = max(min(lost.r, min(lost.g, lost.b)), 1e-3);
    float most = 1 - exp(-mean * path);
    float3 sunward = -refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR);
    float3 sun = 0.96 * sky.sun_illuminance.rgb * thrown(dot(sunward, ray));
    float3 around = skyIrradiance(float3(0, 1, 0)) * 2 / (4 * PI);
    float3 sum = 0;
    [loop] for (uint i = 0; i < looks; i++) {
        // As many metres apart as the light from there is worth.
        float s = -log(1 - (float(i) + 0.5) / float(looks) * most) / mean;
        float3 q = p + s * ray;
        sum += exp(mean * s - lost * s) * (sun * exp(-dims * under(q, sunward, 6)) + around * exp(-dims * 1.2 * under(q, float3(0, 1, 0), 4)));
    }
    float3 light = water.scattering.rgb * sum * most / (mean * float(looks));
    if (path < FAR) {
        float3 out_at = p + path * ray;
        Face back = faceAt(out_at, max(pixel, 0.02));
        float3 on = refract(ray, -back.n, IOR);
        // Past the angle at which none gets out it sees more of the same water.
        float kept = dot(on, on) < 0.5 ? 1 : fresnelSchlick(saturate(dot(on, back.n)), float3(0.02)).x;
        float3 deep = inScattered(water, 100, sky.sun_illuminance.rgb * 0.3 + 2 * PI * around);
        // The far side is as rough as this one, on scales too small to follow: what stands beyond is blurred.
        float3 clear = kept < 1 ? lerp(beyond(out_at, on), skyIrradiance(on) / PI, lerp(0.5, 0.95, airy)) : 0;
        // Bubbles let light through that comes from anywhere behind.
        float white = 1 - exp(-BUBBLES * airy * path);
        float3 lit = 0.5 / PI * (skyIrradiance(back.n) + sky.sun_illuminance.rgb * saturate(dot(back.n, sky.sun_direction.xyz)));
        light = lerp(light + exp(-lost * path) * lerp(clear, deep, kept), lit * exp(-water.absorption.rgb * (path + 0.3)), white);
    }
    return light;
}

/// Light that comes along -`ray` to `p` in the air of the tube: off its other side, or in through its mouth.
float3 inTube(float3 p, float3 ray) {
    float s = reach(p, ray, 0.05, 14, 1, 40);
    if (s >= 14) return beyond(p, ray);
    float3 at = p + s * ray;
    Face face = faceAt(at, max(0.02, 0.02 * s));
    float f = fresnelSchlick(saturate(dot(face.n, -ray)), float3(0.02)).x;
    return (1 - f) * within(at, refract(ray, face.n, 1 / IOR), face.airy, 0.05, 16, 3) + f * skyDiffuse(normalize(reflect(ray, face.n) * float3(1, 0, 1) + float3(0, 0.3, 0)), false);
}

struct Out {
    float4 colour : SV_Target;
    float depth : SV_Depth;
};

[shader("fragment")]
Out fs_main(float4 position : SV_Position) {
    Plunge w = sea.plunge;
    float3 ray = viewRay(view, position.xy);
    float3 eye = view.eye.xyz;
    // Where the sightline is in the wave at all.
    float3 q = inWave(w, eye);
    float3 dq = wayInWave(w, ray);
    float3 low = float3(0.05, LOW, 1);
    float3 high = float3(2 * PI - 0.05, 1.1, 400);
    float3 a = (low - q) / dq;
    float3 b = (high - q) / dq;
    float3 near = min(a, b);
    float3 far = max(a, b);
    float from = max(max(near.x, max(near.y, near.z)), view.near);
    float behind = view.near / max(depth.Load(int3(int2(position.xy), 0)) * dot(ray, view.ray_z.xyz), 1e-9);
    float to = min(min(min(far.x, min(far.y, far.z)), behind), 400);
    if (from >= to) discard;
    float s = reach(eye, ray, from, to, 1, 200);
    if (s >= to) discard;
    float3 p = eye + s * ray;
    float pixel = s / view.proj_px;
    Face face = faceAt(p, pixel);
    float3 n = face.n;
    if (dot(n, ray) > -0.02) n = normalize(n - (dot(n, ray) + 0.02) * ray);
    float f = fresnelSchlick(saturate(-dot(n, ray)), float3(0.02)).x;
    float3 colour = (1 - f) * within(p, refract(ray, n, 1 / IOR), face.airy, pixel, 48, 8) + f * inTube(p, reflect(ray, n));
    Out o;
    o.colour = float4(seenThrough(airTo(p), colour), 1 + water.responsive);
    o.depth = view.near / max(s * dot(ray, view.ray_z.xyz), 1e-6);
    return o;
}
