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
    return float4(mapped, 1);
}
