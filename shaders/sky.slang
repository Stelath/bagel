// The seam for the sky and haze. Shading reaches the sky only through skyRadiance, skyIrradiance and applyHaze,
// which read the tables of Hillaire 2020 (air.slang) that src/render/sky.zig builds from the environment.
//
// This file is the only one with global parameters among those the shading shaders import, and Slang lays
// out imported globals after the importing file's own, so its bindings come last in every pipeline that
// imports it (`sky.bindings` in src/render/sky.zig). skyIrradiance and applyHaze between them use the sky's three,
// shadow.slang's sunVisibility the sun shadows' three after them, giAt the indirect light's two after those, and
// lighting.slang's `shade` calls all of them, so every pipeline that shades uses every binding, as WebGPU's
// automatic layouts need.
import shared;
import air;

// The indirect light's variants see the weather's sky as the cloud map's means: their cones gather it broadly.
#if defined(MEAN_CLOUDS) && !defined(WEATHER)
#define WEATHER
#endif

/// Mirrored by `shared.Sky` in src/render/shared.zig. Illuminance in `light_unit`s (src/render/renderer.zig) of
/// lux, radiance in the same per steradian.
struct Sky {
    float4x4 view_proj; // the frame's, which the haze volume follows
    float4 eye; // xyz world space, w temporal phase
    float4 sun_direction; // xyz: unit vector towards the sun, w: tree height at unit scale
    float4 sun_illuminance; // rgb: on a surface facing the sun, at the camera
    float4 ground_albedo; // rgb, w per-instance foliage variation
    float top_illuminance; // the sun's outside the atmosphere, which the tables are per unit of
    float ground_radius; // km
    float camera_radius; // km, as the sky-view table was built for
    float fog_shadow_range;
    // The weather's, read by the variants built with WEATHER defined, which are drawn only while there is any.
    float4 cloud; // x the cover, y the optical depth of the thickest cloud, z the layer's height in metres, w the sun's mean share through it
    float4 cloud_drift; // xy the clouds' drift in metres, wrapped by the tile; z the share of the map covered, w the covered part's mean optical depth
    float4 fog; // xyz as fogDepth's, w the wetness
    float4 mist; // xyz as fogDepth's, w the height of the cloud volume
    float4 even; // rgb Environment.evenField: what lights the air under cloud and the fog
};

ConstantBuffer<Sky> sky;
// air.slang's SKY_SIZE: the sky-view table, the irradiance table, then the haze's HAZE_LAYERS layers of rgb
// in-scattered light, a mean transmittance
Texture2D<float4> sky_tables;
SamplerState sky_sampler; // linear, clamped to the edges

/// The sun's shadows, mirrored by `shadow.Params` in src/render/shadow.zig and read by shadow.slang.
struct ShadowParams {
    float4x4 proj[4]; // cascade k's: x and y -1 to 1 across its square, z 1 nearest the sun
    float4 cascade[4]; // x metres per texel, y metres of depth, z 1 / texels a side
    float4 ground; // the terrain's layer: xy world x and z of its corner, z metres per texel, w texels a side
    float4 ground_depth; // x the height at depth 0, y depth per metre, z metres added to a receiver's height
    float2 screen; // the scene's pixels
    uint count; // cascades to read, 0 without shadows
    uint terrain; // 1 when the terrain's layer is to be read
    uint tint; // 1 tints each cascade's light
    uint frame; // with temporal anti-aliasing, changing every frame; 0 without it
    uint _pad0, _pad1;
};

ConstantBuffer<ShadowParams> shadow;
DepthTexture2DArray shadow_maps; // a layer per cascade, then the terrain's shadow heights
SamplerComparisonState shadow_compare; // linear, clamped to the edges, lit where the reference is greater or equal

/// Irradiance from the sky and the ground, not the sun, on a surface facing `normal` (unit, world space).
float3 skyIrradiance(float3 normal) {
    float2 uv = irradianceUv(normal, sunAzimuth(sky.sun_direction.xyz));
    float2 at = float2(uv.x * IRRADIANCE_SIZE / SKY_SIZE.x, (SKY_VIEW_SIZE.y + uv.y * IRRADIANCE_SIZE) / SKY_SIZE.y);
    return sky_tables.SampleLevel(sky_sampler, at, 0).rgb * sky.top_illuminance;
}

