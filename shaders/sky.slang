// The seam for the sky and haze. Shading reaches the sky only through skyRadiance, skyIrradiance and hazeUpTo,
// which read the tables of Hillaire 2020 (air.slang) that src/render/sky.zig builds from the environment.
//
// This file is the only one with global parameters among those the shading shaders import, and Slang lays
// out imported globals after the importing file's own, so its bindings come last in every pipeline that
// imports it (`sky.bindings` in src/render/sky.zig). skyIrradiance and applyHaze between them use the sky's three,
// shadow.slang's sunVisibility the sun shadows' three after them, giAt the indirect light's two after those, and
// shading.slang's `shade` calls all of them, so every pipeline that shades uses every binding, as WebGPU's
// automatic layouts need.
import shared;
import air;

// The indirect light's variants see the weather's sky as the cloud map's means: their cones gather it broadly.
#if defined(MEAN_CLOUDS) && !defined(WEATHER)
#define WEATHER
#endif

/// A lamp, mirrored by `shared.Lamp`; read by lamps.slang.
struct Lamp {
    float4 at; // xyz world space, w metres it reaches
    float4 light; // rgb candela straight ahead, in `light_unit`s; w its radius in metres
    float4 facing; // xyz unit, w the cosine of its spread; below -1 it shines all round
    float4 more; // x the share of its highlights to leave out
};

/// Air with dust in it, mirrored by `shared.Dust`; read by dust.slang.
struct DustBox {
    float4 centre; // xyz world space, w what it scatters per metre
    float4 half; // xyz metres either way, w the side of the cell each mote keeps to, 0 for no motes
    float4 mote; // x the largest mote's radius in metres, y the lens's, z one over the metres it is sharp at; w 1 for dust that thins out from the middle
};

/// Mirrored by `shared.max_lamps` and `shared.max_dust`.
static const uint MAX_LAMPS = 16;
static const uint MAX_DUST = 4;

/// Mirrored by `shared.Sky` in src/render/shared.zig. Illuminance in `light_unit`s (src/render/renderer.zig) of
/// lux, radiance in the same per steradian.
struct Sky {
    float4x4 view_proj; // the frame's, which the haze volume follows
    float4 eye; // xyz world space, w temporal phase
    float4 sun_direction; // xyz: unit vector towards the sun, w: tree height at unit scale
    float4 sun_illuminance; // rgb: on a surface facing the sun, at the camera; w Environment.sky_light
    float4 ground_albedo; // rgb, w per-instance foliage variation
    float top_illuminance; // the sun's outside the atmosphere, which the tables are per unit of
    float ground_radius; // km
    float camera_radius; // km, as the sky-view table was built for
    float fog_shadow_range;
    // The weather's, read by the variants built with WEATHER defined, which are drawn only while there is any.
    float4 cloud; // x the cover, y the optical depth of the thickest cloud, z the layer's height in metres, w the sun's mean share through it
    float4 cloud_drift; // xy the clouds' drift in the map's metres, wrapped by the tile; z the share of the map covered, w the covered part's mean optical depth
    float4 fog; // xyz as fogDepth's, w the wetness
    float4 mist; // xyz as fogDepth's, w the height of the cloud volume
    float4 even; // rgb Environment.evenField: what lights the air under cloud and the fog, w Environment.far_ridges
    float4 cloud_frame; // rows of the 2x2 that takes metres on the layer to the cloud map's
    float4 cirrus; // x the opacity, y the cover, zw the drift in metres
    float4 haze; // x the haze's extinction per metre at sea level, y the height in metres over which it falls by e, z one over the clouds' size, w the open sky's illuminance on their tops, of the sun's outside
    float4 snow; // x Weather.snow, yzw Environment.sky_tint
    float4 eclipse; // xyz as air.slang's, w the air's density at the eye against that at sea level
    // What stands near the camera, for the packages that draw it.
    uint lamp_count;
    uint dust_count;
    float seconds; // the weather's clock, wrapped every hour
    float fog_sun; // how much of the sun the fog scatters
    Lamp lamps[MAX_LAMPS];
    DustBox dust[MAX_DUST];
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
    uint show; // `Show` in src/render/shadow.zig: 0 the picture, else what is drawn in its place
    uint frame; // with temporal anti-aliasing, changing every frame; 0 without it
    uint near; // pixels, along each side, to a texel of the near shadows' layer; 0 without them
    float soft; // over 0 when edges blur with the way to what casts them: how many times as wide as the sun the light is
    uint contact; // 1 when that layer holds what hides the sun close by, 2 when rays found it, four pixels to a texel
    uint folds; // 1 when it holds what hides the bounced light too (shaders/folds.slang)
    float baked; // how much of the light about is a game's baked one (shaders/bakedlight.slang), 0 to 1
    uint veiled; // 1 when a thick cloud near by lets through what the sky's texture says
    Wind winds[4]; // what cascade k's casters stood in when it was drawn
    float4 veil[3]; // rows to that cloud's map: across, along, and towards the sun, each 0 to 1
    float4 glow; // xy the corner of the ground it lights, zw one over its sides
};

