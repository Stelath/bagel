// Lays loose matter over the picture: its shadow on what the scene shows, what hangs in the air before that, and the grains
// that shaders/graindraw.slang summed.
import shared;
import fromdepth;
import sky;
import shadow;
import grain;
import extras;
import flow;

ConstantBuffer<Flight> flight;
ConstantBuffer<View> view;
Texture2D<float> depth;
StructuredBuffer<uint> sums;
StructuredBuffer<uint> reached;
StructuredBuffer<uint> veil;
ConstantBuffer<Flow> flow;
Texture3D<float4> lit;
Texture3D<float4> frost;
SamplerState air_sampler;
Texture2D<float4> picture;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// What grains and the air leave of the sun `local` from the eye.
float sunThrough(float3 local, float3 n) {
    float deep = 0;
    float2 p = veilAt(local, sky.sun_direction.xyz) - 0.5;
    if (all(p > 1) && all(p < float(VEIL_SIDE) - 2)) {
        uint i = uint(p.y) * VEIL_SIDE + uint(p.x);
        float2 f = frac(p);
        deep = lerp(lerp(float(veil[i]), float(veil[i + 1]), f.x), lerp(float(veil[i + VEIL_SIDE]), float(veil[i + VEIL_SIDE + 1]), f.x), f.y) / THICK_UNIT;
        deep *= saturate(4 * (1 - 2 * length(p / float(VEIL_SIDE) - 0.5)));
    }
    float3 uv = flowUv(flow, view.eye.xyz + local + n * 0.1);
    if (inFlow(uv)) deep += lit.SampleLevel(air_sampler, uv, 0).x;
    return exp(-deep);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    uint2 p = uint2(position.xy);
    float4 c = picture.Load(int3(p, 0));
    int2 q = int2(position.xy * flight.scene / view.size);
    float d = depth.Load(int3(q, 0));
    float ahead = view.near / max(d, view.near / NO_SURFACE);
    if (ahead < 16) {
        View seen = view;
        seen.size = flight.scene;
        float3 local = relativeAt(seen, q, d);
        float3 n = surfaceNormal(depth, seen, q, local);
        float through = sunThrough(local, n);
        // On a thick cloud there falls no shadow of what flies before it.
        if (PLUMES && c.a < 0) through = lerp(1, through, c.a + 2);
        if (through < 0.995) {
            // Of what the pixel shows only the sun's share goes: as much as a pale face there would have of it.
            float3 sun = sky.sun_illuminance.rgb * saturate(dot(n, sky.sun_direction.xyz)) * sunInAir(view.eye.xyz + local + n * 0.03);
            float3 around = max(giAt(view.eye.xyz + local), 1e-4);
            c.rgb *= (around + sun * through) / (around + sun);
        }
    }
    float4 hangs = frost.SampleLevel(air_sampler, float3(position.xy / view.size, sqrt(min(ahead / FROST_REACH, 1)) - 0.5 / float(FROST_SIZE.z)), 0);
    c.rgb = c.rgb * hangs.a + hangs.rgb;
    uint2 t = p / GRAIN_TILE;
    if (reached[t.y * flight.tiles.x + t.x] != flight.stamp) return c;
    uint i = sumAt(p, flight.tiles);
    float thick = float(sums[i]) / THICK_UNIT;
    if (thick <= 0) return c;
    float3 light = float3(sums[i + 1], sums[i + 2], sums[i + 3]) / (LIGHT_UNIT * thick);
    return float4(lerp(light, c.rgb, exp(-thick)), c.a);
}
