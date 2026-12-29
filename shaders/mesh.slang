// The forward pass: plain meshes, drawn after the resolve into the same colour and depth targets and lit by
// the same code.
import shared;
import lighting;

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
    o.position = mul(camera.view_proj, float4(o.world, 1.0));
    o.normal = rotate(inst.rotation, v.normal);
    return o;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    // shortcut: plain meshes have no material yet, so every one is mid grey; give them one when a game needs it.
    Surface s;
    s.position = input.world;
    s.normal = normalize(input.normal);
    s.base_color = 0.5;
    s.metallic = 0;
    s.roughness = 0.7;
    s.foliage = false;
    s.geo = s.normal;
    s.rest = s.position;
    s.wet = 1;
    return float4(shade(s, camera.eye.xyz), 1);
}
