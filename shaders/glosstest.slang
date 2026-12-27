// The test of how wide reflections are blended (`glossBlur` and what follows it in shaders/shared.slang) and of `foldShare`,
// which `zig build test` builds for the CPU by way of C++. Prints what is wrong, then "done".
import shared;

/// What repeated blending adds to the square of a reflection's width along an axis, in texels, once it has settled: the
/// filter's three weights, and the past's, taken from between texels, which spreads it by 1/6 on average.
float widened(float s) {
    float beside = glossBeside(s), past = glossPast(s);
    float filter = 2 * beside / (1 + 2 * beside), width = 0;
    for (int frame = 0; frame < 400; frame++) width = past * (width + 1.0 / 6) + filter;
    return width;
}

void expect(bool right, int line, float got) {
    if (!right) printf("glosstest %d: %f\n", line, got);
}

export __extern_cpp int main() {
    const float texel = 1.0 / 935; // 1080 lines across 60 degrees
    float before = 0;
    for (int i = 0; i <= 1000; i++) {
        float blur = i / 1000.0, s = glossShare(blur), wide = sqrt(widened(s)), third = blur * GLOSS_WIDEST / 3;
        expect(abs(wide - third) < 0.01, 1, blur);
        // No step, and no less for a wider one.
        expect(s >= before && s - before < 0.01, 2, blur);
        before = s;
        float3 light = float3(0, 0.5, 2);
        expect(all(abs(withShare(light, blur, 0.5)) == light) && abs(shareIn(withShare(light, blur, 0.5)) - blur) < 0.072, 3, blur);
    }
    expect(glossShare(0) == 0 && glossPast(0) == 0 && glossBeside(0) == 0, 4, glossShare(0));
    expect(glossShare(1) == 1 && abs(glossPast(1) - 0.9) < 1e-6 && glossBeside(1) == 0.5, 5, glossShare(1));
    // A mirror, and any surface where it meets what it mirrors.
    expect(glossBlur(0, 2, 2, 0, texel) == 0, 6, glossBlur(0, 2, 2, 0, texel));
    expect(glossBlur(0.05, 0, 2, 0, texel) < 1e-5, 7, glossBlur(0.05, 0, 2, 0, texel));
    // Roughness 0.12: as a sheet it blurs more than is ever blended, as a ball 16 cm in radius it stays sharp, and a rod of 1 cm
    // is blended or would sparkle.
    expect(glossBlur(0.0144, 2, 2.7, 0, texel) == 1, 8, glossBlur(0.0144, 2, 2.7, 0, texel));
    expect(glossPast(glossShare(glossBlur(0.0144, 2, 2.7, 1 / 0.16, texel))) < 0.25, 9, glossBlur(0.0144, 2, 2.7, 1 / 0.16, texel));
    expect(glossBlur(0.0144, 2, 2.7, 1 / 0.01, texel) == 1, 10, glossBlur(0.0144, 2, 2.7, 1 / 0.01, texel));
    // Light the same all over, light that goes with the share left open, half of each, and places all left the same.
    for (int i = 0; i < 3; i++) {
        float3 left = 0;
        float y = 0;
        for (int k = 0; k < 8; k++) {
            float open = 0.5 + 0.5 * k / 7.0, light = 3 * (1 - i / 2.0 * (1 - open));
            left += float3(open, open * open, open * light) / 8;
            y += light / 8;
        }
        expect(abs(foldShare(left, y) - i / 2.0) < 0.06, 11, foldShare(left, y));
    }
    expect(abs(foldShare(float3(0.6, 0.36, 1.2), 2) - 1) < 1e-4, 12, foldShare(float3(0.6, 0.36, 1.2), 2));
    printf("done\n");
    return 0;
}