/// Radiance arriving at the camera from the sky along `direction` (unit, world space), but the sun's disc: the
/// sky-view table, and the ground below the horizon lit by the sun and the sky.
float3 skyDiffuse(float3 direction, bool volume = true) {
    float l = length(direction.xz);
    float c = l > 1e-6 ? dot(direction.xz / l, sunAzimuth(sky.sun_direction.xyz)) : 1;
    float2 uv = skyViewUv(sky.ground_radius, sky.camera_radius, direction.y, c);
    float4 t = sky_tables.SampleLevel(sky_sampler, uv * float2(SKY_VIEW_SIZE) / float2(SKY_SIZE), 0);
#ifdef WEATHER
    return cloudy(t.rgb * sky.top_illuminance + t.a * sky.ground_albedo.rgb / PI * skyIrradiance(float3(0, 1, 0)), direction, volume);
#else
    return t.rgb * sky.top_illuminance + t.a * sky.ground_albedo.rgb / PI * skyIrradiance(float3(0, 1, 0));
#endif
}

/// skyDiffuse, and the sun's disc.
float3 skyRadiance(float3 direction) {
    float dip = horizonDip(sky.ground_radius, sky.camera_radius);
    float3 radiance = skyDiffuse(direction);
    if (direction.y >= -dip && dot(direction, sky.sun_direction.xyz) > cos(SUN_RADIUS)) {
        // shortcut: a flat disc without limb darkening, scaled down to fit well inside the 16-bit float target
        // with its colour kept; darken its limb when the sun is seen through a telescope or bloom spreads it.
        float solid_angle = 4 * PI * sin(SUN_RADIUS / 2) * sin(SUN_RADIUS / 2);
        float3 disc = sky.sun_illuminance.rgb / solid_angle;
#ifdef WEATHER
        float cover, tau;
        disc *= cloudSeen(direction, cover, tau) ? 1 - cover * (1 - exp(-tau / direction.y)) : 1;
#endif
        radiance += disc * min(1, 30000 / max(max(disc.r, disc.g), max(disc.b, 1e-6)));
    }
#ifdef WEATHER
    radiance = applyFog(radiance, direction, 1e6);
#endif
    return radiance;
}

/// `applyHaze` when the caller already projected `world_position` through `sky.view_proj` to `uv`.
float3 applyHazeUv(float3 colour, float3 world_position, float2 uv, float shade = 0) {
    // Layer k holds the haze over HAZE_KM ((k + 1) / HAZE_LAYERS)^2 km, so s is k + 1 there.
    float3 to = world_position - sky.eye.xyz;
    float d = length(to);
    float s = sqrt(d / (HAZE_KM * 1000)) * HAZE_LAYERS;
    float k = clamp(floor(s) - 1, 0, HAZE_LAYERS - 2);
    float4 near = sky_tables.SampleLevel(sky_sampler, hazeUv(uv, uint(k)), 0);
    float4 far = sky_tables.SampleLevel(sky_sampler, hazeUv(uv, uint(k) + 1), 0);
    // Short of the first layer, haze grows linearly with distance, as in the reference.
    float4 h = s < 1 ? lerp(float4(0, 0, 0, 1), near, s * s) : lerp(near, far, saturate(s - 1 - k));
#ifdef WEATHER
    return applyFog(colour * h.a + underCloud(h.rgb * sky.top_illuminance, h.a), to / max(d, 1e-6), d, shade);
#else
    return colour * h.a + h.rgb * sky.top_illuminance;
#endif
}

/// `colour`, the radiance leaving `world_position` towards the camera, as the camera sees it through the air: the
/// haze volume at the point's place on screen, its layers blended by hand by distance, fading to nothing at the eye.
float3 applyHaze(float3 colour, float3 world_position, float shade = 0) {
    float4 clip = mul(sky.view_proj, float4(world_position, 1));
    float2 uv = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
    return applyHazeUv(colour, world_position, uv, shade);
}

