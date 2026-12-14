// The far field: one camera-facing square per voxel of the level selection picked, for every instance of one voxel
// draw (shaders/far.slang). Its side is the voxel's times the root of the area its surfaces block towards the eye, so
// a splat covers a pixel centre about as often as what it replaces; one under a pixel grows to a pixel and is kept
// with probability its area, by a hash fixed per instance and voxel, since rows of smaller ones fall between pixel
// centres in step. The visibility passes draw them with fs_id, writing depth and VOXEL_ID; the forward pass draws
// them again at equal depth with fs_shade, which shades from the record alone (see `shadeVoxel`). The draw's slot
// comes in through its base vertex (slot << 20), since core WebGPU has no first instance.
import shared;
import sky;
import lighting;

ConstantBuffer<View> view;
StructuredBuffer<Instance> instances;
StructuredBuffer<FarLevel> far_levels;
StructuredBuffer<uint> far_list; // shaders/far.slang's
StructuredBuffer<uint4> voxels; // `baked.Voxel`
StructuredBuffer<uint> positions; // each record's voxel: x | y << 10 | z << 20

struct VsOut {
    float4 position : SV_Position;
    nointerpolation float3 world : WORLD;
    nointerpolation uint record : RECORD;
    nointerpolation uint instance : INSTANCE;
    nointerpolation uint dither : DITHER;
};

float unorm8(uint x, uint shift) {
    return float((x >> shift) & 0xff) / 255.0;
}

float snorm8(uint x, uint shift) {
    int v = int((x >> shift) & 0xff);
    if (v > 127) v -= 256;
    return max(float(v) / 127.0, -1.0);
}

float4 conjugate(float4 q) {
    return float4(-q.xyz, q.w);
}

/// A value in [0, 1) from two words and a salt.
float hash01(uint2 p, uint salt) {
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0;
}

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint slot = vid >> 20;
    FarLevel l = far_levels[(slot % FAR_SLOTS) / 2];
    uint record = l.first + ((vid & 0xfffff) >> 2);
    uint corner = vid & 3;
    uint index = far_list[FAR_HEADER + far_list[slot] + iid];
    Instance inst = instances[index];
    uint4 r = voxels[record];
    uint p = positions[record];
    float h = l.origin.w;
    float3 local = l.origin.xyz + (float3(p & 1023, (p >> 10) & 1023, p >> 20) + 0.5) * h;
    float3 world = inst.position + rotate(inst.rotation, local) * inst.scale;
    float3 to_eye = view.eye.xyz - world;
    float dist = length(to_eye);
    float3 v = rotate(conjugate(inst.rotation), to_eye / dist);
    float3 coverage = float3(unorm8(r.x, 24), unorm8(r.y, 0), unorm8(r.y, 8));
    float side = h * inst.scale * sqrt(dot(abs(v), coverage));
    float px = side * view.proj_px / dist;
    if (px < 1) side = hash01(uint2(index, record), 7) < px * px ? side / max(px, 1e-6) : 0;
    float2 c = float2((corner & 1) != 0 ? 0.5 : -0.5, (corner & 2) != 0 ? 0.5 : -0.5) * side;
    VsOut o;
    o.position = mul(view.view_proj, float4(world + normalize(view.ray_x.xyz) * c.x + normalize(view.ray_y.xyz) * c.y, 1));
    o.world = world;
    o.record = record;
    o.instance = index;
    o.dither = 16;
    if ((slot & 1) != 0) {
        float3 centre = inst.position + rotate(inst.rotation, l.bounds.xyz) * inst.scale;
        o.dither = ditherOf(view, length(centre - view.eye.xyz) - switchDistance(view, l.size, switchOf(view, l.switch_px), inst.scale));
    }
    return o;
}

/// The (1 / 4 pi) integral of |n.v| |n.l| (1 + 7.5 n.B.n), by coefficients fitted to the exact integrals.
float absCosines(float3x3 b, float3 v, float3 l) {
    float c = dot(v, l);
    if (c < 0) {
        l = -l;
        c = -c;
    }
    c = min(c, 1);
    float g0 = (2 / (3 * PI)) * (sqrt(1 - c * c) + (PI / 2 - acos(c)) * c);
    float bc = 0.04211 + 0.007576 * c - 0.03568 * c * c;
    float dc = 0.04121 * c + 0.01364 * c * c * c;
    return g0 + 7.5 * (bc * (dot(v, mul(b, v)) + dot(l, mul(b, l))) + 2 * dc * dot(v, mul(b, l)));
}

