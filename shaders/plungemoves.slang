import shared;
import seawaves;
import plunge;

ConstantBuffer<View> view;
ConstantBuffer<Sea> sea;
Texture3D<float2> gap;
Texture3D<float> label;
SamplerState linearClamp;
Texture2D<float> depth;
[format("rgba16f")] WTexture2D<float4> moves;

float2 waterAt(float3 p, float ago, bool by_edge) {
    Plunge w = sea.plunge;
    w.at.xz -= ago * w.goes.xy;
    float3 q = inWave(w, p);
    float2 shape = w.at.w * gap.SampleLevel(linearClamp, sliceOf(q), 0);
    float which = by_edge ? shape.y : stillAt(w, label.SampleLevel(linearClamp, cellOf(q), 0), q.z);
    return float2(shape.x, which);
}

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint2 size;
    moves.GetDimensions(size.x, size.y);
    uint2 c = uint2(id.x % size.x, id.x / size.x);
    if (c.y >= size.y) return;
    float4 come = 0;
    float2 at = 2 * float2(c) + 1;
    float d = depth.Load(int3(int2(at), 0));
    Plunge w = sea.plunge;
    if (d > 0 && any(w.goes.xy != 0)) {
        float3 p = view.eye.xyz + viewWay(view, float2(at.x / view.size.x * 2 - 1, 1 - at.y / view.size.y * 2)) * view.near / d;
        bool by_edge = false;
        float2 here = waterAt(p, 0, true);
        if (takesOver(w, p) && abs(here.x) < 0.1) {
            by_edge = here.y < 3.7 && inWave(w, p).z > 58;
            if (!by_edge) here = waterAt(p, 0, false);
            float3 roll = float3(w.way.x, 0, w.way.y);
            float3 was = p;
            [loop] for (uint k = 1; k <= 5; k++) {
                float ago = min(0.25 * float(k), 1);
                static const float E = 0.03;
                float2 off = here - waterAt(was, ago, by_edge);
                float2 a = (waterAt(was + E * roll, ago, by_edge) - waterAt(was - E * roll, ago, by_edge)) / (2 * E);
                float2 b = (waterAt(was + float3(0, E, 0), ago, by_edge) - waterAt(was - float3(0, E, 0), ago, by_edge)) / (2 * E);
                float aa = dot(a, a) + 0.02;
                float bb = dot(b, b) + 0.02;
                float ab = dot(a, b);
                float2 step = float2(bb * dot(a, off) - ab * dot(b, off), aa * dot(b, off) - ab * dot(a, off)) / (aa * bb - ab * ab);
                step *= min(1, 0.15 / max(length(step), 1e-6));
                was += step.x * roll + float3(0, step.y, 0);
            }
            come.yzw = p - was;
        }
    }
    moves.Store(c, come);
}