#ifdef WEATHER
/// The cloud layer (src/render/clouds.zig's map), fog and mist, in the variants built with WEATHER defined.

static const float CLOUD_TILE = 6000; // clouds.tile, metres
static const float CLOUD_EDGE = 0.3; // Weather.cloud_edge

/// Light the air scattered towards the camera, `inscattered` in clear weather, under the clouds: the sun's share of it,
/// and the even field for the rest, over the air's opacity 1 - `transmittance`.
float3 underCloud(float3 inscattered, float transmittance) {
    // Uniform early outs here and below leave each part of the weather costing only while it is there.
    if (sky.cloud.w >= 1) return inscattered;
    return inscattered * sky.cloud.w + (1 - transmittance) * (1 - sky.cloud.w) * sky.even.rgb;
}

float hgPhase(float g, float c) {
    return (1 - g * g) / (4 * PI * pow(1 + g * g - 2 * g * c, 1.5));
}

/// `colour`, seen over `length` metres along unit `dir` from the eye through the fog and the mist, which the sun lights
/// by its share through the clouds, half evenly and half through a forward lobe, and the even field.
/// `shade` is the fraction of the scattering path in shadow.
float3 applyFog(float3 colour, float3 dir, float length, float shade = 0) {
    if (sky.fog.x <= 0 && sky.mist.x <= 0) return colour;
    float mist = fogDepth(sky.mist, sky.eye.xyz, dir, length);
    if (mist > 0 && sky.fog_shadow_range > 0) {
        // Sky rays have a nominal million-metre endpoint. Sample the
        // illuminated valley inside the mist, not that distant endpoint.
        float reach = min(420, sky.mist.z / max(dir.y, 0.01));
        float2 mid = sky.eye.xz + dir.xz * min(length * 0.5, reach);
        mist *= 0.55 + 0.9 * valueNoise(mid / 170, 1024, 63);
    }
    float t = exp(-fogDepth(sky.fog, sky.eye.xyz, dir, length) - mist);
    float3 sun = sky.sun_illuminance.rgb * sky.cloud.w * lerp(1 / (4 * PI), hgPhase(0.7, dot(dir, sky.sun_direction.xyz)), 0.5);
    // Low aerosol densities scatter mostly skylight. Dense fog approaches
    // the diffuse field under the cloud layer.
    float haze = 1 - smoothstep(0.00045, 0.003, sky.fog.x + sky.mist.x);
    float3 air = lerp(sky.even.rgb, skyIrradiance(float3(0,1,0)) / PI * float3(0.43,0.70,1.08), haze * 0.95);
    return colour * t + (1 - t) * (air * (1 - 0.45 * shade) + sun * (1 - 0.79 * haze) * (1 - shade));
}

/// The cloud map at `at` metres in the tile's frame, wrapped: r the shape, g the detail.
float4 cloudTexel(float2 at) {
    return sky_tables.SampleLevel(sky_sampler, (float2(1, CLOUD_ROW + 1) + frac(at / CLOUD_TILE) * CLOUD_TEXELS) / float2(SKY_SIZE), 0);
}

/// `Weather.cloudAt`: at shape value `v`, x the share covered, y the optical depth straight through the covered part.
float2 cloudAt(float v) {
    float th = (1 - sky.cloud.x) * (1 + CLOUD_EDGE) - CLOUD_EDGE;
    float x = saturate((v - th) / CLOUD_EDGE);
    return float2(x * x * (3 - 2 * x), sky.cloud.y * (0.05 + 0.95 * saturate((v - th) / max(1 - th, 1e-3))));
}

/// The sun's share through the clouds above `position`, read from the map where the sun's ray meets the layer.
float cloudShadow(float3 position) {
    if (sky.cloud.x <= 0) return 1;
    float3 l = sky.sun_direction.xyz;
    float mu = max(l.y, 0.05);
    float2 c = cloudAt(cloudTexel(position.xz + l.xz / mu * (sky.cloud.z - position.y) - sky.cloud_drift.xy).r);
    return 1 - c.x + c.x * exp(-c.y / mu);
}

