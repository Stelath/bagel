// The sea (src/render/sea.zig): the scene as it is, with its depth, into the targets of the water's pass, and over it the
// sea where shaders/seagrid.slang drew it nearer. Its surface is a wind sea's spectrum, summed wave by wave (Bruneton,
// Neyret and Holzschuch 2010, "Real-time Realistic Ocean Lighting using Seamless Transitions from Geometry to BRDF"):
// every wave fades out as it falls under a pixel, its slope's variance going to the roughness that the reflections and
// the sun's glitter take. The sand the last waves wetted is shaded here too, since its pixels are the scene's.
import shared;
import sky;
import shadow;
import lighting;
import watermedium;
import waterlight;
import seawaves;
import live;

ConstantBuffer<View> view;
ConstantBuffer<Water> water;
ConstantBuffer<Sea> sea;
Texture2D<float4> scene; // this frame's, linear light, before the water
Texture2D<float> depth; // this frame's, reversed
Texture2D<float> sea_depth; // shaders/seagrid.slang's
Texture2D<float4> shore_map; // r seconds a wave takes to the shore, g the ground over the still level, ba the way from the shore
Texture2D<float4> bands; // shaders/seabands.slang's
SamplerState band_sampler; // linear, repeating
ConstantBuffer<Live> live;
Texture2D<float4> live_shape; // shaders/liveshape.slang's
Texture2D<float4> live_flow;

/// The share of a wave a pixel's footprint leaves: exp(-FILTER radians^2 across it), a Gaussian about half a pixel wide.
static const float FILTER = 0.035;
/// The film's glint: its GGX alpha.
static const float FILM_ALPHA = 0.03;
/// Tiled waves the grid cannot carry are met by a march along the view ray in this many steps: at the shore's angles the
/// eye sees only crests, each hiding the trough behind it. Past RELIEF_END metres they are under a pixel.
static const uint RELIEF_STEPS = 12;
static const float RELIEF_END = 600;
/// How much steeper the faces are that show far off, than the slopes' deviation.
static const float STEEPER = 1.6;
/// Slope variance and area, in square metres, of one of the ripples' facets that flash in the sun.
static const float FACET_SPREAD = 0.0012;
static const float FACET_AREA = 0.000025;
/// Metres from the eye past which reflections are the sky's alone.
static const float TRACE_END = 160;

/// Gusts and slicks: patches of rougher and smoother water, drawn out across the wind.
float gusts(float2 xz) {
    float2 w = normalize(sea.waves[0].xy);
    float2 q = float2(dot(xz, w), dot(xz, float2(-w.y, w.x)));
    float n = 0.6 * valueNoise(q / float2(46, 120), 4096, 78) + 0.4 * valueNoise(q / float2(13, 31), 4096, 79);
    return lerp(0.8, 1.12, smoothstep(0.2, 0.8, n));
}

/// The share of the open sky a ray rising by `rise` sees over the waves whose slopes have deviation `sigma` (Smith's
/// shadowing for a Gaussian surface, as Walter et al. 2007 fit it).
float clears(float rise, float sigma) {
    float a = rise / (sqrt(max(1 - rise * rise, 1e-4)) * 1.414 * sigma);
    return a >= 1.6 ? 1 : 1 / (1 + (1 - 1.259 * a + 0.396 * a * a) / (3.535 * a + 2.181 * a * a));
}

/// The sun's glitter as flashes where `expected` facets of a pixel mirror it on average: a Poisson count over it, new
/// several times a second. Cells are a pixel of the angle about the eye, in the world's directions, so they do not turn
/// with the camera; each row starts elsewhere, or the pixels' beat with them would show as columns.
float flashes(float3 v, float expected) {
    if (expected > 12) return 1;
    float row = floor(asin(v.y) * view.proj_px);
    float start = 64 * hashCell(int2(int(row), 0), 65536, 84);
    int2 cell = int2(int(floor(atan2(v.z, v.x) * cos(row / view.proj_px) * view.proj_px + start)), int(row));
    float2 random = float2(hashCell(cell, 65536, 81), hashCell(cell, 65536, 82));
    float beat = water.time * lerp(3, 6, random.y) + random.x;
    float u = hashCell(cell + int2(0, 7919 * (int(floor(beat)) % 64)), 65536, 83);
    float p = exp(-expected);
    float sum = p;
    float count = 0;
    [loop] for (uint i = 1; i < 24 && u > sum; i++) {
        p *= expected / float(i);
        sum += p;
        count = float(i);
    }
    float pulse = sin(PI * frac(beat));
    return lerp(count / max(expected, 1e-4) * 2 * pulse * pulse, 1, smoothstep(6, 12, expected));
}

