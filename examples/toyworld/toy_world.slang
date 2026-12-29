// A cartoon's planet: a flat blue ball with flat white clouds, day and dusk and night in three tones, and its air as two
// rings. It asks the engine's planet (shaders/planet.slang) where the ground, the clouds and the sun are, and paints them
// its own way.
import shared;
import sky;
import air;
import lighting;
import planet;

struct ToyWorld : ISky {
    static float3 behind(float3 dir) {
        Sightline l = Sightline.along(dir);
        if (!l.lands) {
            float above = l.lowest() - world.air.ground_radius;
            float lit = smoothstep(-0.3, 0.1, dot(normalize(l.at(max(-world.air.camera_radius * l.up, 0))), l.sun));
            return (above < 25 ? float3(0.35, 0.75, 1) : above < 60 ? float3(0.1, 0.3, 0.7) : float3(0.01, 0.01, 0.04)) * lit * sky.top_illuminance / (2 * PI);
        }
        float3 p = l.at(l.air.y);
        float day = dot(normalize(p), l.sun);
        float3 paint = weatherAt(p) > 0.4 ? float3(0.95) : world.sea.rgb;
        return paint * (day > 0.3 ? 1 : day > 0 ? 0.55 : 0.08) * sky.top_illuminance / PI;
    }
};
