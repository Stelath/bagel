// The last pass: exposure, then the tone curve, from the scene-referred colour target to the surface, which is
// not sRGB-encoded by its format.
import shared;

ConstantBuffer<Tone> tone;
Texture2D<float4> scene;
StructuredBuffer<float> adapted; // shaders/meter.slang's: EV below open ground the scene's light sits, as followed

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

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    float3 c = scene.Load(int3(int2(position.xy), 0)).rgb * (tone.exposure * exp2(-adapted[0]));
    if (tone.curve == 1) return float4(srgbEncode(acesFitted(c)), 1);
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
        float y = dot(c, luma);
        float product = 1;
        float3 bloom = 0;
        float exposure = tone.exposure * exp2(-adapted[0]);
        const int2 offsets[4] = { int2(-1,0), int2(1,0), int2(0,-1), int2(0,1) };
        [unroll] for (int j=0; j<4; j++) {
            float3 neighbour = scene.Load(int3(clamp(p + offsets[j], int2(0,0), last), 0)).rgb;
            neighbour *= exposure;
            product *= 0.015 + max(0, dot(neighbour,luma));
            // Short, soft halation from bright gaps between the leaves.
            bloom += min(max(neighbour - 0.8, 0), 3);
        }
        float detail = clamp(log2(0.015 + max(y,0)) - log2(product) * 0.25, -0.9, 0.9);
        mapped = agx(c * exp2(0.24 * detail) + 0.004 * bloom);
        float gray = dot(mapped, luma);
        mapped = lerp(mapped, mapped * mapped * (3 - 2 * mapped), lerp(0.32, 0.72, smoothstep(0.12, 0.46, gray)));
        // Compress yellow-green highlights while keeping deep foliage cool.
        float green = smoothstep(0.015, 0.17, mapped.g - max(mapped.r, mapped.b));
        float leaf = green * (1 - smoothstep(0.36, 0.63, gray));
        mapped *= lerp(float3(1), float3(0.92,0.91,1.02), leaf);
        mapped = saturate(lerp(dot(mapped, luma).xxx, mapped, 1.09 - 0.085 * green - 0.16 * smoothstep(0.48, 0.9, gray)));
        // AgX leaves about ten levels of 255 of bluish light in the deepest shade of leaves. Take that floor off.
        const float floor_level = 0.038;
        mapped = saturate((mapped - floor_level) / (1 - floor_level));
    }
    return float4(mapped, 1);
}