/// Two-stream diffuse transmission through optical depth `tau` of cloud: `Weather.diffuseThrough`.
float diffuseThrough(float tau) {
    return 1 / (1 + 0.75 * 0.15 * tau);
}

/// The air's transmittance between heights `from` and `to` metres along a direction rising by `rise`, in closed form
/// over the default atmosphere's exponential Rayleigh and Mie layers.
/// shortcut: the default atmosphere's coefficients; read the game's when games change the air.
float3 airThrough(float from, float to, float rise) {
    float3 rayleigh = float3(5.802e-6, 13.558e-6, 33.1e-6) * 8000 * (exp(-from / 8000) - exp(-to / 8000));
    float mie = (3.996e-6 + 4.4e-6) * 1200 * (exp(-from / 1200) - exp(-to / 1200));
    return exp(-(rayleigh + mie) / rise);
}

/// How far along the layer's map gives way to its means: from 2 km, wholly by 30 km, where its texels are far below a
/// pixel and a flat layer would draw streaks.
float cloudFar(float t) {
    return smoothstep(2000, 30000, t);
}

/// Where unit `dir` from the eye meets the layer, its cover and optical depth there (true): detail, read at a smaller
/// scale, wears the edges and mottles the thickness, and both blend towards the map's means with `cloudFar`.
/// shortcut: the layer is seen from below only; draw its top when cameras fly above it.
bool cloudSeen(float3 dir, out float cover, out float tau) {
    cover = 0;
    tau = 0;
    if (sky.cloud.x <= 0 || dir.y <= 1e-3 || sky.eye.y >= sky.cloud.z) return false;
#ifdef MEAN_CLOUDS
    cover = sky.cloud_drift.z;
    tau = sky.cloud_drift.w;
#else
    float t = (sky.cloud.z - sky.eye.y) / dir.y;
    float2 at = sky.eye.xz + t * dir.xz - sky.cloud_drift.xy;
    // The detail's texels fall below a pixel from a few km: it fades out there.
    float detail = lerp(cloudTexel(at * 4.7).g, 0.5, smoothstep(1500, 6000, t));
    // Two more samples along the rising view ray give the bank an upper
    // silhouette. Keep the layer base anchored to the shadow field.
    float shape = cloudTexel(at).r;
    float2 rise = dir.xz * (78 / max(dir.y, 0.22));
    float shoulder = cloudTexel(at + rise).r;
    float upper = max(shoulder - 0.13, cloudTexel(at + 2 * rise).r - 0.28);
    float2 c = cloudAt(max(shape, upper) + 0.32 * (detail - 0.5));
    float far = cloudFar(t);
    cover = lerp(c.x, sky.cloud_drift.z, far);
    // A thin bright rim at the silhouette, deepening into the cloud.
    float column = saturate((shape + shoulder) * 0.75 - 0.32);
    tau = lerp(c.y * (0.32 + 0.88 * column) * (0.6 + 0.8 * detail), sky.cloud_drift.w, far);
#endif
    return true;
}

#ifndef MEAN_CLOUDS
// Use the shadow map's weather field for the footprint of the volume.
// The base is flat, while the higher layers erode into rounded towers.
float bankDensity(float2 at, float h) {
    // Interpolate independent slices with height so detail closes over
    // the tops instead of extruding vertical streaks from the weather map.
    float slice = h * 3.5;
    float2 p = at * 2.2 + floor(slice) * float2(1220, 2170);
    float2 billow = lerp(cloudTexel(p).rg, cloudTexel(p + float2(1220, 2170)).rg,
                        smoothstep(0, 1, frac(slice))) - 0.5;
    float2 field = cloudTexel(at + billow * 92 + h * float2(65,-30)).rg;
    float erosion = cloudTexel(at * 6.1 + billow.yx * 220 + h * float2(410,510)).g;
    float fringe = cloudTexel(at * 13 + field.yx * 330 + h * float2(267,128)).g;
    float profile = 0.49 * h * h + 0.12 * (1 - smoothstep(0, 0.15, h));
    float v = field.x + 0.13 * (field.y - 0.5) + dot(billow, float2(0.22,0.09))
                    - profile - 0.13 * (erosion - 0.5) - 0.075*(fringe-0.5);
    float2 c = cloudAt(v);
    return c.x * c.y * smoothstep(0, 0.08, h) * (1 - smoothstep(0.76, 1, h));
}