/// The sun's cosine as the viewer sees the voxel: two-sided leaves (share f) weighted by |n.v| and lit by |n.l|,
/// opaque surfaces (share o, mean normal `o_sum` = o times theirs) weighted by max(n.v, 0) and lit by max(n.l, 0),
/// under the normal density (1 + 3 a.n + 7.5 n.B.n) / 4 pi, with tr = f + o / 2 as the bake stores it.
float visibleSun(float3x3 b, float tr, float3 o_sum, float3 v, float3 l) {
    float o = saturate(2 * (1 - tr));
    float f = 1 - o;
    float g = absCosines(b, v, l);
    float vl = dot(v, l);
    float num = f * g + 0.25 * o * (g + vl / 3 + dot(v, mul(b, l))) + (3.0 / 32) * (1 + vl) * (dot(o_sum, l) + dot(o_sum, v));
    float den = tr * (0.5 + 0.9375 * dot(v, mul(b, v))) + 0.5 * dot(o_sum, v);
    return max(num, 0) / max(den, 0.05);
}

/// Radiance leaving voxel record `r` of an instance turned by `q`, at `world`, towards the eye, through the haze.
/// The normals inside are a second-order density, p(n) = (1 + 7.5 n.B.n) / 4 pi with B = M / tr(M) - I / 3; the
/// sky is six irradiance samples along the instance's axes; the specular is a microflake lobe over the normals
/// that face the viewer, and that lobe's reflectance of the sky.
float3 shadeVoxel(uint4 r, float4 q, float3 world) {
    float3 albedo = float3(unorm8(r.x, 0), unorm8(r.x, 8), unorm8(r.x, 16));
    albedo = select(albedo <= 0.04045, albedo / 12.92, pow((albedo + 0.055) / 1.055, 2.4));
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    float3 o = float3(snorm8(r.w, 0), snorm8(r.w, 8), snorm8(r.w, 16));
    float roughness = max(unorm8(r.w, 24), 0.045);
    float4 qc = conjugate(q);
    float3 l = rotate(qc, sky.sun_direction.xyz);
    float3 v = rotate(qc, normalize(view.eye.xyz - world));
    float3x3 m = float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z);
    float tr = max(md.x + md.y + md.z, 1e-3);
    float3x3 b = m / tr - float3x3(1.0 / 3, 0, 0, 0, 1.0 / 3, 0, 0, 0, 1.0 / 3);
    float3 sun = sky.sun_illuminance.rgb;
    float3 colour = albedo / PI * sun * max(visibleSun(b, tr, o, v, l), 0);
    float3 ambient = 0;
    float3 ambient_front = 0;
    // The mean normal of the sides facing the viewer.
    float3 nf = mul(m, v) * rsqrt(max(tr * dot(v, mul(m, v)), 1e-6));
    for (int i = 0; i < 3; i++) {
        float3 axis = rotate(q, float3(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0));
        float3 ep = skyIrradiance(axis);
        float3 em = skyIrradiance(-axis);
        ambient += (ep + em) * md[i] + 0.5 * (ep - em) * o[i];
        ambient_front += 0.5 * (ep + em) * md[i] / tr + 0.5 * (ep - em) * nf[i];
    }
    colour += albedo * ambient / PI;
    // D(h) F G / (4 sigma(v)), with the facing normals' density 2 p(h).
    float sigma = max(0.5 + 0.9375 * dot(v, mul(b, v)), 0.05);
    float3 hv = v + l;
    float hl = length(hv);
    if (hl > 1e-4 && dot(v, l) > -0.999) {
        float3 hn = hv / hl;
        float ph = max(1 + 7.5 * dot(hn, mul(b, hn)), 0) / (4 * PI);
        float a = roughness * roughness;
        float vh = saturate(dot(v, hn));
        float g2 = visibilitySmithGGX(vh, vh, a) * 4 * vh * vh;
        colour += sun * fresnelSchlick(vh, float3(0.04)) * g2 * 2 * ph / (4 * sigma) * saturate(dot(hn, l) * 4);
    }
    colour += specularAlbedo(float3(0.04), roughness, saturate(sigma)) * ambient_front / PI;
    return applyHaze(colour, world);
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    return VOXEL_ID;
}

/// For the band: keeps the pixels the clusters give up.
[shader("fragment")]
uint fs_id_band(VsOut input) : SV_Target {
    if (bayer(uint2(input.position.xy)) >= input.dither) discard;
    return VOXEL_ID;
}

[shader("fragment")]
float4 fs_shade(VsOut input) : SV_Target {
    return float4(shadeVoxel(voxels[input.record], instances[input.instance].rotation, input.world), 1);
}

[shader("fragment")]
float4 fs_shade_band(VsOut input) : SV_Target {
    if (bayer(uint2(input.position.xy)) >= input.dither) discard;
    return float4(shadeVoxel(voxels[input.record], instances[input.instance].rotation, input.world), 1);
}