ConstantBuffer<ShadowParams> shadow;
DepthTexture2DArray shadow_maps; // a layer per cascade, then the terrain's shadow heights, then the near shadows
SamplerComparisonState shadow_compare; // linear, clamped to the edges, lit where the reference is greater or equal

/// Irradiance from the sky and the ground, not the sun, on a surface facing `normal` (unit, world space), as the air has it:
/// what lights the ground and the clouds one sees far off.
float3 airIrradiance(float3 normal) {
    float2 uv = irradianceUv(normal, sunAzimuth(sky.sun_direction.xyz));
    float2 at = float2(uv.x * IRRADIANCE_SIZE / SKY_SIZE.x, (SKY_VIEW_SIZE.y + uv.y * IRRADIANCE_SIZE) / SKY_SIZE.y);
    return sky_tables.SampleLevel(sky_sampler, at, 0).rgb * sky.top_illuminance;
}

/// How much more the sky lights things from along `direction` than it seems to: `Environment.sky_light` in the
/// colour of `sky_tint` straight up, nothing at the horizon and below. By the square of the height, so that its irradiance
/// has a plain form.
float3 skyBoost(float3 direction) {
    return 1 + (sky.sun_illuminance.w * sky.snow.yzw - 1) * max(direction.y, 0) * max(direction.y, 0);
}

/// Irradiance as it lights things. On a surface tilted from level ground, the boost of a sky as bright all over.
float3 skyIrradiance(float3 normal) {
    float up = 0.5 + 0.5 * normal.y;
    return airIrradiance(normal) + (sky.sun_illuminance.w * sky.snow.yzw - 1) * 0.5 * up * up * airIrradiance(float3(0, 1, 0));
}

/// Radiance arriving at the camera from the sky along `direction` (unit, world space), but the sun's disc: the
/// sky-view table, and the ground below the horizon lit by the sun and the sky.
float3 skyDiffuse(float3 direction, bool volume = true) {
#ifdef WEATHER
    return cloudy(skyClear(direction), direction, volume);
#else
    return skyClear(direction);
#endif
}

/// The same without the weather's clouds.
float3 skyClear(float3 direction) {
    float l = length(direction.xz);
    float c = l > 1e-6 ? dot(direction.xz / l, sunAzimuth(sky.sun_direction.xyz)) : 1;
    float2 uv = skyViewUv(sky.ground_radius, sky.camera_radius, direction.y, c);
    float4 t = sky_tables.SampleLevel(sky_sampler, uv * float2(SKY_VIEW_SIZE) / float2(SKY_SIZE), 0);
    return t.rgb * sky.top_illuminance + t.a * sky.ground_albedo.rgb / PI * airIrradiance(float3(0, 1, 0));
}

/// The radiance of the sun's disc, for the `illuminance` that comes from it.
/// shortcut: flat, without limb darkening, scaled down to fit well inside the 16-bit float target with its colour kept;
/// darken its limb when the sun is seen through a telescope or bloom spreads it.
float3 sunDisc(float3 illuminance) {
    float solid_angle = 4 * PI * sin(SUN_RADIUS / 2) * sin(SUN_RADIUS / 2);
    float3 disc = illuminance / solid_angle;
    return disc * min(1, 30000 / max(max(disc.r, disc.g), max(disc.b, 1e-6)));
}

/// skyDiffuse, and the sun's disc.
float3 skyRadiance(float3 direction) {
    float dip = horizonDip(sky.ground_radius, sky.camera_radius);
    float3 radiance = skyDiffuse(direction);
    if (direction.y >= -dip && dot(direction, sky.sun_direction.xyz) > cos(SUN_RADIUS)) {
        float3 light = sky.sun_illuminance.rgb;
#ifdef WEATHER
        float cover, tau;
        light *= cloudSeen(direction, cover, tau) ? 1 - cover * (1 - exp(-tau / direction.y)) : 1;
#endif
        radiance += sunDisc(light);
    }
#ifdef WEATHER
    float4 fog = fogAlong(direction, 1e6);
    radiance = radiance * fog.a + fog.rgb;
#endif
    return sky.even.w > 0 ? ridges(radiance, direction) : radiance;
}

