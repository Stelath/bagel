import shared;
import lighting;
import blade;

ConstantBuffer<View> view;
ConstantBuffer<Grass> grass;
StructuredBuffer<uint4> blades;
StructuredBuffer<uint> args;
RWStructuredBuffer<uint4> light;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint index = grass.first[1] + id.x;
    // Not `level`: SPIRV-Cross keeps the name, and in Metal it hides the sampling's `level()`.
    uint l = index < grass.first[2] ? 1 : 2;
    if (index >= grass.first[3] || index >= grass.first[l] + args[5 * l + 1] * grass.batch) return;
    GrassBlade k = grassBlade(grass, view.wind, blades[index], view.eye.xyz);
    uint4 o = 0;
    if (k.height > 0) {
        float3 face;
        float3 p = grassAlong(k, 0, face);
        float3 root = shadeGrass(grass, k, p, face, 0, 0, view.eye.xyz, 1);
        p = grassAlong(k, 1, face);
        float3 tip = shadeGrass(grass, k, p, face, 0, 1, view.eye.xyz, 1);
        o = uint4(packHalf(root.r) | packHalf(root.g) << 16, packHalf(root.b), packHalf(tip.r) | packHalf(tip.g) << 16, packHalf(tip.b));
    }
    light[id.x] = o;
}