// Front-to-back integration through the layer. Estimate the sunlight seen
// at each contributing point along the same sun vector as the land.
float3 cloudVolume(float3 clear, float3 dir, float3 air) {
    float thick = sky.mist.w;
    float mu = max(dir.y, 0.035);
    float distance = (sky.cloud.z - sky.eye.y) / mu;
    float2 start = sky.eye.xz + dir.xz * distance - sky.cloud_drift.xy;
    float2 ray = dir.xz * (thick / mu);
    float3 sun = sky.sun_direction.xyz;
    float2 toSun = sun.xz * (thick / max(0.24, sun.y));
    float3 day = sky.sun_illuminance.rgb * max(sun.y, 0) / PI;
    float3 ambient = skyIrradiance(float3(0,1,0)) / PI;
    // A higher, thinner layer stretches the weather field into wisps.
    // The lower bank still occludes it through the integrated transmittance.
    float2 cirrus = (start + 2.6 * distance * dir.xz) * float2(0.23, 0.68);
    float2 curl = cloudTexel(cirrus * 0.37).gr - 0.5;
    float2 streak = cloudTexel(cirrus + 370 * curl).rg;
    float veil = smoothstep(0.55, 0.97, streak.x + 0.16 * (streak.y - 0.5));
    clear = lerp(clear, ambient + 0.64 * day, 0.065 * veil * smoothstep(0.12,0.34,mu));
    float silver = 0.18 * hgPhase(0.65, dot(dir, sun));
    float trans = 1;
    float3 scatter = 0;
    // Interleave samples along the ray. A regular march leaves visible
    // horizontal bands in low banks where a step crosses several cells.
    float offset = frac(0.5 + sky.eye.w * 0.6875);
    const int steps = 28;
    [loop] for (int i=0; i<steps; ++i) {
        float h = (float(i) + offset) / float(steps);
        float2 p = start + h * ray;
        float density = bankDensity(p,h);
        if (density < 0.001) continue;
        float remain = 1-h;
        float shadow = remain * (0.3 * density + 0.45 * bankDensity(p + toSun*remain*0.30,h+remain*0.30)
                                + 0.25 * bankDensity(p + toSun*remain*0.70,h+remain*0.70));
        float optical = shadow / max(sun.y,0.24);
        float beam = exp(-0.85 * optical);
        float diffuse = exp(-0.19 * optical);
        float3 light = ambient * (0.40 + 0.68*h) + day * (0.09 + 0.34*diffuse + (0.48+silver)*beam);
        float alpha = 1 - exp(-density / (mu * float(steps)));
        scatter += trans * alpha * light;
        trans *= 1 - alpha;
        if (trans < 0.005) break;
    }
    float3 through = airThrough(sky.eye.y, sky.cloud.z, mu) * smoothstep(0.045,0.27,dir.y);
    return lerp(air, scatter + trans * clear, through);
}
#endif