/// `behind`, the sky's radiance along unit `dir`, or the hills past the end of the land that hide it: three ranges,
/// wooded and hazed as the land before them.
float3 ridges(float3 behind, float3 dir) {
    float level = length(dir.xz);
    if (dir.y > 0.2 || level < 0.5) return behind;
    const float away[3] = { 7000, 12000, 21000 };
    float3 colour = behind;
    for (int k = 2; k >= 0; --k) {
        float2 p = (sky.eye.xz + dir.xz / level * away[k]) / (1500 + 900 * k);
        float bulk = valueNoise(p, 4096, 501 + k);
        float crest = 0.60 * bulk + 0.27 * valueNoise(p * 2.7, 4096, 511 + k) + 0.10 * valueNoise(p * 7.1, 4096, 521 + k) + 0.03 * valueNoise(p * 31, 4096, 531 + k);
        float top = sky.even.w * lerp(0.22 + 0.10 * k, 0.75 + 0.28 * k, crest);
        float below = (top - sky.eye.y) / away[k] - dir.y / level;
        if (below <= 0) continue;
        // Faces turned from the sun are darker: the crest's slope along the range stands for the face's.
        float2 side = float2(-dir.z, dir.x) / level;
        float slope = (valueNoise(p + 0.12 * side + 2.2 * below, 4096, 501 + k) - valueNoise(p - 0.12 * side + 2.2 * below, 4096, 501 + k)) * 4;
        float lit = saturate(sky.sun_direction.y + slope * dot(side, sky.sun_direction.xz));
        float3 land = float3(0.024, 0.043, 0.014) * (sky.sun_illuminance.rgb * lit + airIrradiance(float3(0, 1, 0))) / PI;
        float reach = dir.y < 0 ? min(away[k], sky.eye.y / -dir.y + 1000) : away[k];
        colour = lerp(colour, applyHaze(land, sky.eye.xyz + dir * reach), smoothstep(0, 0.0012, below));
    }
    return colour;
}

/// The haze and the weather's fog before `world_position`, at `uv` across the view: in rgb the light they add on the way
/// to the camera, in a the share of what is behind that gets through. The haze volume's layers there are blended by hand
/// by distance, fading to nothing at the eye. `shade` and `open` are `fogAlong`'s.
float4 hazeUpTo(float3 world_position, float2 uv, float shade = 0, float3 open = 1) {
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
    float4 fog = fogAlong(to / max(d, 1e-6), d, shade, open);
    return float4(underCloud(h.rgb * sky.top_illuminance, h.a) * fog.a + fog.rgb, h.a * fog.a);
#else
    return float4(h.rgb * sky.top_illuminance, h.a);
#endif
}

/// `colour`, the radiance leaving `world_position` towards the camera, as the camera sees it through the haze.
float3 applyHaze(float3 colour, float3 world_position) {
    float4 clip = projected(sky.view_proj, sky.eye.xyz, world_position);
    float4 haze = hazeUpTo(world_position, float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5));
    return colour * haze.a + haze.rgb;
}

static const float BILLOWS = 40; // clouds.billow_side
static const float BILLOW_SLICES = 36; // clouds.billow_slices

/// The tiling volume of billows at `p`, in tiles: 0 between them to 1 in their middles, every value equally common.
float billow(float3 p) {
    float z = frac(p.y) * BILLOW_SLICES;
    float slice = min(floor(z), BILLOW_SLICES - 1);
    float2 cell = float2(fmod(slice, 6), floor(slice / 6)) * (BILLOWS + 2) + 1;
    float2 v = sky_tables.SampleLevel(sky_sampler, (float2(1, CLOUD_ROW + 1) + cell + frac(p.xz) * BILLOWS) / float2(SKY_SIZE), 0).ba;
    return lerp(v.x, v.y, z - slice);
}

/// The air's transmittance between heights `from` and `to` metres along a direction rising by `rise`, in closed form
/// over the exponential Rayleigh and Mie layers.
/// shortcut: the default atmosphere's Rayleigh coefficients; read the game's when games change the air.
float3 airThrough(float from, float to, float rise) {
    float3 rayleigh = float3(5.802e-6, 13.558e-6, 33.1e-6) * 8000 * (exp(-from / 8000) - exp(-to / 8000));
    float mie = sky.haze.x * sky.haze.y * (exp(-from / sky.haze.y) - exp(-to / sky.haze.y));
    return exp(-(rayleigh + mie) / rise);
}

/// The sun's light on what stands at `p`: the camera's, but under an eclipse what the moon leaves of it there, reddened by the air on its way
/// from there to the eye, for that is far off.
float3 sunOn(float3 p) {
    if (sky.eclipse.x <= 0) return sky.sun_illuminance.rgb;
    float3 way = p - sky.eye.xyz;
    float far = length(way);
    float3 kept = pow(airThrough(min(p.y, sky.eye.y), max(p.y, sky.eye.y), max(abs(way.y), 1) / max(far, 1)), sky.eclipse.w);
    return sky.top_illuminance * moonless(sky.eclipse, way / 1000, sky.sun_direction.xyz, 0) * kept;
}

#ifdef WEATHER
/// The cloud layer (src/render/clouds.zig's map), fog and mist, in the variants built with WEATHER defined.

