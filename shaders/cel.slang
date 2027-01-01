import shared;
import sky;
import lighting;

struct Cel : ISurface {
    static float3 respond(Surface s, Light light, float3 v, float gloss) {
        float facing = s.foliage || s.cloth ? 1 : dot(s.normal, light.to);
        float lit = smoothstep(0.10, 0.13, facing) * smoothstep(0.45, 0.55, light.seen);
        return s.base_color * light.open * 0.6 * lit / PI;
    }

    static float3 respondAround(Surface s, Around around, float3 v, float gloss) {
        return s.base_color * around.light / PI;
    }
}
