// Quilez 2015, "Texture Repetition", its third technique.
import shared;
import lighting;

struct Varied : ITextures {
    static Shift shift(Material m, float3 place) {
        Shift o = { 0, 0, 0 };
        if (m.vary.x <= 0 || m.alpha_cutoff != 0) return o;
        float n = 9 * noise(place / m.vary.x);
        float patch = floor(n);
        float along = n - patch;
        o.first = by(patch);
        o.second = by(patch + 1);
        o.share = smoothstep(0.35, 0.65, along);
        if (o.share >= 1) {
            o.first = o.second;
            o.share = 0;
        }
        return o;
    }

    static float2 by(float patch) {
        return frac(patch * float2(0.7548777, 0.5698403));
    }

    static float noise(float3 p) {
        float3 i = floor(p);
        float3 f = p - i;
        f = f * f * (3 - 2 * f);
        float sum = 0;
        [unroll] for (uint k = 0; k < 8; k++) {
            uint3 o = uint3(k & 1, (k >> 1) & 1, k >> 2);
            int3 c = int3(i) + int3(o);
            float3 w = lerp(1 - f, f, float3(o));
            sum += w.x * w.y * w.z * hash01(uint2(uint(c.x) * 73856093u ^ uint(c.y) * 19349663u, uint(c.z) * 83492791u), 417);
        }
        return sum;
    }
};