/// `clear`, the clear sky's radiance along unit `dir`, under the clouds: the air before them lit as `underCloud` says,
/// then the layer, its base lit by the sun through it diffusely (darker where thicker, brighter where the light enters
/// through less), by single scattering forward through its thin parts (the silver lining) and by the ground's light it
/// reflects, over the clear sky seen through its gaps; faded into the air towards the horizon.
float3 cloudy(float3 clear, float3 dir, bool volume) {
    if (sky.cloud.x <= 0) return clear;
    float3 air = clear * sky.cloud.w + (1 - sky.cloud.w) * sky.even.rgb;
#ifndef MEAN_CLOUDS
    if (volume && sky.mist.w > 0 && dir.y > 0.045 && sky.eye.y < sky.cloud.z) return cloudVolume(clear,dir,air);
#endif
    float cover, tau;
    if (!cloudSeen(dir, cover, tau)) return dir.y > 0 && sky.eye.y >= sky.cloud.z ? clear : air;
    float3 l = sky.sun_direction.xyz;
    float ms = max(l.y, 0.05);
    float mv = dir.y;
#ifdef MEAN_CLOUDS
    float lit = tau;
#else
    float t = (sky.cloud.z - sky.eye.y) / mv;
    float2 at = sky.eye.xz + t * dir.xz - sky.cloud_drift.xy;
    float2 c = cloudAt(cloudTexel(at + l.xz / max(l.y, 0.3) * 200).r);
    float lit = lerp(0.32 * tau + 0.68 * c.x * c.y, sky.cloud_drift.w, cloudFar(t));
#endif
    float3 e = sky.sun_illuminance.rgb;
    float3 base = e * ms * max(diffuseThrough(lit) - exp(-lit / ms), 0) / PI;
    // Single scattering in a thin part, as through a thin blob at any angle: a slab's would vanish for a low sun, but
    // a cloud's edges are thin every way.
    base += e * hgPhase(0.8, dot(dir, l)) * tau * exp(-tau);
    // The ground beneath lies in the cloud's own shadow.
    float shadowed = 1 - cover + cover * exp(-tau / ms);
    base += sky.ground_albedo.rgb / PI * (skyIrradiance(float3(0, 1, 0)) + e * ms * shadowed) * (1 - diffuseThrough(tau));
    float alpha = cover * (1 - exp(-tau / mv));
    // Towards the horizon the layer fades into the air before it, which its far side would stand in.
    float3 through = airThrough(sky.eye.y, sky.cloud.z, mv) * smoothstep(0, 0.2, mv);
    return (1 - through) * air + through * (alpha * base + (1 - alpha) * clear);
}
#endif

ConstantBuffer<Gi> gi; // src/render/gi.zig's
// Per gathered texel (`gi.factor` scene pixels a side), rgb the irradiance the indirect light's cones gathered, both
// sides' for foliage; a the distance from the eye (negative for two-sided surfaces)
Texture2D<float4> gi_light;

/// The share of the open sky's irradiance `open` that the gathered irradiance kept, by luminance: it scales the sky's
/// specular, which the cones do not gather.
float giKept(float3 gathered, float3 open) {
    float3 w = float3(0.2126, 0.7152, 0.0722);
    return saturate(dot(gathered, w) / max(dot(open, w), 1e-6));
}

/// `giAt` when the caller already projected `position` through `sky.view_proj` to `uv`.
float3 giAtUv(float3 position, float2 uv, bool foliage = false) {
    float2 pixel = uv * gi.scene;
    // Texel t gathered for the scene pixel t * factor + factor / 2.
    float2 at = (pixel - gi.jitter - 0.5 - float(gi.factor / 2)) / float(gi.factor);
    int2 base = int2(floor(at));
    float2 f = at - float2(base);
    float d = length(position - sky.eye.xyz);
    float3 sum = 0;
    float weight = 0;
    // A nearest-depth fallback can switch between sky and a shaded trunk
    // every jitter step. Blend all four neighbours with continuous weights.
    [unroll] for (uint k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        float4 t = gi_light.Load(int3(clamp(base + o, int2(0), int2(gi.size) - 1), 0));
        float delta = (abs(t.a) - d) / (0.08 * d + 0.04);
        float w = (o.x != 0 ? f.x : 1-f.x) * (o.y != 0 ? f.y : 1-f.y);
        w = (w + 0.025) / (1 + delta * delta);
        if ((t.a < 0) != foliage) {
            w *= 0.12;
            t.rgb *= foliage ? 1.7 : 0.58;
        }
        sum += w * t.rgb;
        weight += w;
    }
    return sum / max(weight, 1e-15);
}

/// The gathered irradiance at `position`, from the four texels around its place on screen, weighted by
/// screen position and distance to the shaded surface.
float3 giAt(float3 position) {
    float4 clip = mul(sky.view_proj, float4(position, 1));
    float2 uv = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
    return giAtUv(position, uv);
}
