import shared;

ConstantBuffer<View> view;
ConstantBuffer<List> list;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<Material> materials;
Texture2DArray<float4> b0, b1, b2, b3;
SamplerState material_sampler;

struct VsOutOpaque {
    float4 position : SV_Position;
    nointerpolation uint id : ID;
};

struct VsOutAlpha {
    float4 position : SV_Position;
    float2 uv : TEXCOORD;
    nointerpolation uint id : ID;
    nointerpolation uint mat_dither : MATDITHER;
};

[shader("vertex")]
VsOutOpaque vs_opaque(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOutOpaque o;
    o.position = float4(0, 0, -1, 1);
    uint pair = list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid);
    o.id = pair << 7 | vid / 3;
    Pair p = draws[pair];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[p.instance];
    Vertex v = standing(cl, vertices[indices[cl.index_offset + vid]]);
    float3 world = (inst.position - view.eye.xyz) + rotate(inst.rotation, v.position) * inst.scale;
#ifdef WIND
    if (view.wind.field.y > 0) {
        float4 r = materials[materialIndex(cl)].wind;
        if (any(r > 0)) world += windOffset(view.wind, instances, windStood(view.wind, instances, p.instance, r.x), r, inst.rotation, inst.scale, v.position, feetOf(cl, v.joints));
    }
#endif
    o.position = projectRelative(view, world);
    return o;
}

[shader("vertex")]
VsOutAlpha vs_alpha(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOutAlpha o;
    o.position = float4(0, 0, -1, 1);
    o.uv = float2(0, 0);
    uint pair = list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid);
    o.id = pair << 7 | vid / 3;
    Pair p = draws[pair];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    uint mat = materialIndex(cl);
    o.mat_dither = mat | ((p.cluster >> 28) << 24);
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[p.instance];
    Vertex v = standing(cl, vertices[indices[cl.index_offset + vid]]);
    float3 world = (inst.position - view.eye.xyz) + rotate(inst.rotation, v.position) * inst.scale;
#ifdef WIND
    if (view.wind.field.y > 0) {
        float4 r = materials[mat].wind;
        if (any(r > 0)) world += windOffset(view.wind, instances, windStood(view.wind, instances, p.instance, r.x), r, inst.rotation, inst.scale, v.position, feetOf(cl, v.joints));
    }
#endif
    o.position = projectRelative(view, world);
    o.uv = float2(v.u, v.v);
    return o;
}

struct VsOutShadow {
    float4 position : SV_Position;
    nointerpolation uint gives : GIVES;
};

[shader("vertex")]
VsOutShadow vs_shadow(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VsOutShadow o = { float4(0, 0, -1, 1), 0 };
    uint pair = list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid);
    Pair p = draws[pair];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    if (vid >= triangleCount(cl) * 3) return o;
    Instance inst = instances[p.instance];
    Vertex v = standing(cl, vertices[indices[cl.index_offset + vid]]);
    float4 r = materials[materialIndex(cl)].wind;
    float3 world = inst.position + rotate(inst.rotation, v.position) * inst.scale;
#ifdef WIND
    if (view.wind.field.y > 0 && any(r > 0)) world += windOffset(view.wind, instances, windStood(view.wind, instances, p.instance, r.x), r, inst.rotation, inst.scale, v.position, feetOf(cl, v.joints));
#endif
    o.position = mul(view.view_proj, float4(world, 1.0));
    o.gives = any(r.xyz > 0) ? 1 : 0;
    return o;
}

/// Wyman and McGuire 2017.
float cutoffAt(float cutoff, uint2 pixel) {
    if (view.frame == 0 || cutoff <= 0) return cutoff;
    uint h = pixel.x * 0x8da6b343u ^ pixel.y * 0xd8163841u ^ view.frame * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return cutoff + (float(h >> 8) / 16777216.0 - 0.5) * min(cutoff, 1 - cutoff);
}

[shader("fragment")]
uint fs_opaque(VsOutOpaque input) : SV_Target {
    return input.id;
}

[shader("fragment")]
uint fs_alpha(VsOutAlpha input) : SV_Target {
    uint2 px = uint2(input.position.xy);
    if ((bayer(px) ^ view.dither) < (input.mat_dither >> 24)) discard;
    Material m = materials[input.mat_dither & 0xffffffu];
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, input.uv, ddx(input.uv), ddy(input.uv));
    float threshold = cutoffAt(m.alpha_cutoff, px);
    if (m.two_sided != 0) threshold = lerp(m.alpha_cutoff, threshold, 0.18);
    if (base.a * m.base_color_factor.a < threshold) discard;
    return input.id;
}

[shader("fragment")]
float fs_shadow(VsOutShadow input) : SV_Depth {
    return shadowDepth(input.position.z, input.gives != 0);
}

[shader("fragment")]
float fs_shadow_alpha(VsOutAlpha input) : SV_Depth {
    if (bayer(uint2(input.position.xy)) < (input.mat_dither >> 24)) discard;
    Material m = materials[input.mat_dither & 0xffffffu];
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, input.uv, ddx(input.uv), ddy(input.uv));
    if (base.a * m.base_color_factor.a < m.alpha_cutoff) discard;
    return shadowDepth(input.position.z, any(m.wind.xyz > 0));
}
