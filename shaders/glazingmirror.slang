import shared;
import sky;

ConstantBuffer<View> view;
StructuredBuffer<Glazing> glazing;
Texture2D<float4> last_lit;
Texture2D<float> depth;

[shader("vertex")]
MirrorOut vs_mirror(uint vid : SV_VertexID) {
    return MirrorOut(view, glazing, vid);
}

static const uint MIRROR_STEPS = 28;
static const float MIRROR_FAR = 60;
static const float MIRROR_NEAR = 0.15;

float behindShown(float3 at, out float2 uv) {
    float4 clip = projectRelative(view, at);
    uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
    if (clip.w <= 0 || any(uv <= 0) || any(uv >= 1)) return -1e9;
    return clip.w - view.near / max(depth.Load(int3(int2(uv * view.size), 0)), 1e-7);
}

[shader("fragment")]
float4 fs_mirror(MirrorOut input) : SV_Target {
    float2 px = input.position.xy * 2;
    if (view.near / input.position.z > view.near / max(depth.Load(int3(int2(px), 0)), 1e-7) + 0.02) discard;
    if (gi.history != 1) return 0;
    float3 local = input.world - view.eye.xyz;
    float3 d = reflect(normalize(local), facing(glazing[input.pane], view.eye.xyz));
    float jitter = frac(52.9829189 * frac(dot(floor(input.position.xy) + 5.588238 * float(gi.frame & 63), float2(0.06711056, 0.00583715))));
    float grow = pow(MIRROR_FAR / MIRROR_NEAR, 1.0 / MIRROR_STEPS);
    float last = 0.02;
    float t = MIRROR_NEAR * lerp(1, grow, jitter);
    float2 uv;
    for (uint i = 0; i < MIRROR_STEPS; i++) {
        float over = behindShown(local + d * t, uv);
        if (over > 0 && over < 1.5 * (t - last) + 0.1) {
            float lo = last;
            float hi = t;
            for (uint k = 0; k < 5; k++) {
                float mid = 0.5 * (lo + hi);
                if (behindShown(local + d * mid, uv) > 0) hi = mid;
                else lo = mid;
            }
            over = behindShown(local + d * hi, uv);
            if (over > 0.06 * hi + 0.05) break;
            float4 clip = mul(gi.last_view_proj, float4(input.world + d * hi - gi.last_eye.xyz, 1));
            float2 was = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
            if (clip.w <= 0 || any(was <= 0) || any(was >= 1)) break;
            float2 rim = min(min(was, 1 - was), min(uv, 1 - uv));
            return float4(last_lit.Load(int3(int2(was * gi.scene), 0)).rgb, smoothstep(0, 0.04, min(rim.x, rim.y)));
        }
        last = t;
        t *= grow;
    }
    return 0;
}