/// How much of a wave of number `k` is met by a march in strides of `stride` metres: none shorter than two.
float strided(float k, float stride) {
    return 1 - smoothstep(1.6, 3.2, k * stride);
}

/// How the shore's ground rises along x and z about `uv` of its map.
float2 groundRise(float2 uv) {
    float2 texel = float2(1.0 / 1024, 0);
    float2 rise = float2(shore_map.SampleLevel(sky_sampler, uv + texel, 0).g - shore_map.SampleLevel(sky_sampler, uv - texel, 0).g,
        shore_map.SampleLevel(sky_sampler, uv + texel.yx, 0).g - shore_map.SampleLevel(sky_sampler, uv - texel.yx, 0).g);
    return rise * (0.5 * sea.map.y / texel.x);
}

/// The share of the water at a point that is white, all of it decided here; `foamAt` draws the bubbles. `breaker` is
/// `ShoreWave.foam`, `ring` how near the surface what stands in the sea is, `behind` the metres of height by which the
/// run-up's edge has passed the point, below 0 for not yet.
float foamAmount(float breaker, float ring, float behind) {
    float edge = behind >= 0 ? 0.4 * exp(-behind / 0.006) : 0;
    return saturate(max(max(breaker, 0.5 * ring) * sea.grid.w, edge));
}

