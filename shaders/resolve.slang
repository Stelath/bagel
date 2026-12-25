// The resolve: one full-screen pass that shades every pixel of the visibility buffer once. It finds the
// pixel's triangle from its id, recomputes the barycentric coordinates and their screen derivatives from the
// triangle's projected corners (Burns and Hunt 2013, "The Visibility Buffer: A Cache-Friendly Approach to
// Deferred Shading"; as in The Forge's visibility buffer), interpolates, reads the material with explicit
// gradients and lights the pixel. Voxel splats are shaded from their record (`shadeVoxel`), found from their id
// through the far list. Pixels with no id get the sky; the terrain's are left to its forward draw. Built again with
// WIND, which moves the triangle as the visibility pass did and lights it where it stands without wind (`wind_rest`).
import shared;
import lighting;
import shading;
import shadow;
import sky;

ConstantBuffer<View> view;
Texture2D<uint> ids;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<Material> materials;
StructuredBuffer<uint> far_list; // shaders/far.slang's
StructuredBuffer<uint4> voxels; // see FAR_RECORDS
// Each kind's arrays by size class: base colours (sRGB), normal maps, metallic-roughness.
Texture2DArray<float4> b0, b1, b2, b3;
Texture2DArray<float4> n0, n1, n2, n3;
Texture2DArray<float4> r0, r1, r2, r3;
SamplerState material_sampler;

/// Perspective-correct barycentric coordinates at one pixel, and how they change one pixel right and one down.
struct Barycentrics {
    float3 at;
    float3 dx;
    float3 dy;
};

/// `c0`, `c1`, `c2` are the triangle's corners in clip space, `ndc` the pixel centre in normalised device
/// coordinates, `size` the surface in pixels.
Barycentrics barycentrics(float4 c0, float4 c1, float4 c2, float2 ndc, float2 size) {
    float3 inv_w = 1 / float3(c0.w, c1.w, c2.w);
    float2 p0 = c0.xy * inv_w.x;
    float2 p1 = c1.xy * inv_w.y;
    float2 p2 = c2.xy * inv_w.z;
    float2 a = p2 - p1;
    float2 b = p0 - p1;
    float inv_det = 1 / (a.x * b.y - a.y * b.x);
    // Each corner's weight divided by its w is linear in screen space; these are its slopes per NDC unit.
    float3 ddx = float3(p1.y - p2.y, p2.y - p0.y, p0.y - p1.y) * inv_det * inv_w;
    float3 ddy = float3(p2.x - p1.x, p0.x - p2.x, p1.x - p0.x) * inv_det * inv_w;
    float ddx_sum = ddx.x + ddx.y + ddx.z;
    float ddy_sum = ddy.x + ddy.y + ddy.z;
    float2 d = ndc - p0;
    float interp_inv_w = inv_w.x + d.x * ddx_sum + d.y * ddy_sum;
    float interp_w = 1 / interp_inv_w;
    float3 w_at = float3(inv_w.x, 0, 0) + d.x * ddx + d.y * ddy;
    Barycentrics o;
    o.at = interp_w * w_at;
    // One pixel is 2 / size NDC units, and NDC y runs up while pixels run down.
    float2 pixel = float2(2, -2) / size;
    ddx *= pixel.x;
    ddy *= pixel.y;
    ddx_sum *= pixel.x;
    ddy_sum *= pixel.y;
    o.dx = (w_at + ddx) / (interp_inv_w + ddx_sum) - o.at;
    o.dy = (w_at + ddy) / (interp_inv_w + ddy_sum) - o.at;
    return o;
}

