struct Water {
    float4 absorption;
    float4 scattering;
    float time;
    float ripples;
    float responsive;
    uint _pad0;
};

float3 transmittance(Water w, float path) {
    return exp(-(w.absorption.rgb + w.scattering.rgb) * path);
}

float3 inScattered(Water w, float path, float3 illuminance) {
    float3 sigma_t = max(w.absorption.rgb + w.scattering.rgb, 1e-6);
    return w.scattering.rgb / sigma_t * (1 - transmittance(w, path)) * illuminance / (4 * 3.14159265358979);
}
