// The last pass: exposure, then the tone curve, from the scene-referred colour target to the surface, which is
// not sRGB-encoded by its format. Built again with LENS, which adds what the lens does to the light before the curve
// and the grade and the film's grain after it (src/render/lens.zig).
import shared;

ConstantBuffer<Tone> tone;
Texture2D<float4> scene;
StructuredBuffer<float> adapted; // shaders/meter.slang's: EV below open ground the scene's light sits, as followed
#ifdef LENS
import regions;
ConstantBuffer<Lens> lens;
Texture2D<float4> glare; // shaders/glare.slang's, a quarter of the surface's size
SamplerState lens_sampler; // linear, clamped to the edges
StructuredBuffer<float4> regions; // shaders/eyeregions.slang's
StructuredBuffer<float> sun_seen; // shaders/glaresun.slang's: the share of the sun's disc in sight

/// The scene around `uv` as a soft lens draws it: a disc of 8 taps growing towards the corners, where the colours part too.
float3 softened(float2 uv, float2 size, float2 out_ndc, float radius) {
    float2 along = normalize(out_ndc * size + 1e-6);
    float3 sum = 0, weights = 0;
    for (uint i = 0; i < 8; i++) {
        float angle = i * 2.39996323;
        float2 o = sqrt((i + 0.5) / 8) * float2(cos(angle), sin(angle));
        // Blue is drawn a little larger than red, so its light here comes from nearer the centre.
        float3 w = 1 + dot(out_ndc, out_ndc) * dot(o, along) * float3(0.45, 0, -0.45);
        sum += w * scene.SampleLevel(lens_sampler, uv + o * radius / size, 0).rgb;
        weights += w;
    }
    return sum / weights;
}

/// The scene between its pixels, as sharp as at them: five bilinear taps of a Catmull-Rom filter (Jimenez 2016), each
/// counting less the brighter it is, so that nothing rings around the sun.
float3 between(float2 uv, float2 size) {
    float2 at = uv * size;
    float2 centre = floor(at - 0.5) + 0.5;
    float2 f = at - centre;
    float2 w0 = f * (-0.5 + f * (1 - 0.5 * f));
    float2 w1 = 1 + f * f * (-2.5 + 1.5 * f);
    float2 w3 = f * f * (-0.5 + 0.5 * f);
    float2 w12 = 1 - w0 - w3;
    float2 middle = (centre + (w12 - w1) / w12) / size;
    float2 before = (centre - 1) / size;
    float2 after = (centre + 2) / size;
    float3 taps[5] = { float3(middle.x, before.y, w12.x * w0.y), float3(before.x, middle.y, w0.x * w12.y), float3(middle, w12.x * w12.y),
                       float3(after.x, middle.y, w3.x * w12.y), float3(middle.x, after.y, w12.x * w3.y) };
    float4 sum = 0;
    [unroll] for (uint i = 0; i < 5; i++) {
        float3 c = scene.SampleLevel(lens_sampler, taps[i].xy, 0).rgb;
        sum += taps[i].z / (1 + tone.exposure * dot(c, float3(0.2126, 0.7152, 0.0722))) * float4(c, 1);
    }
    return max(sum.rgb / max(sum.w, 1e-4), 0);
}

/// How much brighter or darker `c` is to be drawn, in stops, as a camera sharpens its own picture: what stands out from the
/// four pixels around it by brightness stands out more. Within a stop, so that no edge gets a wide halo.
float sharpened(float3 c, float2 uv, float2 size, float exposure) {
    const float3 luma = float3(0.2126, 0.7152, 0.0722);
    const int2 offsets[4] = { int2(-1,0), int2(1,0), int2(0,-1), int2(0,1) };
    float around = 0;
    [unroll] for (uint i = 0; i < 4; i++) around += 0.25 * log2(0.004 + exposure * dot(scene.SampleLevel(lens_sampler, uv + offsets[i] / size, 0).rgb, luma));
    return clamp(lens.white.w * (log2(0.004 + dot(c, luma)) - around), -1, 1);
}

