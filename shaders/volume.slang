import shared;

interface IVolume {
    static float thick(float3 p, float wide);
    static float coarse(float3 p);
    static float3 place(float3 p);
}

/// Bouthors and others 2008.
static const float VOLUME_THROWN = 0.5;
static const float VOLUME_ONWARD = 0.763;
static const float VOLUME_EVEN = 0.1185;

/// Jendersie and d'Eon 2023, without the narrow peak.
float2 volumeLobes(float c) {
    static const float G = 0.5938, AL = 27.11;
    return float2(hgPhase(G, c) * (1 + AL * c * c) / (1 + AL * (1 + 2 * G * G) / 3), hgPhase(0.58, c));
}

float volumeDirect(float2 lobes, float deep) {
    float straight = exp(-VOLUME_THROWN * deep);
    return lobes.x * straight + lobes.y * (exp(-VOLUME_EVEN * deep) - straight);
}

float3 volumeMany<V : IVolume>(Texture3D<float4> many, SamplerState clamped, float3 p, float3 way, float apart) {
    float3 back = many.SampleLevel(clamped, V.place(p - 0.5 * apart * way), 0).rgb;
    float3 ahead = many.SampleLevel(clamped, V.place(p + 0.5 * apart * way), 0).rgb;
    float mean = dot(back + ahead, 1.0 / 6), more = dot(ahead - back, 1.0 / 3) / apart;
    float even = 3 * max(VOLUME_EVEN * V.coarse(p), 0.1 / apart) * mean;
    float flow = more / sqrt(max(even * even + more * more, 1e-12));
    return (back + ahead) * max(1 + 3 * VOLUME_ONWARD * flow, 0) / (8 * PI);
}

float volumeNear<V : IVolume>(float3 p, float3 sun, float wide, float3 steps, float deep) {
    float3 stand = 0.5 * float3(steps.x + steps.y, steps.z - steps.x, 2 * (steps.z - steps.y));
    float fine = 0, coarse = 0;
    [unroll] for (uint i = 0; i < 3; i++) {
        float3 there = p + sun * steps[i];
        fine += stand[i] * V.thick(there, wide);
        coarse += stand[i] * V.coarse(there);
    }
    return max(deep + fine - coarse, fine);
}

static const uint VOLUME_WAYS = 96;

float3 volumeWay(uint k, out float share) {
    float2 ring = sin(0.5 * PI * pow(float2(k / 12, k / 12 + 1) / 8, 1.5));
    ring *= ring;
    share = (ring.y - ring.x) / 12;
    float rise = sqrt(0.5 * (ring.x + ring.y)), s, c;
    sincos((float(k % 12) + 0.5 * float(k / 12 & 1)) * (PI / 6), s, c);
    return float3(c * sqrt(1 - rise * rise), rise, s * sqrt(1 - rise * rise));
}

struct VolumeRound {
    uint4 size;
    float4 moved;
    float4 lost;
};
