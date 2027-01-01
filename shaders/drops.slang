import shared;
import sky;
import shadow;
import lighting;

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

float3 clearLight(float3 eye, float3 p, float sun) {
    float turned = acos(clamp(dot(normalize(eye - p), -sky.sun_direction.xyz), -1, 1)) * (180 / PI);
    float seen = 4 * exp(-pow(turned / 28, 1.5)) + 0.1 * smoothstep(130, 142, turned);
    return sky.sun_illuminance.rgb * (sun * seen / PI);
}