/// The splat numbered `splat` in the order of the far list's splat starts: the last voxel draw starting at or before
/// it, then its instance and record there.
float3 voxel(uint splat) {
    uint base = far_list[2 * FAR_SLOTS + FAR_SLOTS] <= splat ? FAR_SLOTS : 0;
    // Most scenes have <= 8 voxel levels (16 slots per pass); narrow the search window before bisecting.
    uint lo = base;
    uint hi = far_list[2 * FAR_SLOTS + base + 16] > splat ? base + 15 : base + FAR_SLOTS - 1;
    while (lo < hi) {
        uint mid = (lo + hi + 1) >> 1;
        if (far_list[2 * FAR_SLOTS + mid] <= splat) lo = mid;
        else hi = mid - 1;
    }
    FarLevel l = farLevel(voxels, (lo % FAR_SLOTS) / 2);
    uint local = splat - far_list[2 * FAR_SLOTS + lo];
    uint index = far_list[FAR_HEADER + far_list[lo] + local / l.count];
    Instance inst = instances[index];
    uint record = l.first + local % l.count;
    float3 world = voxelCentre(l, inst, voxels[view.far_positions + record / 4][record % 4]);
    // By instance and record, not by splat: culling renumbers the splats.
    uint4 r = voxels[FAR_RECORDS + record];
    uint kind = r.w & 63;
    Material m = (Material)0; // `Look.no_material`
    if (kind != 63) m = materials[farMaterials(voxels, (lo % FAR_SLOTS) / 2) + kind];
    return shadeVoxel(r, m, record + index * 7919u, inst.rotation, world, view.eye.xyz, float4(inst.position, inst.scale));
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    uint id = ids.Load(int3(int2(position.xy), 0));
    if (id == NO_ID) return float4(skyBehind(viewRay(view, position.xy)), 1);
    if (id == TERRAIN_ID || id == CANOPY_ID || isGrass(id)) discard; // their own passes shade them
    if (id >= VOXEL_BASE) return float4(voxel(id - VOXEL_BASE), 1);
    Pair p = draws[id >> 7];
    Cluster cl = clusters[p.cluster & CLUSTER_MASK];
    Instance inst = instances[p.instance];
    uint first = cl.index_offset + (id & 127) * 3;
    Vertex v[3];
    Material m = materials[materialIndex(cl)];
    float3 w[3];
    float4 c[3];
#ifdef WIND
    float3 rest[3];
    bool moves = any(m.wind > 0) && windStrength(view.wind, inst.position) > 0;
    WindAt a = (WindAt)0;
    WindJoint joint = (WindJoint)0;
    if (moves) {
        a = windAt(view.wind, inst.position);
        // Its first corner's leaf for all three: only a reduced triangle joins two, and those are drawn far off.
        joint = windJoint(view.wind, a, m.wind, inst.rotation, inst.scale, vertices[indices[first]].pivot);
    }
#endif
    for (int k = 0; k < 3; k++) {
        v[k] = vertices[indices[first + k]];
        w[k] = (inst.position - view.eye.xyz) + rotate(inst.rotation, v[k].position) * inst.scale;
#ifdef WIND
        rest[k] = w[k];
        if (moves) w[k] += windOffsetAt(view.wind, a, m.wind, joint, rotate(inst.rotation, v[k].position) * inst.scale);
#endif
        c[k] = projectRelative(view, w[k]);
    }
    float2 ndc = float2(position.x / view.size.x * 2 - 1, 1 - position.y / view.size.y * 2);
    Barycentrics b = barycentrics(c[0], c[1], c[2], ndc, view.size);
    // Differentiate triangle-local edges to keep distant world translations out of the tangent basis.
    float3 e1 = w[1]-w[0], e2 = w[2]-w[0];
    float3 local = w[0] + b.at.y*e1 + b.at.z*e2;
    float3 world = view.eye.xyz + local;
    float3 p_dx = b.dx.y * e1 + b.dx.z * e2;
    float3 p_dy = b.dy.y * e1 + b.dy.z * e2;
    float3 place = (b.at.x * v[0].position + b.at.y * v[1].position + b.at.z * v[2].position) * inst.scale;
    float2 uv[3] = { float2(v[0].u, v[0].v), float2(v[1].u, v[1].v), float2(v[2].u, v[2].v) };
    float2 uv_at = b.at.x * uv[0] + b.at.y * uv[1] + b.at.z * uv[2];
    float2 uv_dx = b.dx.x * uv[0] + b.dx.y * uv[1] + b.dx.z * uv[2];
    float2 uv_dy = b.dy.x * uv[0] + b.dy.y * uv[1] + b.dy.z * uv[2];
    float3 normal = rotate(inst.rotation, b.at.x * v[0].normal + b.at.y * v[1].normal + b.at.z * v[2].normal);
    // Counter-clockwise faces are front faces; seen from behind, the face's normal points away from the eye.
    bool back = dot(cross(w[1] - w[0], w[2] - w[0]), -local) < 0;
#ifdef WIND
    wind_rest = view.eye.xyz + (rest[0] + b.at.y*(rest[1]-rest[0]) + b.at.z*(rest[2]-rest[0]));
    wind_rested = true;
    shadows_sway = !moves;
    if (moves) {
        float3 before = cross(rest[1]-rest[0], rest[2]-rest[0]);
        float3 after = cross(w[1]-w[0], w[2]-w[0]);
        if (min(dot(before,before), dot(after,after)) > 1e-14) {
            float3 axis = cross(normalize(before),normalize(after));
            normal = normalize(normal + cross(axis, normal));
        }
    }
#endif
    Surface s = surfaceOf(m, place, world, normal, back, uv_at, uv_dx, uv_dy, p_dx, p_dy, b0, b1, b2, b3, n0, n1, n2, n3, r0, r1, r2, r3, material_sampler);
    float3 n01 = v[1].normal - v[0].normal;
    float3 n02 = v[2].normal - v[0].normal;
    s.bend = length(b.dx.y * n01 + b.dx.z * n02) + length(b.dy.y * n01 + b.dy.z * n02);
    if (s.foliage) {
        s.base_color *= leafTint(inst.position);
        // Scans of small plants carry the pale sheen of the light they were taken in.
        if (m.wind.z == 0 && sky.ground_albedo.w > 0) s.base_color *= float3(0.50, 0.66, 0.34);
        // Retain close leaf normals, then share a broad lobe within each spray.
        if (m.wind.z > 0 && sky.sun_direction.w > 0) {
            float3 joint = rotate(inst.rotation,branchRoot(v[0].pivot.w)) * inst.scale;
            float3 outward = local - (inst.position - view.eye.xyz) - joint;
            outward *= rsqrt(max(dot(outward,outward),0.04));
            if (dot(s.normal,outward)<0) outward = -outward;
            float3 clump = normalize(s.normal + 0.46*smoothstep(8,48,length(local))*outward);
            if (dot(clump,local)<0) s.normal=clump;
        }
    } else if (m.wind.w < 0 || (m.wind.x > 0 && sky.sun_direction.w > 0)) {
        float footprint = max(length(p_dx),length(p_dy));
        bool stone = m.wind.w < 0;
        if (stone) s.base_color *= lerp(float3(1),mineralTint(world,footprint),0.65);
        float foot = 1-smoothstep(0.06,1.25,world.y-inst.position.y);
        float shelter = saturate(0.55+0.35*s.normal.z+0.25*s.normal.y);
        float patch = valueNoise(world.xz*1.45 + world.y*float2(0.9,-0.67),2048,51);
        float growth = smoothstep(0.48,0.85,0.64*patch+0.36*shelter+0.12*sky.fog.w);
        float moss = growth * (stone ? saturate(0.32+0.50*s.normal.y+0.32*foot) : foot);
        moss *= 1-smoothstep(0.15,0.6,footprint);
        s.base_color *= lerp(float3(1),float3(0.51,0.76,0.34),moss);
        s.roughness = lerp(s.roughness,0.91,moss);
    }
#ifdef WIND
    float crown = s.foliage ? crownExposure(wind_rest, float4(inst.position, inst.scale)) : 1;
#else
    float crown = s.foliage ? crownExposure(s.position, float4(inst.position, inst.scale)) : 1;
#endif
    return float4(shade(s, view.eye.xyz, nearShadow(position.xy), 1, crown), 1);
}