/// The sea's light at pixel `at`, whose surface lies at depth `d` before `behind`, the scene there at depth `behind_d`.
float4 surface(float2 at, float d, float3 behind, float behind_d) {
    float3 eye = view.eye.xyz;
    float3 bed = worldAt(view, at, behind_d);
    float3 p = worldAt(view, at, d);
    float away = length(p - eye);
    float3 v = (eye - p) / away;
    float2 to = normalize(v.xz + 1e-6);
    // Metres a pixel covers across the view, and along it on level water.
    float pixel = away / view.proj_px;
    float along = pixel / max(v.y, 0.005);
    float spacing = gridSpacing(sea, length(p.xz - eye.xz));
    float4 m = shore_map.SampleLevel(sky_sampler, mapUv(sea, p.xz), 0);
    float deep = max(-m.g, 0);
    float under = max(p.y - bed.y, 0);

    // The waves that run in, where the water seen here comes from.
    ShoreWave s = shoreWave(sea.shore, p.xz, m.r, deep);
    float2 rise = s.slope * m.ba;
    float2 drift = 0;
    float share = liveShare(live, p.xz);
    float2 from = p.xz;
    if (share > 0) {
        [unroll] for (uint j = 0; j < 2; j++) {
            float2 flow = live_flow.SampleLevel(sky_sampler, liveUv(live, from), 0).rg;
            from = p.xz - share * liveLean(flow, live_shape.SampleLevel(sky_sampler, liveUv(live, from), 0).r + deep);
        }
        float4 shape = live_shape.SampleLevel(sky_sampler, liveUv(live, from), 0);
        s.height = lerp(s.height, shape.r, share);
        rise = lerp(rise, shape.gb, share);
        s.foam = lerp(s.foam, shape.a, share);
        drift = share * live_flow.SampleLevel(sky_sampler, liveUv(live, from), 0).rg;
    }
    // A sheet of water a few millimetres deep lies on the ground as the film past its edge does.
    if (under < 0.04) rise = lerp(groundRise(mapUv(sea, p.xz)), rise, smoothstep(0.005, 0.04, under));

    // The slopes a pixel resolves, and the variance of those it does not. Breaking waves leave slicks in the shallows, and
    // short waves draw together on a crest that runs under them and apart in the trough.
    float chop = lerp(gusts(p.xz), 0.95, smoothstep(8, 40, along)) * sea.grid.w;
    chop *= lerp(lerp(0.45, 1, smoothstep(0.3, 0.7, valueNoise(p.xz / 5, 4096, 92))), 1, smoothstep(1.5, 7, m.r));
    chop *= clamp(1.15 + 1.8 * s.height / max(deep, 0.2), 0.6, 2);
    // The long waves' slope, and where the water they moved here rests.
    float2 rest = p.xz - eye.xz;
    float2 carried = 0;
    float2 moved = 0;
    [loop] for (uint j = 0; j < LIFTING; j++) {
        float4 w = sea.waves[j];
        float k = length(w.xy);
        if (spacing * k > 2.4) break; // the rest are shorter: `lifted` has them at 0
        float a = lifted(k, spacing) * w.z * shallow(k, deep) * sin(dot(w.xy, rest) + w.w);
        carried -= a * w.xy;
        moved -= a / k * w.xy;
    }
    rest -= moved * sea.grid.w;
    float near = 1 - smoothstep(0.5 * RELIEF_END, RELIEF_END, away);
    float stride = 0;
    if (near > 0 && chop > 0) {
        // Each band by the wave in its middle.
        float4 band = 0;
        float left = 0;
        [unroll] for (uint b = 0; b < 4; b++) {
            uint middle = TILED + b * BAND + BAND / 2;
            float k = length(sea.waves[middle].xy);
            band[b] = chop * shallow(k, deep) * (1 - (middle < LIFTING ? lifted(k, spacing) : 0));
            left += band[b] * band[b] * 0.5 * BAND * sea.waves[middle].z * sea.waves[middle].z;
        }
        // The ray falls `fall` metres a metre against the grid's own surface; it can meet the waves this far each way.
        float fall = max(v.y / length(v.xz) + dot(carried, to), 0.08);
        float reach = min(1.8 * sqrt(left) / fall, 1.2);
        float step = 2 * reach / RELIEF_STEPS;
        stride = step;
        [unroll] for (uint b = 0; b < 4; b++) band[b] *= strided(length(sea.waves[TILED + b * BAND + BAND / 2].xy), stride);
        float u = -reach - step * gradientNoise(at + 5.588238 * float(shadow.frame & 63));
        float over = 1;
        [loop] for (uint j = 0; j < RELIEF_STEPS + 1; j++) {
            float next = -u * fall - dot(band, bands.SampleLevel(band_sampler, (sea.tile.xy + rest - to * u) / TILE, 0));
            if (next <= 0) {
                u -= step * saturate(-next / max(over - next, 1e-4));
                break;
            }
            over = next;
            u += step;
        }
        rest -= to * (u * near);
    }
    float2 slope = 0;
    float2 lift = 0; // of those waves here, and its variance
    float level = lerp(0.9, 1, smoothstep(0.08, 0.5, v.y));
    float3 spread = sea.variance.xyz * chop * chop * shallow(sea.variance.w, deep);
    // Any wave can stand in a ray's way, also those the pixel resolves.
    float rough = sqrt(max(to.x * to.x * spread.x + to.y * to.y * spread.y + 2 * to.x * to.y * spread.z, 1e-6));
    [loop] for (uint i = 0; i < WAVES; i++) {
        float4 w = sea.waves[i];
        // A crest's face is turned to the eye, so a pixel covers less of it than of the level.
        float2 across = float2((w.x * to.y - w.y * to.x) * pixel, dot(w.xy, to) * along * lerp(1, 0.3, near));
        float blur = FILTER * dot(across, across);
        if (blur > 5) continue;
        float k = length(w.xy);
        float a = w.z * exp(-blur) * shallow(k, deep);
        // What neither the grid nor the march gave a shape turns the normal only where the eye looks down on it: at a
        // slant the faces turned to it would cover too few pixels. The rest is roughness.
        float shaped = chop * lerp(level, 1, i >= TILED && i < TILED + 4 * BAND ? near * strided(k, stride) : 0);
        a *= i < LIFTING ? lerp(shaped, sea.grid.w, lifted(k, spacing)) : shaped;
        float2 turn;
        sincos(dot(w.xy, rest) + w.w, turn.x, turn.y);
        slope -= a * turn.x * w.xy;
        lift += float2(a * turn.y, 0.5 * a * a);
        spread -= 0.5 * a * a * float3(w.x * w.x, w.y * w.y, w.x * w.y);
    }
    // A sum of sines is as round above as below. Wind waves are sharp at their crests and flat between them.
    slope *= clamp(1.15 + 0.5 * lift.x / sqrt(max(lift.y, 1e-8)), 0.35, 2.2);
    // None stands steeper than about 25 degrees: it would break.
    slope /= sqrt(1 + dot(slope, slope) / 0.08);
    slope += rise * sea.grid.w;
    // On a steep front, what floats on it is laid down its face.
    float2 skin = from + m.ba * (1.3 * s.height);
    // Water that has broken is all lumps, under its foam and after it.
    float churn = smoothstep(0, 0.35, s.foam) * sea.grid.w;
    if (churn > 0) {
        float facing = pixel / max(dot(normalize(float3(-slope.x, 1, -slope.y)), v), 0.05);
        float2 c = skin;
        [unroll] for (uint i = 0; i < 2; i++) {
            float size = i == 0 ? 0.22 : 0.08;
            float kept = 1 - smoothstep(0.5, 2, facing / size);
            float2 lump = float2(valueNoise(c / size, 4096, 93 + 2 * i), valueNoise(c / size, 4096, 94 + 2 * i)) - 0.5;
            slope += 1.1 * churn * kept * lump;
            spread.xy += 0.05 * churn * (1 - kept);
        }
    }
    spread.xy = max(spread.xy, 4e-5) + 0.03 * s.foam;
    spread.z = clamp(spread.z, -0.9 * sqrt(spread.x * spread.y), 0.9 * sqrt(spread.x * spread.y));

    float4 clip = mul(sky.view_proj, float4(p, 1));
    float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
    uint cascade;
    float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(p, float3(0, 1, 0), uv, cascade);
    float3 open = skyIrradiance(float3(0, 1, 0));
    float3 around = gi.on != 0 ? giAtUv(p, uv) : open;
    float kept = gi.on != 0 ? giKept(around, open) : 1;

    // What the facets in the pixel reflect, over the slopes along the view, each by its Fresnel and by how much of it the
    // eye sees: at grazing angles those that lean towards it, which mirror higher sky. Gauss and Legendre's points from
    // the first slope the eye sees to three deviations: within 7% of the integral, where points over all slopes gave the
    // horizon's glare up to half too much weight.
    float sigma = sqrt(max(to.x * to.x * spread.x + to.y * to.y * spread.y + 2 * to.x * to.y * spread.z, 1e-6));
    // Waves are not Gaussian: far off, where only their crests show, the faces turned to the eye are steeper than that.
    // Set by a photo's sea, which is darker towards the horizon than its facets' variance has it.
    sigma *= lerp(1, STEEPER, smoothstep(1, 12, along));
    static const float AT[5] = { 0.0469, 0.2308, 0.5, 0.7692, 0.9531 };
    static const float WEIGHT[5] = { 0.1185, 0.2393, 0.2844, 0.2393, 0.1185 };
    // None that shows faces away: what stands before it would hide it.
    slope -= to * max(dot(slope, to) - v.y / length(v.xz) - 1.5 * sigma, 0);
    float least = clamp((dot(slope, to) - v.y / length(v.xz)) / sigma, -3, 2);
    float3 reflected = 0;
    float seen = 0;
    float mirror = 0;
    float3 n = 0;
    // A ray that rises little meets another wave, which is as dark as the sea seen from above.
    float3 low = 0.12 * skyDiffuse(normalize(float3(-to.x, 1, -to.y)), false);
    [unroll] for (uint k = 0; k < 5; k++) {
        float lean = lerp(least, 3, AT[k]);
        float2 z = slope - to * (sigma * lean);
        float3 facet = normalize(float3(-z.x, 1, -z.y));
        float cosine = dot(facet, v);
        if (cosine <= 0) continue;
        float share = 0.3989 * (3 - least) * WEIGHT[k] * exp(-0.5 * lean * lean) * cosine / facet.y;
        float f = fresnelSchlick(cosine, float3(0.02)).x;
        float3 r = reflect(-v, facet);
        r = normalize(float3(r.x, max(r.y, 0.02), r.z));
        reflected += share * f * lerp(low, skyDiffuse(r, false), clears(r.y, rough));
        mirror += share * f;
        seen += share;
        n += share * facet;
    }
    float fresnel = mirror / max(seen, 1e-6);
    reflected *= kept / max(mirror, 1e-6);
    n = normalize(n);
    if (away < TRACE_END) {
        float3 r = reflect(-v, n);
        float3 hit;
        float fade;
        if (trace(view, scene, depth, p, normalize(float3(r.x, max(r.y, 0.02), r.z)), gradientNoise(at + 5.588238 * float(shadow.frame & 63)), hit, fade))
            reflected = lerp(reflected, hit, fade * smoothstep(TRACE_END, 0.6 * TRACE_END, away));
    }

    // The sun off the facets at the half vector's slope.
    float3 l = sky.sun_direction.xyz;
    float3 h = normalize(v + l);
    float3 glint = 0;
    if (l.y > 0 && h.y > 0.05) {
        float2 z = -h.xz / h.y - slope;
        // Far off the sun's path is narrower than that variance has it, as the sea is darker there.
        float3 facets = spread * lerp(1, 0.6, smoothstep(1, 12, along));
        float2 var = facets.xy + 5e-6; // the sun's disc
        float det = var.x * var.y - facets.z * facets.z;
        float e = (z.x * z.x * var.y + z.y * z.y * var.x - 2 * z.x * z.y * facets.z) / det;
        float density = exp(-0.5 * e) / (2 * PI * sqrt(det));
        glint = min(density * fresnelSchlick(saturate(dot(v, h)), float3(0.02)).x / (4 * pow(h.y, 4) * max(seen, 0.01)), 4000) * sun;
        glint *= flashes(v, density * FACET_SPREAD * pixel * along / FACET_AREA) * clears(l.y, rough);
    }

    float path;
    float3 through = refracted(view, scene, depth, p, n, v, d, under, bed, behind, path);
    float3 light = sun + 2 * around;
    float3 body = inScattered(water, path, light);
    // A thin crest lets the light behind it through.
    body += transmittance(water, 0.6) * water.scattering.rgb * sun * saturate(p.y - sea.map.z) * pow(saturate(dot(-v, l)), 4);

    // Foam rides the breakers, and rings whatever stands in the sea.
    float ground = shore_map.SampleLevel(sky_sampler, mapUv(sea, bed.xz), 0).g + sea.map.z;
    float ring = (1 - smoothstep(0.01, 0.07, under)) * smoothstep(0.1, 0.25, bed.y - ground);
    Foam foam = foamOn(skin, drift, water.time, foamAmount(s.foam, ring, -1), pixel / sqrt(max(dot(n, v), 0.05)));
    float3 white = foamLight(foam, n, l, sun, around);

    float3 haze0 = applyHazeUv(0, p, uv);
    float3 surface = lerp(fresnel * reflected + glint + (1 - fresnel) * body, white, foam.cover);
    float3 colour = applyHazeUv(surface, p, uv) + (1 - foam.cover) * (1 - fresnel) * transmittance(water, path) * ((through - haze0) * SOAKED);
    return float4(colour, 1 + water.responsive);
}