static const float CLOUD_TILE = 12000; // clouds.tile, metres
static const float CLOUD_EDGE = 0.3; // Weather.cloud_edge

/// Light the air scattered towards the camera, `inscattered` in clear weather, under the clouds: the sun's share of it,
/// and the even field for the rest, over the air's opacity 1 - `transmittance`.
float3 underCloud(float3 inscattered, float transmittance) {
    // Uniform early outs here and below leave each part of the weather costing only while it is there.
    if (sky.cloud.w >= 1) return inscattered;
    return inscattered * sky.cloud.w + (1 - transmittance) * (1 - sky.cloud.w) * sky.even.rgb;
}

/// A share in each colour as two numbers of half precision, for shaders/mist.slang to hand to shaders/haze.slang: green's, and in one
/// whole number how many times as much red and blue have, in steps of an eighth and a tenth of a stop that `turn`, 0 to 1, spreads.
/// shortcut: red within two stops of green, blue from four below it to two above, until the target has a channel for each.
float2 packShare(float3 share, float turn) {
    float2 stops = log2(max(share.rb, 1e-6) / max(share.g, 1e-6));
    float2 step = floor(clamp((stops + float2(2, 4)) * float2(31.0 / 4, 63.0 / 6) + float2(turn, frac(turn + 0.5)), 0, float2(31, 63)));
    return float2(share.g, 64 * step.x + step.y);
}

float3 unpackShare(float2 v) {
    float2 step = float2(floor(v.y / 64), fmod(v.y, 64));
    return v.x * float3(exp2(step.x * 4 / 31 - 2), 1, exp2(step.y * 6 / 63 - 4));
}

/// The fog and the mist over `length` metres along unit `dir` from the eye, as `hazeUpTo` gives them: the sun lights them
/// by its share through the clouds, half evenly and half through a forward lobe, and the even field the rest.
/// `shade` is the fraction of the scattering path in shadow, `open` how much of the open sky's light reaches it, in each colour.
float4 fogAlong(float3 dir, float length, float shade = 0, float3 open = 1) {
    if (sky.fog.x <= 0 && sky.mist.x <= 0) return float4(0, 0, 0, 1);
    float mist = fogDepth(sky.mist, sky.eye.xyz, dir, length);
    if (mist > 0 && sky.fog_shadow_range > 0) {
        // Sky rays have a nominal million-metre endpoint. Sample the
        // illuminated valley inside the mist, not that distant endpoint.
        float reach = min(420, sky.mist.z / max(dir.y, 0.01));
        float2 mid = sky.eye.xz + dir.xz * min(length * 0.5, reach);
        mist *= 0.55 + 0.9 * valueNoise(mid / 170, 1024, 63);
    }
    float t = exp(-fogDepth(sky.fog, sky.eye.xyz, dir, length) - mist);
    float3 sun = sky.sun_illuminance.rgb * sky.fog_sun * sky.cloud.w * lerp(1 / (4 * PI), hgPhase(0.7, dot(dir, sky.sun_direction.xyz)), 0.5);
    // Low aerosol densities scatter mostly skylight. Dense fog approaches
    // the diffuse field under the cloud layer.
    float haze = 1 - smoothstep(0.00045, 0.003, sky.fog.x + sky.mist.x);
    // A short path scatters blue; over a long one the blue is scattered out again and the horizon pales.
    float3 hue = lerp(float3(0.27,0.60,1.30), float3(0.95,1.02,1.10), smoothstep(2500, 15000, length));
    // Under a closed layer the light on the air is the clouds' grey.
    hue = lerp(hue, lerp(float3(0.70, 1, 1.12), 1, smoothstep(2500, 15000, length)), smoothstep(0.5, 1, sky.cloud.x));
    float3 air = lerp(sky.even.rgb, airIrradiance(float3(0,1,0)) / PI * hue, haze * 0.95);
    return float4((1 - t) * (air * open + sun * (1 - 0.79 * haze) * (1 - shade)), t);
}

/// The cloud map at `at` metres in the tile's frame, wrapped: r the shape, g the detail.
float4 cloudTexel(float2 at) {
    return sky_tables.SampleLevel(sky_sampler, (float2(1, CLOUD_ROW + 1) + frac(at / CLOUD_TILE) * CLOUD_TEXELS) / float2(SKY_SIZE), 0);
}

/// Metres across the layer as the map's.
float2 cloudFrame(float2 across) {
    return float2(dot(sky.cloud_frame.xy, across), dot(sky.cloud_frame.zw, across));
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
    float2 c = cloudAt(cloudTexel(cloudFrame(position.xz + l.xz / mu * (sky.cloud.z - position.y)) - sky.cloud_drift.xy).r);
    return 1 - c.x + c.x * exp(-c.y / mu);
}

