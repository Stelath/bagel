// What a plume carries, a frame on (src/render/plume.zig): gone with the air and with eddies finer than its cells, kept sharp by
// reading it with a cubic, and filled where jets throw it up.
import shared;
import plume;

ConstantBuffer<Plume> plume;
Texture3D<float4> air; // this frame's
Texture3D<float4> matter;
Texture3D<float4> noise;
SamplerState clamped;
SamplerState tiled;
[format("rgba16f")] WTexture3D<float4> next;

/// Catmull-Rom from eight blended reads, within what lies nearest; x alone, the rest as it lies between the cells.
float4 matterAt(float3 uv, float3 size) {
    float4 plain = matter.SampleLevel(clamped, uv, 0);
    if (plain.x <= 0) return plain;
    float3 p = uv * size - 0.5, i = floor(p), f = p - i;
    float3 w0 = f * (-0.5 + f * (1 - 0.5 * f)), w1 = 1 + f * f * (-2.5 + 1.5 * f), w2 = f * (0.5 + f * (2 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
    float3 w12 = w1 + w2, t0 = (i - 0.5) / size, t12 = (i + 0.5 + w2 / w12) / size, t3 = (i + 2.5) / size;
    // The corner reads weigh next to nothing and are left out.
    float sum = 0, total = 0;
    float w = w12.x * w12.y * w12.z;
    sum += w * matter.SampleLevel(clamped, t12, 0).x; total += w;
    [unroll] for (uint a = 0; a < 3; a++) {
        float3 lo = t12, hi = t12;
        lo[a] = t0[a]; hi[a] = t3[a];
        float side = w / w12[a];
        sum += side * (w0[a] * matter.SampleLevel(clamped, lo, 0).x + w3[a] * matter.SampleLevel(clamped, hi, 0).x);
        total += side * (w0[a] + w3[a]);
    }
    return float4(clamp(sum / total, 0.6 * plain.x, 1.5 * plain.x), plain.yzw);
}

/// The push of eddies `finer` than the widest, that last `turnover` seconds.
float3 eddies(float3 p, float finer, float turnover) {
    float at = plume.scene.z / turnover, late = frac(at);
    float3 sum = 0;
    [unroll] for (uint k = 0; k < 2; k++) {
        float3 other = frac(float3(0.38, 0.71, 0.13) * (floor(at) + float(k)));
        sum += (k == 0 ? 1 - late : late) * noise.SampleLevel(tiled, p * (finer / PLUME_TILE) + other, 0).yzw;
    }
    return sum / sqrt(late * late + (1 - late) * (1 - late));
}

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 size = 2 * plume.size.xyz;
    uint3 c = uint3(id.x % size.x, id.x / size.x % size.y, id.x / (size.x * size.y));
    if (c.z >= size.z) return;
    float dt = plume.clock.x;
    float3 side = plumeSide(plume);
    float3 p = plume.corner.xyz + (float3(c) + 0.5) * 0.5 * plume.corner.w;
    float4 m = 0;
    if (plume.turn.w == 0) {
        float4 v = air.SampleLevel(clamped, (p - plume.corner.xyz) / side, 0);
        v = air.SampleLevel(clamped, (p - 0.5 * dt * v.xyz - plume.corner.xyz) / side, 0);
        float3 at = (p - plume.was.xyz) / side;
        float3 carried = matter.SampleLevel(clamped, saturate(at), 0).yzw;
        // Eddies the air's cells leave out, which go with the matter and turn over: ones that stayed would comb it into threads.
        float3 fine = v.w > 0.02 ? eddies(p - carried, 1, 0.16) + 0.6 * eddies(p - carried, 2.7, 0.07) : 0;
        float3 gone = dt * (v.xyz + max(v.w, 0) * fine - float3(0, plume.clock.y, 0));
        float3 from = (p - gone - plume.was.xyz) / side;
        if (all(from > 0) && all(from < 1)) {
            m = matterAt(from, float3(size));
            m.x *= exp(-dt * plume.wind.w);
            m.x = max(m.x - 0.02 * dt, 0);
            // Where that draws the noise out it lets go of the matter, the sooner the longer it has grown.
            float3 e = plume.corner.w / side;
            float drawn = 0;
            [unroll] for (uint a = 0; a < 3; a++) {
                float3 o = 0; o[a] = e[a];
                float3 by = matter.SampleLevel(clamped, saturate(from + o), 0).yzw - matter.SampleLevel(clamped, saturate(from - o), 0).yzw;
                drawn += dot(by, by);
            }
            m.yzw = (m.yzw + gone) * exp(-dt * (1 + 30 * sqrt(drawn) / (2 * plume.corner.w)));
        }
    }
    for (uint i = 0; i < plume.size.w; i++) {
        PlumeJet j = plume.jets[i];
        float w = within(j, p);
        if (w <= 0) continue;
        float puffed = noise.SampleLevel(tiled, p / PLUME_TILE, 0).x * 0.6 + noise.SampleLevel(tiled, p * (0.31 / PLUME_TILE) + 0.37, 0).x * 0.8;
        float thick = j.velocity.w * lerp(1, 2.2 * smoothstep(0.45, 0.95, puffed), j.along.w);
        m = lerp(m, float4(max(thick, m.x), 0, 0, 0), w);
    }
    if (p.y < plume.was.w) m.x = 0;
    next.Store(c, m.x > 1e-4 ? m : 0);
}