/// `c`, the scene's light at `q`, just over the still sea: a film of the last waves lies on the sand and mirrors the sky,
/// and past its edge the sand stays damp.
float4 wetted(float2 at, float4 c, float3 q) {
    float h = q.y - sea.map.z;
    float2 uv = mapUv(sea, q.xz);
    float top = max(1.4 * sea.tile.z, 4 * sea.shore.w) + 0.05;
    if (h > top || h < -0.3 || any(uv < 0) || any(uv > 1)) return c;
    float ground = shore_map.SampleLevel(sky_sampler, uv, 0).g;
    float2 edge = runUp(sea.shore, q.xz, h);
    float damp = dampAt(sea.tile.z, q.xz, h);
    float left = exp(-edge.y / LIVE_DRAIN);
    float white = foamAmount(0, 0, edge.x - h);
    float share = liveShare(live, q.xz);
    if (share > 0) {
        float2 at_live = liveUv(live, q.xz);
        // Its edge is ragged, not the cells' steps.
        float2 off = 1.5 * (float2(valueNoise(q.xz / 0.21, 4096, 103), valueNoise(q.xz / 0.21, 4096, 104)) - 0.5);
        float4 flow = 0;
        [unroll] for (int i = 0; i < 4; i++) flow += 0.25 * live_flow.SampleLevel(sky_sampler, at_live + (off + float2(i & 1, i >> 1) * 1.6 - 0.8) / float(LIVE_SIDE), 0);
        left = lerp(left, flow.b, share);
        damp = lerp(damp, flow.a, share);
        white = lerp(white, live_shape.SampleLevel(sky_sampler, at_live, 0).a, share);
    }
    float3 v = normalize(view.eye.xyz - q);
    float3 bg = soaked(c.rgb, q, damp);
    // Its wet grains mirror a little of the sky, each its own way.
    if (damp > 0.01) bg += 0.03 * damp * damp * skyDiffuse(normalize(float3(-v.x, 0.7, -v.z)), false) * skyKept(q);
    // The film lies on the ground alone, not on what stands on it.
    float film = left * (1 - smoothstep(0.05, 0.12, abs(h - ground)));
    if (film > 0.01) {
        // It runs down the beach, and is as smooth as it is thin.
        float2 fall = groundRise(uv) + 0.012 * left * (float2(valueNoise(q.xz / 0.3, 4096, 101), valueNoise(q.xz / 0.3, 4096, 102)) - 0.5) * sea.grid.w;
        float3 up = normalize(float3(-fall.x, 1, -fall.y));
        float cosine = saturate(dot(v, up));
        float fresnel = fresnelSchlick(cosine, float3(0.02)).x * film;
        float3 r = reflect(-v, up);
        r = normalize(float3(r.x, max(r.y, 0.02), r.z));
        float3 reflected = skyDiffuse(r, false) * skyKept(q);
        float3 hit;
        float fade;
        if (trace(view, scene, depth, q + float3(0, 0.04, 0), r, gradientNoise(at + 5.588238 * float(shadow.frame & 63)), hit, fade)) reflected = lerp(reflected, hit, fade);
        float3 l = sky.sun_direction.xyz;
        float3 light = skyIrradiance(float3(0, 1, 0));
        uint cascade;
        float sunlit = sunVisibility(q, up, cascade);
        float facing = saturate(dot(up, l));
        float3 sun = sky.sun_illuminance.rgb * sunlit * facing;
        float3 mid = normalize(v + l);
        float3 glint = distributionGGX(saturate(dot(mid, up)), FILM_ALPHA) * visibilitySmithGGX(max(cosine, 1e-3), facing, FILM_ALPHA) * fresnelSchlick(saturate(dot(v, mid)), float3(0.02)) * sun * film;
        // A thin line of foam at the water's edge, and what the water left lying.
        Foam foam = foamAt(q.xz, white, length(view.eye.xyz - q) / view.proj_px / sqrt(max(v.y, 0.05)));
        float3 surface = lerp(fresnel * reflected + glint, foamLight(foam, up, l, sky.sun_illuminance.rgb * sunlit, light), foam.cover);
        float3 haze = applyHaze(0, q);
        bg = applyHaze(surface, q) + (1 - fresnel) * (1 - foam.cover) * (bg - haze);
    }
    // Moving water is on it: as the sea's surface writes.
    return float4(bg, 1 + water.responsive * film);
}

struct Out {
    float4 colour : SV_Target;
    float depth : SV_Depth;
};

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
Out fs_main(float4 position : SV_Position) {
    int3 px = int3(int2(position.xy), 0);
    Out o;
    o.colour = scene.Load(px);
    o.depth = depth.Load(px);
    float d = sea_depth.Load(px);
    if (d > o.depth) {
        o.colour = surface(position.xy, d, o.colour.rgb, o.depth);
        o.depth = d;
    } else if (o.depth > 0) {
        o.colour = wetted(position.xy, o.colour, worldAt(view, position.xy, o.depth));
    }
    return o;
}