/// Two-stream diffuse transmission through optical depth `tau` of cloud: `Weather.diffuseThrough`.
float diffuseThrough(float tau) {
    return 1 / (1 + 0.75 * 0.15 * tau);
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
    float2 at = cloudFrame(sky.eye.xz + t * dir.xz) - sky.cloud_drift.xy;
    // The detail's texels fall below a pixel from a few km: it fades out there.
    float detail = lerp(cloudTexel(at * 5).g, 0.5, smoothstep(1500, 6000, t));
    // Two more samples along the rising view ray give the bank an upper
    // silhouette. Keep the layer base anchored to the shadow field.
    float shape = cloudTexel(at).r;
    float2 rise = cloudFrame(dir.xz * (78 / max(dir.y, 0.22)));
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
/// Cloud at `p`, xz in the map's metres and y in metres over the layer's base, 0 to 1. The map gives each cloud its
/// footprint, which the shadows on the land share, and its height; billows round its sides, and with `fine` fray them.
float cloudDensity(float3 p, bool fine) {
    float h = p.y / sky.mist.w;
    if (h <= 0 || h >= 1) return 0;
    float th = (1 - sky.cloud.x) * (1 + CLOUD_EDGE) - CLOUD_EDGE;
    float body = (cloudTexel(p.xz).r - th - 0.02) / (1 - th); // so that as much of the sun is hidden as `cloudAt` shades
    // Flat below, domed above, and as tall as the map is thick there, so scraps stay low.
    float field = 1.7 * body - h * (0.8 + 0.5 * h);
    // Full cover closes the gaps the lobes would leave.
    field += 0.5 * smoothstep(0.3, 1, sky.cloud.x);
    if (field < -0.25) return 0;
    // The drift wraps by the map's tile, so these scales divide it. The billows are as tall as they are wide.
    p.y *= sky.haze.z;
    float lobes = billow(p / (CLOUD_TILE / 20));
    field += min(0.55, 0.18 + 1.7 * max(body, 0)) * (lobes - 0.55);
    if (field <= 0) return 0;
    // The thin parts fray most, so the middles stay whole.
    if (fine) field -= (0.34 * (1 - billow(p.zyx / (CLOUD_TILE / 64))) + 0.24 * (1 - billow(p.yzx / (CLOUD_TILE / 169)))) * saturate(1.1 - 1.1 * field);
    field = saturate(field / 0.8);
    // The base hangs lower under the lobes.
    return field * (0.3 + 0.7 * field) * smoothstep(0, 0.25, h - 0.15 * (1 - lobes));
}

/// Thin ice far above the cumulus, drawn out by the wind: its share of `Weather.cirrus` along `dir`.
float cirrus(float3 dir) {
    float2 q = sky.eye.xz + dir.xz * (7500 / max(dir.y, 0.03));
    q = float2(0.86 * q.x + 0.51 * q.y, 0.86 * q.y - 0.51 * q.x) - sky.cirrus.zw;
    // An even milkiness, and over it broad soft sheets, bent by two swells and combed into strands: threads and nothing
    // between them where the ice leaves sky open, a whole sheet where it covers it.
    float whole = smoothstep(0.7, 1, sky.cirrus.y);
    q.y += 3000 * (cloudTexel(q * 0.05 + 4100).r - 0.5) + 350 * (1 - whole) * (cloudTexel(q * 0.13 + 700).r - 0.5);
    float sheet = cloudTexel(q * float2(0.08, 0.15) + 2300).r;
    float strand = cloudTexel(q * lerp(float2(0.07, 0.80), float2(0.12, 0.50), whole) + 300 * sheet).r;
    float fine = cloudTexel(q * lerp(float2(0.11, 1.9), float2(0.22, 1.3), whole)).r;
    float hair = cloudTexel(q * float2(0.17, 3.7) + 5200).r;
    float threads = smoothstep(0.15, 0.95, strand * (0.4 + 0.35 * fine + 0.25 * hair));
    float combed = 0.35 + 0.65 * smoothstep(0.1, 1, 0.65 * strand + 0.35 * fine);
    return 0.2 * smoothstep(0.5, 1, sky.cirrus.y) + 0.8 * smoothstep(1 - 0.88 * sky.cirrus.y, 1, sheet) * lerp(threads, combed, whole);
}

/// `clear`, the sky's radiance along `dir`, behind the cirrus, which gives out towards the horizon and overhead.
float3 behindCirrus(float3 clear, float3 dir) {
    float mu = dir.y;
    if (sky.cirrus.x <= 0 || mu <= 0.03) return clear;
    // A low sun reaches the ice before most of the air dims it, and shines through lone streaks brightest close by.
    float3 l = sky.sun_direction.xyz;
    float3 sun = sky.sun_illuminance.rgb * pow(airThrough(sky.eye.y, 7500, 1), -max(1 / max(l.y, 0.05) - 1.1, 0));
    float3 lit = airIrradiance(float3(0, 1, 0)) / PI + max(0.10, (1 - sky.cirrus.y) * hgPhase(0.75, dot(dir, l))) * sun;
    // Lone streaks are seen lower down than a veil, which would whiten the whole horizon.
    return lerp(clear, lit, sky.cirrus.x * cirrus(dir) * smoothstep(0.03, lerp(0.05, 0.2, sky.cirrus.y), mu) * (1 - 0.9 * smoothstep(0.2, 0.6, mu)));
}

/// Front to back through the layer. At each step the sunlight that reaches it falls with the cloud between it and the
/// sun, over three scattering orders, each spreading wider and reaching deeper than the last.
float3 cloudVolume(float3 clear, float3 dir, float3 air) {
    float thick = sky.mist.w;
    float mu = dir.y;
    float3 sun = sky.sun_direction.xyz;
    float3 day = sky.sun_illuminance.rgb;
    float3 ambient = airIrradiance(float3(0, 1, 0)) / PI;
    float3 ground = sky.ground_albedo.rgb / PI * (day * max(sun.y, 0) + PI * ambient);

    float enter = (sky.cloud.z - sky.eye.y) / mu;
    float3 start = float3(cloudFrame(sky.eye.xz + dir.xz * enter) - sky.cloud_drift.xy, 0).xzy;
    float3 along = float3(cloudFrame(dir.xz), mu).xzy;
    float3 up_sun = float3(cloudFrame(sun.xz), sun.y).xzy;
    // A low ray crosses cloud after cloud: the nearest few hide the rest.
    float path = min(thick / mu, 3600);
    int steps = int(clamp(thick * 36 / 320, 5, 36)); // as fine up through a thin layer as through a thick one
    float stride = path / steps;
    float extinction = 2.2 * sky.cloud.y / thick;
    float c = dot(dir, sun);
    float3 lobes = float3(lerp(hgPhase(-0.2, c), hgPhase(0.75, c), 0.6), 0.55 * hgPhase(0.35, c), 0.34 / (4 * PI));
    // A new place in the step each frame and pixel, for the temporal filter to average.
    float offset = frac(sky.eye.w * 0.6875 + frac(52.9829189 * frac(dot(dir.xz / mu, float2(676.7, 583.7)))));
    float trans = 1;
    float3 scatter = 0;
    [loop] for (int i = 0; i < steps; ++i) {
        float3 p = start + along * ((float(i) + offset) * stride);
        float density = cloudDensity(p, true);
        if (density < 0.004) continue;
        float shade = 26 * density + 60 * cloudDensity(p + 45 * up_sun, false) + 110 * cloudDensity(p + 130 * up_sun, false) + 170 * cloudDensity(p + 290 * up_sun, false);
        shade *= extinction;
        float h = p.y / thick;
        float3 light = day * 1.3 * dot(lobes, exp(-shade * float3(0.8, 0.25, 0.05)));
        // The sky's light sinks in less than the sun's, but the thickest parts still darken.
        light += ambient * (0.7 + 0.7 * h) * (0.5 + 0.5 * exp(-0.03 * shade)) + dot(ground, 0.2) * (1 - h);
        float alpha = 1 - exp(-density * extinction * stride);
        scatter += trans * alpha * light;
        trans *= 1 - alpha;
        if (trans < 0.02) break;
    }
    float3 through = airThrough(sky.eye.y, sky.cloud.z, mu) * smoothstep(0.02, 0.16, mu);
    return lerp(air, scatter + trans * clear, through);
}
#endif

/// `clear`, the clear sky's radiance along unit `dir`, under the clouds: the air before them lit as `underCloud` says,
/// then the layer, its base lit by the sun through it diffusely (darker where thicker, brighter where the light enters
/// through less), by single scattering forward through its thin parts (the silver lining) and by the ground's light it
/// reflects, over the clear sky seen through its gaps; faded into the air towards the horizon.
float3 cloudy(float3 clear, float3 dir, bool volume) {
#ifdef MEAN_CLOUDS
    if (sky.cloud.x <= 0) return clear;
#else
    // Water under a thick layer mirrors it flat and without the ice.
    bool ice = volume || sky.mist.w <= 0;
    if (sky.cloud.x <= 0) return ice ? behindCirrus(clear, dir) : clear;
#endif
    float3 air = clear * sky.cloud.w + (1 - sky.cloud.w) * sky.even.rgb;
#ifndef MEAN_CLOUDS
    if (ice) clear = behindCirrus(clear, dir);
    if (volume && sky.mist.w > 0 && dir.y > 0.02 && sky.eye.y < sky.cloud.z) return cloudVolume(clear,dir,air);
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
    float2 at = cloudFrame(sky.eye.xz + t * dir.xz + l.xz / max(l.y, 0.3) * 200) - sky.cloud_drift.xy;
    float2 c = cloudAt(cloudTexel(at).r);
    float lit = lerp(0.32 * tau + 0.68 * c.x * c.y, sky.cloud_drift.w, cloudFar(t));
#endif
    float3 e = sky.sun_illuminance.rgb;
    float3 base = e * ms * max(diffuseThrough(lit) - exp(-lit / ms), 0) / PI;
    base += sky.haze.w * sky.top_illuminance * float3(0.62, 1, 1.95) * diffuseThrough(lit) / PI; // Weather.sky_hue
    // Single scattering in a thin part, as through a thin blob at any angle: a slab's would vanish for a low sun, but
    // a cloud's edges are thin every way.
    base += e * hgPhase(0.8, dot(dir, l)) * tau * exp(-tau);
    // The ground beneath lies in the cloud's own shadow.
    float shadowed = 1 - cover + cover * exp(-tau / ms);
    base += sky.ground_albedo.rgb / PI * (airIrradiance(float3(0, 1, 0)) + e * ms * shadowed) * (1 - diffuseThrough(tau));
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

/// How near the light gathered at `texel`, of those `factor` pixels apart, for its pixel `at`, `far` from the eye, lies to the plane through `position` with unit normal `geo`,
/// `d` from the eye: 1 on it, 0 a texel's width or so off it. A surface that turns by `bend` within a pixel leaves its plane
/// by that much before the next texel.
float onPlane(float3 position, float3 geo, float d, int2 texel, float far, uint factor, int2 at, float bend = 0) {
    float2 ndc = (float2(texel) * float(factor) + float2(at) + 0.5 + gi.jitter) / gi.scene * float2(2, -2) + float2(-1, 1);
    float3 x = sky.view_proj[0].xyz;
    float3 y = sky.view_proj[1].xyz;
    float3 ray = sky.view_proj[3].xyz + ndc.x * x / dot(x, x) + ndc.y * y / dot(y, y);
    ray = normalize(lensRay(wideOf(sky.view_proj), sky.view_proj[3].xyz, ray));
    // `far` is a half float, out along the ray by up to 0.0005 of itself: that much the more a plane faces the eye.
    float off = dot(sky.eye.xyz - position + ray * abs(far), geo) / (d * (0.0001 + 0.0005 * abs(dot(ray, geo))) + 0.0002);
    off /= 1 + bend * float(factor * factor) * 2 * d / (gi.scene.y * length(y) * (0.0001 * d + 0.0002));
    return 1 / (1 + off * off * off * off);
}

/// `giAt` when the caller already projected `position` through `sky.view_proj` to `uv`.
/// With `geo`, the surface's own unit normal, and rooms on, light gathered off its plane counts for little: indoors that is
/// the light of a side that faces another way. Where none was gathered on it, as on a strip of trim, it is that all the
/// same; w is how much of it was. `bend` as for `onPlane`.
float4 giOn(float3 position, float2 uv, bool foliage, float3 geo, float bend = 0) {
    float2 pixel = uv * gi.scene;
    // Texel t gathered for the scene pixel t * factor + gi.at.
    float2 at = (pixel - gi.jitter - 0.5 - float2(gi.at)) / float(gi.factor);
    int2 base = int2(floor(at));
    float2 f = at - float2(base);
    float d = length(position - sky.eye.xyz);
    float3 sum = 0;
    float weight = 0;
    float3 any_side = 0;
    float all = 0;
    bool plane = (gi.on >= 2 || shadow.baked > 0) && any(geo != 0);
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
        any_side += w * t.rgb;
        all += w;
        if (plane) w *= onPlane(position, geo, d, base + o, t.a, gi.factor, gi.at, bend);
        sum += w * t.rgb;
        weight += w;
    }
    float on = smoothstep(0.02, 0.15, weight / max(all, 1e-15));
    return float4(lerp(any_side / max(all, 1e-15), sum / max(weight, 1e-15), on), on);
}

float3 giAtUv(float3 position, float2 uv, bool foliage = false, float3 geo = 0) {
    return giOn(position, uv, foliage, geo).rgb;
}

/// Which way baked light at `uv` mostly comes from, for `facingShare`: a texel for each two of the light's along each axis.
float3 giWay(float2 uv) {
    float2 at = (uv * gi.scene - gi.jitter - 0.5) / float(2 * gi.factor);
    at = clamp(at, 0.5, ceil(gi.size / 2) - 0.5);
    return gi_light.SampleLevel(sky_sampler, (at + float2(GI_GLOSS, 0)) / float2(GI_SIZE), 0).rgb;
}

/// With light indoors, what to multiply light `e` (`giOn`) at `position` by for faces turned to unit `ways[1]` (x) and
/// `ways[2]` (y), from the lookouts about its place on screen (shaders/lookouts.slang), those that face as `ways[0]` does
/// above all. As much of `e` as was gathered on the surface was for `ways[0]`; of the rest only the colour is any good, as on
/// a pipe or a strip of trim. 1 where there are no lookouts. A `thin` thing takes light from both its sides.
float2 giTurned(float3 position, float2 uv, float3x3 ways, float4 e, bool thin = false) {
    int2 size = int2(lookGrid(gi));
    float2 at = (uv * gi.scene - gi.jitter) / float(lookTile(gi)) - 0.5;
    int2 base = int2(floor(at));
    float2 f = at - float2(base);
    float d = length(position - sky.eye.xyz);
    float3 light = 0;
    float total = 0;
    for (uint k = 0; k < 8; k++) {
        int2 o = int2(k & 1, k >> 1 & 1);
        int2 c = GI_LOOKS + 2 * (clamp(base + o, int2(0), size - 1) + int2(0, int(k >> 2) * size.y));
        float4 own = gi_light.Load(int3(c, 0));
        if (own.w == 0) continue;
        float3 n = unpackUnit(own.xy);
        float delta = (own.w - d) / (0.08 * d + 0.04);
        float w = ((o.x != 0 ? f.x : 1 - f.x) * (o.y != 0 ? f.y : 1 - f.y) + 0.02) * (0.05 + smoothstep(0.5, 0.9, thin ? abs(dot(n, ways[0])) : dot(n, ways[0]))) / (1 + delta * delta);
        float4 about = gi_light.Load(int3(c + int2(1, 0), 0));
        float3 rest = gi_light.Load(int3(c + int2(0, 1), 0)).xyz;
        float3x3 axes = sideAxes(n);
        // Whole vectors: bare numbers would fill them component by component.
        Sides s = { { float3(own.z + 1e-6), float3(rest.x), float3(about.x), float3(about.y), float3(about.z), float3(about.w) }, { float3(rest.y), float3(rest.z) } };
        light += w * float3(sidesOn(s, axes, ways[0]).x, sidesOn(s, axes, ways[1]).x, sidesOn(s, axes, ways[2]).x);
        if (thin) light += w * float3(sidesOn(s, axes, -ways[0]).x, sidesOn(s, axes, -ways[1]).x, sidesOn(s, axes, -ways[2]).x);
        total += w;
    }
    light /= max(total, 1e-9);
    float whole = lerp(dot(e.rgb, float3(0.2126, 0.7152, 0.0722)), light.x, e.w);
    return lerp(float2(1), min(light.yz / max(whole, 1e-9), lerp(8, 2.5, e.w)), smoothstep(0, 0.05, total));
}

/// The radiance a smooth surface at `position` mirrors, from the four reflections about its place on screen, and in w how
/// much of it they tell: 0 where what mirrors is too narrow to have any, and, as `bent` goes to 1, where they lie off
/// its plane (`geo` its unit normal), as on a pipe: each sees other things there, and it would sparkle.
float4 giGloss(float3 position, float2 uv, float3 geo, float bent) {
    float2 at = (uv * gi.scene - gi.jitter - 0.5 - float(gi.gloss_factor / 2)) / float(gi.gloss_factor);
    int2 base = int2(floor(at));
    float2 f = at - float2(base);
    float d = length(position - sky.eye.xyz);
    float3 sum = 0;
    float weight = 0;
    float all = 0;
    float flat = 1;
    for (uint k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        float4 t = gi_light.Load(int3(clamp(base + o, int2(0), int2(ceil(gi.scene / float(gi.gloss_factor))) - 1) + int2(GI_GLOSS, 0), 0));
        float delta = (abs(t.a) - d) / (0.04 * d + 0.02);
        float w = ((o.x != 0 ? f.x : 1 - f.x) * (o.y != 0 ? f.y : 1 - f.y) + 0.01) / (1 + delta * delta);
        all += w;
        // Three times as strictly as for light: a pipe near the eye leaves it by a millimetre from one to the next.
        if (bent > 0) flat = min(flat, onPlane(position, 3 * geo, d, base + o, t.a, gi.gloss_factor, int(gi.gloss_factor / 2)));
        if (t.a < 0) continue;
        sum += w * abs(t.rgb); // its signs hold how blurred it is
        weight += w;
    }
    // Only where nearly all do: a few in between that happen to lie flat would stand out as spots.
    return float4(sum / max(weight, 1e-15), smoothstep(0.5, 1, weight / max(all, 1e-15)) * (1 - bent * (1 - flat)));
}

/// The gathered irradiance at `position`, from the four texels around its place on screen, weighted by
/// screen position and distance to the shaded surface; the open sky's with bounced light off, when there are none.
float3 giAt(float3 position) {
    if (gi.on == 0) return skyIrradiance(float3(0, 1, 0));
    float4 clip = projected(sky.view_proj, sky.eye.xyz, position);
    float2 uv = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
    return giAtUv(position, uv);
}
