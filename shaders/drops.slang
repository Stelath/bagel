// The light of water in drops, what falls (shaders/falls.slang) and what waves throw up (shaders/spray.slang). No globals.
import shared;
import sky;
import shadow;
import lighting;

/// The sun's share that reaches `p`: one lookup, as there are many drops and each covers a pixel or two.
float sunAt(float3 eye, float3 p) {
    uint cascade;
    float3 to = p - eye;
    float d = length(to);
    float lit = 1 - shadowedAir(to / d, d, 1, 1);
    if (shadow.terrain != 0) {
        float2 uv = (p.xz - shadow.ground.xy) / (shadow.ground.z * shadow.ground.w);
        lit = min(lit, shadow_maps.SampleCmpLevelZero(shadow_compare, float3(uv, float(CASCADES)), (p.y + shadow.ground_depth.z - shadow.ground_depth.x) * shadow.ground_depth.y));
    }
#ifdef WEATHER
    lit *= cloudShadow(p);
#endif
    return lit;
}

/// The light a white lump of water at `p` sends to the eye: the sun's, by a lobe each way (it glows with the sun behind
/// it), and the sky's from the open side `out_dir`, the rest of the sphere being
/// what is behind it.
float3 waterLight(float3 eye, float3 p, float3 out_dir, float sun) {
    float3 v = normalize(eye - p);
    float c = dot(v, -sky.sun_direction.xyz);
    float g = 0.72;
    float forward = (1 - g * g) / (4 * PI * pow(1 + g * g - 2 * g * c, 1.5));
    float phase = 0.10 + 0.10 * (1 - c) + 0.8 * forward;
    float3 open = skyIrradiance(normalize(out_dir + float3(0, 0.6, 0)));
    float3 ambient = lerp(giAt(p), open, 0.4);
    return sky.sun_illuminance.rgb * sun * phase + ambient * (0.8 / PI);
}

/// The sun through a lone clear drop at `p`: against a white card's, 4 with the sun behind it, a hundredth of one from the
/// side, and a little back towards the sun. A fit to rays traced through a sphere of water.
float3 clearLight(float3 eye, float3 p, float sun) {
    float turned = acos(clamp(dot(normalize(eye - p), -sky.sun_direction.xyz), -1, 1)) * (180 / PI);
    float seen = 4 * exp(-pow(turned / 28, 1.5)) + 0.1 * smoothstep(130, 142, turned);
    // What is behind it shows through, which the drop's own alpha leaves.
    return sky.sun_illuminance.rgb * (sun * seen / PI);
}