/// A drop stuck to the glass bends the scene behind it and throws it out of focus.
float3 bead(float2 p, float seconds, float wet) {
    int2 cell = int2(floor(p));
    float2 centre = 0.5 + 0.54 * (float2(hashCell(cell, 4096, 21), hashCell(cell, 4096, 23)) - 0.5);
    float large = hashCell(cell, 4096, 25);
    float life = frac(seconds * 0.125 + hashCell(cell, 4096, 28));
    centre.y += 0.10 * life * life * large;
    float2 d = frac(p) - centre;
    d.y *= 1 - 0.12 * large;
    float radius = 0.035 + 0.11 * large * large;
    float amount = smoothstep(0, 0.08, wet - hashCell(cell, 4096, 26)) * smoothstep(0, 0.12, min(life, 1 - life));
    amount *= 1 - smoothstep(0.5, 1, length(d) / radius);
    return float3(-d * amount, radius * amount);
}

/// Drops on the glass far out of focus, at `p` in heights of the picture: each covers its share of the lens (a) all over a disc of `radius`
/// and sends in there what it gathers from far round about, upside down (rgb, times that share).
float4 discs(float2 p, float2 size, float seconds, float wet, float radius) {
    float4 sum = 0;
    float side = 3.2 * radius;
    int2 at = int2(floor(p / side));
    [unroll] for (int k = 0; k < 9; k++) {
        int2 cell = at + int2(k % 3, k / 3) - 1;
        if (hashCell(cell, 4096, 31) > wet) continue;
        float life = frac(seconds * 0.125 + hashCell(cell, 4096, 33));
        float drop = hashCell(cell, 4096, 35);
        // The largest stand well over the rest, and are no circles.
        float large = drop * drop * drop;
        float2 d = p - (float2(cell) + float2(hashCell(cell, 4096, 37), hashCell(cell, 4096, 39) + 0.12 * life * life * large)) * side;
        float turn = 2 * PI * hashCell(cell, 4096, 41);
        float along = dot(d, float2(cos(turn), sin(turn)));
        float odd = lens.mix_b.w;
        float out = length(d) / (radius * lerp(0.85 + 0.5 * large, 0.4 + 1.6 * large, odd)) * (1 + lerp(0.25, 0.4, odd) * large * (along * along / max(dot(d, d), 1e-9) - 0.5));
        if (out >= 1.1) continue;
        // The film of water about a large one's edge draws more light together than its middle.
        float rim = odd * large * smoothstep(0.7, 1, out);
        float share = (lerp(0.08, 0.45, large) + 0.1 * rim) * smoothstep(1.1, lerp(0.55, 0.88, odd * large), out) * smoothstep(0, 0.12, min(life, 1 - life));
        float3 light = 0, weights = 0;
        [unroll] for (uint i = 0; i < 4; i++) {
            float2 from = (p - 1.5 * d + 0.28 * float2(cos(1.57 * i + turn), sin(1.57 * i + turn))) * float2(size.y / size.x, 1);
            float3 c = glare.SampleLevel(lens_sampler, saturate(from), 0).rgb;
            // What is bright shines through it all over.
            float w = dot(c, float3(0.2126, 0.7152, 0.0722)) + 1e-4;
            light += w * c;
            weights += w;
        }
        sum = sum * (1 - share) + share * float4(light / weights * (1 + 0.35 * rim), 1);
    }
    return sum;
}

