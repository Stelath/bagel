// A cartoon's surfaces: one flat tone in the sun and one out of it, whatever the material's gloss. The colours are the
// materials' own, and the light around still reaches them, so they sit in the same air and the same place as realistic ones.
import shared;
import sky;
import lighting;

struct Cel : ISurface {
    static float3 respond(Surface s, Light light, float3 v, float gloss) {
        // Leaves face every way: a crown is lit or shaded by what stands before it, near by as far off.
        float facing = s.foliage || s.cloth ? 1 : dot(s.normal, light.to);
        float lit = smoothstep(0.10, 0.13, facing) * smoothstep(0.45, 0.55, light.seen);
        // The sun's full strength: `light.colour` has the soft edges of its shadows in it.
        return s.base_color * sky.sun_illuminance.rgb * 0.6 * lit / PI;
    }

    static float3 respondAround(Surface s, Around around, float3 v, float gloss) {
        return s.base_color * around.light / PI;
    }
}
