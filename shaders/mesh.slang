import shared;

ConstantBuffer<Camera> camera;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> visible;

struct VsIn {
    float3 position : POSITION;
    float3 normal : NORMAL;
};

struct VsOut {
    float4 position : SV_Position;
    float3 normal : NORMAL;
};

[shader("vertex")]
VsOut vs_main(VsIn v, uint instance : SV_InstanceID) {
    Instance inst = instances[visible[instance]];
    VsOut o;
    float3 world = inst.position + rotate(inst.rotation, v.position) * inst.scale;
    o.position = mul(camera.view_proj, float4(world, 1.0));
    o.normal = rotate(inst.rotation, v.normal);
    return o;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    float light = saturate(dot(normalize(input.normal), normalize(float3(0.4, 0.8, 0.3)))) * 0.8 + 0.2;
    return float4(light, light, light, 1.0);
}
