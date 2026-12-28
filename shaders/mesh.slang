// The forward pass: plain meshes, drawn after the resolve into the same colour and depth targets and lit by
// the same code.
import shared;
import lighting;
import shading;

ConstantBuffer<Camera> camera;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> visible;

struct VsIn {
    float3 position : POSITION;
    float3 normal : NORMAL;
};

struct VsOut {
    float4 position : SV_Position;
    float3 world : POSITION;
    float3 normal : NORMAL;
};

[shader("vertex")]
VsOut vs_main(VsIn v, uint instance : SV_InstanceID) {
    Instance inst = instances[visible[instance]];
    VsOut o;
    o.world = inst.position + rotate(inst.rotation, v.position) * inst.scale;
    o.position = projected(camera.view_proj, camera.eye.xyz, o.world);
    o.normal = rotate(inst.rotation, v.normal);
    return o;
}

[shader("fragment")]
Shaded fs_main(VsOut input) : SV_Target {
    Surface s;
    s.position = input.world;
    s.normal = normalize(input.normal);
    s.base_color = camera.color.rgb;
    s.metallic = 0;
    s.roughness = 0.7;
    s.foliage = false;
    s.veined = false;
    s.cloth = false;
    s.through = 1;
    s.geo = s.normal;
    s.round = s.normal;
    s.bend = 0;
    return shaded(shade(s, camera.eye.xyz), camera.color.w);
}