/// Display values through the grade, then the grain.
float3 finish(float3 c, float2 pixel) {
    const float3 luma = float3(0.2126, 0.7152, 0.0722);
    c = float3(dot(lens.mix_r.rgb, c), dot(lens.mix_g.rgb, c), dot(lens.mix_b.rgb, c));
    c = pow(max(c * lens.slope.rgb + lens.offset.rgb, 0), lens.power.rgb);
    float y = dot(c, luma);
    c = lerp(y.xxx, c, lens.mix_r.w);
    if (lens.grain > 0) {
        // Another part of the noise every frame, of about unit deviation; most in the mid-tones, none in black or white.
        float n = 5 * valueNoise(pixel / lens.grain_cell + 1000 * float2(hash01(uint2(lens.frame, 0), 5), hash01(uint2(lens.frame, 1), 5)), 4096) - 2.5;
        y = saturate(y);
        c += lens.grain * 4 * y * (1 - y) * n;
    }
    // Wide glare is smoother than 8 bits.
    return saturate(c + (frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715)))) - 0.5) / 255);
}
#else
float3 finish(float3 c, float2 pixel) {
    return c;
}
#endif

/// AgX (Sobotka), the common minimal fit by Wrensch: the default look, sigmoid fitted to 6th order. Its output
/// is already encoded for the display.
float3 agx(float3 c) {
    // Rows of these are the columns of the GLSL original, so mul(c, m) is its m * c.
    const float3x3 inset = float3x3(0.842479062253094, 0.0423282422610123, 0.0423756549057051,
                                    0.0784335999999992, 0.878468636469772, 0.0784336,
                                    0.0792237451477643, 0.0791661274605434, 0.879142973793104);
    const float3x3 outset = float3x3(1.19687900512017, -0.0528968517574562, -0.0529716355144438,
                                     -0.0980208811401368, 1.15190312990417, -0.0980434501171241,
                                     -0.0990297440797205, -0.0989611768448433, 1.15107367264116);
    const float min_ev = -12.47393;
    const float max_ev = 4.026069;
    // Half precision loses smooth highlight gradients in the polynomial.
    float3 x = (clamp(log2(max(mul(c, inset), 1e-10)), min_ev, max_ev) - min_ev) / (max_ev - min_ev);
    float3 x2 = x * x;
    float3 x4 = x2 * x2;
    x = 15.5 * x4 * x2 - 40.14 * x4 * x + 31.96 * x4 - 6.868 * x2 * x + 0.4298 * x2 + 0.1191 * x - 0.00232;
    return saturate(mul(x, outset));
}

/// The response of the eye's cones (Naka and Rushton 1966), encoded for the display: steeper through the middle than film,
/// so it suits light whose range `Environment.eyes` has narrowed. Each kind of cone answers a little to all light, which
/// bleaches what is very bright; the rest of the colour is held by half. The strongest colours, such as the sun through a
/// leaf, give way before the display's own limit flattens them.
float3 cones(float3 c) {
    const float3 luma = float3(0.2126, 0.7152, 0.0722);
    const float steep = 1.18;
    const float half_at = 0.1924; // where the response is half its most: middle grey comes out at 0.48
    float y = max(dot(c, luma), 1e-6);
    c = max(lerp(c, y.xxx, 0.06), 0);
    float3 each = 1 / (1 + pow(half_at / max(c, 1e-6), steep));
    float whole = 1 / (1 + pow(half_at / y, steep));
    float3 held = whole * sqrt(c / y);
    float3 seen = (lerp(each, held, 0.4 * (1 - smoothstep(0.7, 0.95, whole))) - 0.006) / 0.955;
    float grey = dot(seen, luma);
    float3 off = seen - grey;
    float strong = max(max(abs(off.r), abs(off.g)), abs(off.b));
    return saturate(grey + off / (1 + 1.5 * max(strong - 0.28, 0)));
}

/// The ACES reference rendering and output transforms for an sRGB display, fitted by Hill. Linear output.
float3 acesFitted(float3 c) {
    const float3x3 input = float3x3(0.59719, 0.35458, 0.04823,
                                    0.07600, 0.90834, 0.01566,
                                    0.02840, 0.13383, 0.83777);
    const float3x3 output = float3x3(1.60475, -0.53108, -0.07367,
                                     -0.10208, 1.10813, -0.00605,
                                     -0.00327, -0.07276, 1.07602);
    float3 x = mul(input, c);
    x = (x * (x + 0.0245786) - 0.000090537) / (x * (0.983729 * x + 0.4329510) + 0.238081);
    return saturate(mul(output, x));
}

