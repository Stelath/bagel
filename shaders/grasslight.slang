// The light of the grass's second and third levels (src/render/grass.zig), a blade at a time at its root and its
// tip, after the shadow cascades and the indirect light's gather and before the forward pass, which interpolates
// it along the blade (shaders/grass.slang). The side lit is the one facing the eye, the normal not turned across
// the blade; the contact shadows, which fade out over the same distances, are left to the near level.
import shared;
import lighting;
import blade;

ConstantBuffer<View> view;
ConstantBuffer<Grass> grass;
StructuredBuffer<uint4> blades;
StructuredBuffer<uint> args; // grassgen.slang's `DrawArgs`, 5 words a level: the second its instances of `Grass.batch` blades
RWStructuredBuffer<uint4> light; // per blade from `Grass.first[1]` on: xy the root's rgb in f16, zw the tip's

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint index = grass.first[1] + id.x;
    // Not `level`: SPIRV-Cross keeps the name, and in Metal it hides the sampling's `level()`.
    uint l = index < grass.first[2] ? 1 : 2;
    if (index >= grass.first[3] || index >= grass.first[l] + args[5 * l + 1] * grass.batch) return;
    GrassBlade k = grassBlade(grass, blades[index], view.eye.xyz);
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
