// How light goes through a thick cloud near by, of droplets, powder snow or dust, whatever carries it (src/render/volume.zig):
// thrown once, bent a little and still on the sun's way, and thrown many times, each by its own rule, since no sum of lobes on the
// way through the whole depth gives the white of a thick cloud and the grey of a thin one. No globals.
import shared;

/// A cloud as its owner hands it in.
interface IVolume {
    /// How thick it is at `p`, in optical depths a metre, with nothing finer than `wide` metres.
    static float thick(float3 p, float wide);
    /// The same from its cells alone, for shadow and light.
    static float coarse(float3 p);
    /// Where `p` is in its light's cells, 0 to 1.
    static float3 place(float3 p);
}

/// The share of what a grain takes from a ray that it does not merely send on within a degree or two, which shows as well as not
/// at all (Bouthors and others 2008): all that a march through the cloud counts.
static const float VOLUME_THROWN = 0.5;
/// The mean cosine of what is thrown (droplets of 20 micrometres; it hardly changes from 10 to 50).
static const float VOLUME_ONWARD = 0.763;
/// What is left of a depth for light that goes every way: VOLUME_THROWN (1 - VOLUME_ONWARD).
static const float VOLUME_EVEN = 0.1185;

/// The shares a steradian that are sent on at cosine `c` from the way the light went: x thrown once (Jendersie and d'Eon 2023,
/// without the narrow peak), y bent a few times.
float2 volumeLobes(float c) {
    static const float G = 0.5938, AL = 27.11;
    return float2(hgPhase(G, c) * (1 + AL * c * c) / (1 + AL * (1 + 2 * G * G) / 3), hgPhase(0.58, c));
}

/// The share a steradian of the sun's light that matter sends to the eye for each it throws, `deep` optical depths behind the sun.
float volumeDirect(float2 lobes, float deep) {
    float straight = exp(-VOLUME_THROWN * deep);
    return lobes.x * straight + lobes.y * (exp(-VOLUME_EVEN * deep) - straight);
}

/// The same of light thrown many times, in `many` as shaders/volumeround.slang leaves it: `way` from the eye, `apart` metres the
/// width of a cell. More comes from where there is more of it.
float3 volumeMany<V : IVolume>(Texture3D<float4> many, SamplerState clamped, float3 p, float3 way, float apart) {
    float3 back = many.SampleLevel(clamped, V.place(p - 0.5 * apart * way), 0).rgb;
    float3 ahead = many.SampleLevel(clamped, V.place(p + 0.5 * apart * way), 0).rgb;
    float mean = dot(back + ahead, 1.0 / 6), more = dot(ahead - back, 1.0 / 3) / apart;
    // Where next to nothing hangs, what little it changes says nothing of a way.
    float even = 3 * max(VOLUME_EVEN * V.coarse(p), 0.1 / apart) * mean;
    float flow = more / sqrt(max(even * even + more * more, 1e-12));
    return (back + ahead) * max(1 + 3 * VOLUME_ONWARD * flow, 0) / (8 * PI);
}

/// `deep`, what lies between `p` and the sun as cells have it, with what is finer than they are in the first of it, seen `steps`
/// metres on.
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

/// The `k`th way that level ground looks for the light a cloud sends down on it, and the share of all it gathers that comes from
/// about there. In rings, closest together low down: a wall as high as a man is all below 15 degrees from five metres off.
float3 volumeWay(uint k, out float share) {
    float2 ring = sin(0.5 * PI * pow(float2(k / 12, k / 12 + 1) / 8, 1.5));
    ring *= ring;
    share = (ring.y - ring.x) / 12;
    float rise = sqrt(0.5 * (ring.x + ring.y)), s, c;
    sincos((float(k % 12) + 0.5 * float(k / 12 & 1)) * (PI / 6), s, c);
    return float3(c * sqrt(1 - rise * rise), rise, s * sqrt(1 - rise * rise));
}

/// Mirrored by `Round` in src/render/volume.zig.
struct VolumeRound {
    uint4 size; // cells, w 1 to begin afresh
    float4 moved; // xyz cells its box has gone since `many` was left, w metres of a cell
    float4 lost; // rgb the share of light that a grain keeps, w which half of the cells, 0 or 1, this round is for
};