float3 srgbEncode(float3 c) {
    return select(c <= 0.0031308, c * 12.92, 1.055 * pow(c, 1 / 2.4) - 0.055);
}

/// How much brighter `c`, the picture at `at` in pixels, is to be drawn, in stops, for the detail that shaders/taa.slang lost by reading
/// its history between the pixels. Never past the pixels beside it, and half of what would bring all of it back, which would sharpen the
/// grain with it.
float regained(float3 c, float2 at, float exposure) {
    float2 size;
    scene.GetDimensions(size.x, size.y);
    const float3 luma = float3(0.2126, 0.7152, 0.0722);
    const int2 beside[4] = { int2(-1,0), int2(1,0), int2(0,-1), int2(0,1) };
    float l = log2(0.004 + dot(c, luma)), low = l, high = l, around = 0;
    [unroll] for (uint i = 0; i < 4; i++) {
#ifdef LENS
        float3 there = scene.SampleLevel(lens_sampler, (at + beside[i]) / size, 0).rgb;
#else
        float3 there = scene.Load(int3(clamp(int2(at) + beside[i], int2(0, 0), int2(size) - 1), 0)).rgb;
#endif
        float n = log2(0.004 + exposure * dot(there, luma));
        low = min(low, n);
        high = max(high, n);
        around += 0.25 * n;
    }
    return clamp(l + 0.5 * tone.regain * (l - around), low, high) - l;
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    float3 c = scene.Load(int3(int2(position.xy), 0)).rgb * (tone.exposure * exp2(-adapted[0]));
#ifndef LENS
    if (tone.regain > 0) c *= exp2(regained(c, position.xy, tone.exposure * exp2(-adapted[0])));
#else
    float2 lens_size;
    scene.GetDimensions(lens_size.x, lens_size.y);
    float2 uv = position.xy / lens_size;
    float2 ndc = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    if (lens.bend.x != 0) {
        ndc = unbent(lens.bend, ndc);
        uv = float2(ndc.x, -ndc.y) * 0.5 + 0.5;
    }
    // Of the way to the corners, squared.
    float out2 = dot(ndc, ndc) * 0.5;
    float radius = lerp(lens.softness, lens.corner_softness, out2);
    if (lens.ray_x.w > 0 && lens.mix_g.w == 0) {
        float2 p = position.xy / lens_size.y;
        float3 drop = bead(p * 4.5, lens.ray_y.w, lens.ray_x.w) / 4.5 + bead(p * 13, lens.ray_y.w, lens.ray_x.w) / 13;
        uv = saturate(uv + drop.xy * lens_size.y / lens_size);
        radius += 0.48 * drop.z * lens_size.y;
    }
    if ((lens.bend.x != 0 || (lens.ray_x.w > 0 && lens.mix_g.w == 0)) && radius < 0.7) c = between(uv, lens_size) * (tone.exposure * exp2(-adapted[0]));
    if (radius > 0) c = lerp(c, softened(uv, lens_size, float2(ndc.x, -ndc.y), radius) * (tone.exposure * exp2(-adapted[0])), saturate(radius / 0.7));
    if (tone.regain > 0) c *= exp2(saturate(1 - radius) * regained(c, uv * lens_size, tone.exposure * exp2(-adapted[0])));
    if (lens.white.w > 0) c *= exp2(sharpened(c, uv, lens_size, tone.exposure * exp2(-adapted[0])));
    if (lens.mix_g.w > 0) {
        float4 drops = discs(position.xy / lens_size.y, lens_size, lens.ray_y.w, lens.ray_x.w, lens.mix_g.w);
        c = c * (1 - drops.a) + drops.rgb * (tone.exposure * exp2(-adapted[0]));
    }
    // What reaches the film: the share not scattered, and what is scattered here from elsewhere.
    float3 direct = lens.white.rgb * ((1 - lens.glare) * exp2(-lens.vignette * out2));
    float3 to_sun = normalize(lensRay(lens.ray_z.w, lens.ray_z.xyz, lens.ray_z.xyz + ndc.x * lens.ray_x.xyz + ndc.y * lens.ray_y.xyz)) - lens.sun.xyz;
    float3 scattered = lens.glare * glare.SampleLevel(lens_sampler, uv, 0).rgb + lens.sun_glare.rgb * (sun_seen[0] / (dot(to_sun, to_sun) + 1e-4));
    scattered *= lens.white.rgb * (tone.exposure * exp2(-adapted[0] - lens.vignette * out2));
    c = c * direct + scattered;
    if (lens.eyes.w != 0) c = seen(regions, lens.eyes, c, uv);
#endif
    if (tone.curve == 1) return float4(finish(srgbEncode(acesFitted(c)), position.xy), 1);
    if (tone.curve == 5) return float4(finish(srgbEncode(saturate(c)), position.xy), 1);
    if (tone.curve == 4) return float4(finish(cones(c), position.xy), 1);
    float3 mapped = agx(c);
    if (tone.curve == 2) {
        // Smooth S curve, preserving both endpoints of the display range.
        mapped = lerp(mapped, mapped * mapped * (3 - 2 * mapped), 0.36);
    }
    if (tone.curve == 3) {
        // Limit detail recovery in log luminance. Never add colour fringes at
        // leaf edges or amplify a specular sample outside its neighbourhood.
        const float3 luma = float3(0.2126, 0.7152, 0.0722);
        uint width, height;
        scene.GetDimensions(width, height);
        int2 last = int2(width, height) - 1;
        int2 p = int2(position.xy);
#ifdef LENS
        p = int2(uv * lens_size);
#endif
        float y = dot(c, luma);
        float product = 1;
        float3 bloom = 0;
        float exposure = tone.exposure * exp2(-adapted[0]);
        const int2 offsets[4] = { int2(-1,0), int2(1,0), int2(0,-1), int2(0,1) };
        [unroll] for (int j=0; j<4; j++) {
            float3 neighbour = scene.Load(int3(clamp(p + offsets[j], int2(0,0), last), 0)).rgb;
            neighbour *= exposure;
#ifdef LENS
            neighbour = neighbour * direct + scattered;
#endif
            product *= 0.015 + max(0, dot(neighbour,luma));
            // Short, soft halation from bright gaps between the leaves.
            bloom += min(max(neighbour - 0.8, 0), 3);
        }
        float detail = clamp(log2(0.015 + max(y,0)) - log2(product) * 0.25, -0.9, 0.9);
#ifdef LENS
        // A soft lens leaves no such detail.
        detail *= saturate(1 - radius);
#endif
        mapped = agx(c * exp2(0.24 * detail) + 0.004 * bloom);
        float gray = dot(mapped, luma);
        mapped = lerp(mapped, mapped * mapped * (3 - 2 * mapped), lerp(0.32, 0.72, smoothstep(0.12, 0.46, gray)));
        // Compress yellow-green highlights while keeping deep foliage cool.
        float green = smoothstep(0.015, 0.17, mapped.g - max(mapped.r, mapped.b));
        float leaf = green * (1 - smoothstep(0.36, 0.63, gray));
        mapped *= lerp(float3(1), float3(0.92,0.91,1.02), leaf);
        mapped = saturate(lerp(dot(mapped, luma).xxx, mapped, 1.09 - 0.085 * green - 0.16 * smoothstep(0.48, 0.9, gray)));
        // AgX leaves about ten levels of 255 of bluish light in the deepest shade of leaves. Take that floor off.
        const float floor_level = 0.03;
        mapped = saturate((mapped - floor_level) / (1 - floor_level));
    }
    return float4(finish(mapped, position.xy), 1);
}
