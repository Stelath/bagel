// The material and lighting model, shared by the resolve, the forward pass and the self-test's forward
// reference. Metallic-roughness materials; one directional sun with GGX specular, a height-correlated Smith
// visibility term and Schlick's Fresnel, Lambert diffuse; light from the sky through sky.slang. Two-sided
// alpha-tested materials are thin foliage: light from the far side passes through, tinted by the leaf colour.
// The sun's light, direct and passed through, is shadowed by shadow.slang.
// Units: radiance in `light_unit`s (src/render/renderer.zig) of lux per steradian, scene-referred; exposure and
// the tone curve come later, in tone.slang.
import shared;
import sky;
import shadow;

struct Surface {
    float3 position; // world space
    float3 normal; // unit; for a two-sided material it faces the viewer
    float3 base_color; // linear
    float metallic;
    float roughness; // perceptual, 0 to 1
    bool foliage;
    float3 geo; // unit geometric normal, either way round, for the shadows' offset
};

/// Below this, GGX's highlight is narrower than a pixel and flickers.
static const float MIN_ROUGHNESS = 0.045;

float distributionGGX(float n_dot_h, float alpha) {
    float a2 = alpha * alpha;
    float d = n_dot_h * n_dot_h * (a2 - 1) + 1;
    return a2 / (PI * d * d);
}

/// Smith's height-correlated masking and shadowing for GGX, with the BRDF's 1 / (4 n.l n.v) folded in.
float visibilitySmithGGX(float n_dot_v, float n_dot_l, float alpha) {
    float a2 = alpha * alpha;
    float v = n_dot_l * sqrt(n_dot_v * n_dot_v * (1 - a2) + a2);
    float l = n_dot_v * sqrt(n_dot_l * n_dot_l * (1 - a2) + a2);
    return 0.5 / (v + l);
}

float3 fresnelSchlick(float v_dot_h, float3 f0) {
    float f = pow(1 - v_dot_h, 5);
    return f0 + (1 - f0) * f;
}

/// The specular lobe's reflectance over the hemisphere, under uniform light (Karis 2014, after Lazarov 2013).
float3 specularAlbedo(float3 f0, float roughness, float n_dot_v) {
    float4 r = roughness * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
    float a004 = min(r.x * r.x, exp2(-9.28 * n_dot_v)) * r.x + r.y;
    float2 ab = float2(-1.04, 1.04) * a004 + r.zw;
    return saturate(f0 * ab.x + ab.y);
}

/// The surface a material gives at one pixel. `uv_dx`, `uv_dy`, `p_dx` and `p_dy` are the screen derivatives of
/// the texture coordinates and the world position, which pick mip levels and build the normal map's frame
/// (Schüler 2013, "Normal Mapping Without Precomputed Tangents"). `back` is true on a back face, which only
/// two-sided materials draw; their normal then turns to face the viewer.
/// `b`, `n` and `r` are each kind's arrays, base colours (sRGB), normal maps and metallic-roughness, by size class.
Surface materialSurface(Material m, float3 position, float3 normal, bool back, float2 uv, float2 uv_dx, float2 uv_dy, float3 p_dx, float3 p_dy,
                        Texture2DArray<float4> b0, Texture2DArray<float4> b1, Texture2DArray<float4> b2, Texture2DArray<float4> b3,
                        Texture2DArray<float4> n0, Texture2DArray<float4> n1, Texture2DArray<float4> n2, Texture2DArray<float4> n3,
                        Texture2DArray<float4> r0, Texture2DArray<float4> r1, Texture2DArray<float4> r2, Texture2DArray<float4> r3, SamplerState s) {
    Surface o;
    float3 n = normalize(normal) * (back ? -1.0 : 1.0);
    if (m.normal_texture != 0) {
        // Normal maps keep x and y (BC5 has no third channel); z is what makes the normal unit length.
        float2 xy = materialTexel(m.normal_texture, 0, n0, n1, n2, n3, s, uv, uv_dx, uv_dy).xy * 2 - 1;
        float3 t = float3(xy * m.normal_scale, sqrt(saturate(1 - dot(xy, xy))));
        float3 dp_dy_perp = cross(p_dy, n);
        float3 dp_dx_perp = cross(n, p_dx);
        float3 tangent = dp_dy_perp * uv_dx.x + dp_dx_perp * uv_dy.x;
        float3 bitangent = dp_dy_perp * uv_dx.y + dp_dx_perp * uv_dy.y;
        float scale = rsqrt(max(max(dot(tangent, tangent), dot(bitangent, bitangent)), 1e-30));
        // glTF's v runs down the image and its normal maps' green runs up it.
        n = normalize((tangent * t.x - bitangent * t.y) * scale + n * t.z);
    }
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, s, uv, uv_dx, uv_dy) * m.base_color_factor;
    // Without a texture, roughness and metallic are their factors.
    float4 mr = materialTexel(m.metallic_roughness_texture, 1, r0, r1, r2, r3, s, uv, uv_dx, uv_dy);
    o.position = position;
    o.normal = n;
    o.base_color = base.rgb;
    o.metallic = saturate(mr.b * m.metallic_factor);
    o.roughness = clamp(mr.g * m.roughness_factor, MIN_ROUGHNESS, 1);
    o.foliage = m.two_sided != 0 && m.alpha_cutoff != 0;
    // The triangle's plane, which the position's derivatives lie in; the normal where they are parallel.
    float3 g = cross(p_dx, p_dy);
    o.geo = dot(g, g) > 1e-30 ? normalize(g) : n;
    return o;
}

#ifdef WEATHER
/// Set by a surface that has wetted itself by its own rule, as the ground does, so `shade` leaves it.
static bool wetted = false;

/// The weather's wetness on a surface (Lagarde 2013): porous (rough) surfaces darken, and roughness is pulled towards
/// a water film's; leaves take half as much, faces that look up more than others.
void wet(inout float3 base_color, inout float roughness, float metallic, bool foliage, float up) {
    float w = sky.fog.w * (foliage ? 0.5 : 1) * lerp(0.6, 1, saturate(up));
    float porosity = saturate((roughness - 0.5) / 0.4);
    // Wholly porous, as dark as the ground's rule makes it, so grass fading into the ground matches it.
    base_color *= lerp(1, lerp(1, 0.45, porosity), w * (1 - metallic));
    roughness = lerp(roughness, foliage ? 0.35 : 0.1, w * lerp(1, 0.5, porosity));
}

/// The ground's own rule, in place of `wet`'s: soil and litter darken by more and keep a rougher film.
void wetGround(inout Surface s) {
    s.base_color *= lerp(1, 0.45, sky.fog.w);
    s.roughness = lerp(s.roughness, min(s.roughness, 0.75), sky.fog.w);
    wetted = true;
}
#endif

#ifdef WIND
/// Where the surface shaded stands without wind, which the resolve sets: the sun's cascades and the indirect light are
/// drawn still, so a swaying leaf looks its light up there and keeps it, as the reference engine's cached shadows do.
/// The grass, which casts into neither, is lit where it is drawn.
static float3 wind_rest = 0;
static bool wind_rested = false;
#endif

/// Radiance leaving `s` towards `eye`, as the camera sees it, with the sun's light times `contact` and the specular
/// times `specular`.
float3 shade(Surface s, float3 eye, float contact = 1, float specular = 1) {
#ifdef WEATHER
    if (!wetted) wet(s.base_color, s.roughness, s.metallic, s.foliage, s.normal.y);
#endif
    float3 v = normalize(eye - s.position);
    float3 n = s.normal;
    float n_dot_v = max(dot(n, v), 1e-4);
    float3 l = sky.sun_direction.xyz;
    float n_dot_l = dot(n, l);
#ifdef WIND
    float3 at = wind_rested ? wind_rest : s.position;
#else
    float3 at = s.position;
#endif
    float3 diffuse = s.base_color * (1 - s.metallic);
    float3 f0 = lerp(float3(0.04), s.base_color, s.metallic);
    float alpha = s.roughness * s.roughness;

    float4 at_clip = mul(sky.view_proj, float4(at, 1));
    float2 at_uv = float2(at_clip.x / at_clip.w * 0.5 + 0.5, 0.5 - at_clip.y / at_clip.w * 0.5);

    float3 direct = 0;
    if (n_dot_l > 0 || s.foliage) {
        uint cascade;
        float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(at, s.geo, at_uv, cascade) * contact;
        sun *= cascadeTint(cascade);
        if (n_dot_l > 0) {
            float3 h = normalize(v + l);
            float3 highlight = distributionGGX(saturate(dot(n, h)), alpha) * visibilitySmithGGX(n_dot_v, n_dot_l, alpha) * fresnelSchlick(saturate(dot(v, h)), f0);
            direct = (diffuse / PI + highlight * specular) * sun * n_dot_l;
        } else {
            // shortcut: the leaf passes on its own colour, as much as it reflects; add a transmission colour to the
            // material when an asset needs another value.
            direct = diffuse / PI * sun * -n_dot_l;
        }
    }
    float3 open = skyIrradiance(n);
    float3 spec_alb = specularAlbedo(f0, s.roughness, n_dot_v) * specular;
    float3 ambient;
    if (gi.on != 0) {
        // The gathered light in place of the open sky's; the sky's specular by the share of it the cones kept.
        float3 e = giAtUv(at, at_uv);
        ambient = diffuse * e / PI + spec_alb * open / PI * giKept(e, s.foliage ? open + skyIrradiance(-n) : open);
    } else {
        ambient = (diffuse + spec_alb) * open / PI;
        if (s.foliage) ambient += diffuse * skyIrradiance(-n) / PI;
    }
#ifdef WIND
    return wind_rested ? applyHaze(direct + ambient, s.position) : applyHazeUv(direct + ambient, s.position, at_uv);
#else
    return applyHazeUv(direct + ambient, s.position, at_uv);
#endif
}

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

/// The area, in voxel faces, that voxel record `r`'s surfaces block along unit mesh-space direction `v`. Its
/// coverage along each axis is an optical depth across the voxel, tau = -ln(1 - c); along v the depth over a side's
/// length is sqrt(sum tau_i^2 v_i^2), as the projected area of a microflake distribution goes, and the cube's
/// shadow, sum |v_i| faces, is crossed by a mean chord of 1 / sum |v_i| sides. Summing c |v_i| instead counted
/// sparse leaves seen along a diagonal up to sqrt(3) times over.
float blockedArea(uint4 r, float3 v) {
    float3 c = min(float3(unorm8(r.x, 24), unorm8(r.y, 0), unorm8(r.y, 8)), 0.99);
    float3 tau = -log(1 - c);
    float shadow = dot(abs(v), 1);
    return shadow * (1 - exp(-length(tau * v) / shadow));
}

/// Loop-invariant SGGX orthonormal basis and Cholesky factors for sampling visible normals from `s` seen from `v`
/// (Heitz, Dupuy, Crassin and Dachsbacher 2015, "The SGGX Microflake Distribution").
struct SggxBasis {
    float3 k;
    float3 j;
    float3 v;
    float3 mk;
    float3 mj;
    float3 mi;
};

SggxBasis sggxBasis(float3x3 s, float3 v) {
    SggxBasis b;
    b.v = v;
    b.k = normalize(cross(abs(v.x) < 0.9 ? float3(1, 0, 0) : float3(0, 1, 0), v));
    b.j = cross(v, b.k);
    float3 sk = mul(s, b.k);
    float3 sj = mul(s, b.j);
    float3 sv = mul(s, v);
    float skk = dot(b.k, sk);
    float sjj = dot(b.j, sj);
    float sii = dot(v, sv);
    float skj = dot(b.k, sj);
    float ski = dot(b.k, sv);
    float sji = dot(b.j, sv);
    float det = abs(skk * sjj * sii - skj * skj * sii - ski * ski * sjj - sji * sji * skk + 2 * skj * ski * sji);
    float inv_sii = rsqrt(sii);
    float t = sqrt(max(sjj * sii - sji * sji, 1e-12));
    b.mk = float3(sqrt(det) / t, 0, 0);
    b.mj = float3(-inv_sii * (ski * sji - skj * sii) / t, inv_sii * t, 0);
    b.mi = float3(inv_sii * ski, inv_sii * sji, inv_sii * sii);
    return b;
}

float3 visibleNormal(SggxBasis b, float u1, float u2) {
    float r = sqrt(u1);
    float phi = 2 * PI * u2;
    float s_phi, c_phi;
    sincos(phi, s_phi, c_phi);
    float u = r * c_phi;
    float w = r * s_phi;
    float z = sqrt(max(1 - u1, 0));
    float3 m = normalize(u * b.mk + w * b.mj + z * b.mi);
    return m.x * b.k + m.y * b.j + m.z * b.v;
}

/// Visible normals averaged per voxel pixel, at points of a spiral over the disc `visibleNormal` maps the unit square
/// to, shifted per voxel. 8 fixed points are within 0.025 of the exact averages of n.l, rms, over random
/// distributions and directions, but their error is the same in every voxel, and a sharp highlight's far larger:
/// shifted, it averages out over a crown's voxels, as 64 fixed points would.
static const uint VOXEL_SAMPLES = 8;

/// `shadeVoxel`'s shading of surfaces of linear `albedo` and `roughness` whose normals' weighted second moment has
/// diagonal `md` and off-diagonal `mo` (xy, xz, yz), as `baked.Voxel` holds them, in a frame turned by `q`.
float3 shadeMoments(float3 albedo, float3 md, float3 mo, float roughness, uint seed, float4 q, float3 world, float3 eye) {
#ifdef WEATHER
    // As leaves, which most voxels and the canopy are.
    wet(albedo, roughness, 0, true, 1);
#endif
    roughness = max(roughness, MIN_ROUGHNESS);
    float alpha = roughness * roughness;
    float a2 = alpha * alpha;
    float one_minus_a2 = 1 - a2;
    float4 qc = conjugate(q);
    float3 l = rotate(qc, sky.sun_direction.xyz);
    float3 v = rotate(qc, normalize(eye - world));
    float3 h = normalize(v + l);
    float fresnel = 0.04 + 0.96 * pow(1 - saturate(dot(v, h)), 5);
    float tr = max(md.x + md.y + md.z, 1e-3);
    // Area shares as the bake weighs them, tr = thin + solid / 2, and the thin ones' share of what the viewer sees.
    float seen_thin = saturate(2 * tr - 1) / tr;
    // An SGGX matrix equal to the moment spreads its normals wider than the moment does, from its long tails:
    // sharpened towards the moment's square, so its own moment matches within 0.02 for one-axis spreads. Then
    // widened by a hundredth, to stay invertible when every normal is one.
    float3x3 m1 = float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z) / tr;
    float3x3 m2 = mul(m1, m1);
    float3x3 s = 0.99 * (0.61 * m1 + 0.39 / max(m2[0][0] + m2[1][1] + m2[2][2], 1e-6) * m2) + float3x3(0.01, 0, 0, 0, 0.01, 0, 0, 0, 0.01);
    // Rotation matrix columns of unit quaternion q, avoiding 3 generic rotate() calls and local-array spills.
    float3 q2 = q.xyz * 2.0;
    float3 axis0 = float3(1 - q.y * q2.y - q.z * q2.z, q.x * q2.y + q.w * q2.z, q.x * q2.z - q.w * q2.y);
    float3 axis1 = float3(q.x * q2.y - q.w * q2.z, 1 - q.x * q2.x - q.z * q2.z, q.y * q2.z + q.w * q2.x);
    float3 axis2 = float3(q.x * q2.z + q.w * q2.y, q.y * q2.z - q.w * q2.x, 1 - q.x * q2.x - q.y * q2.y);
    hfloat3 ep0 = hfloat3(skyIrradiance(axis0));
    hfloat3 em0 = hfloat3(skyIrradiance(-axis0));
    hfloat3 ep1 = hfloat3(skyIrradiance(axis1));
    hfloat3 em1 = hfloat3(skyIrradiance(-axis1));
    hfloat3 ep2 = hfloat3(skyIrradiance(axis2));
    hfloat3 em2 = hfloat3(skyIrradiance(-axis2));
    float4 r_spec = roughness * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
    float rx2 = r_spec.x * r_spec.x;
    float lit = 0;
    float highlight = 0;
    hfloat3 sky_front = hfloat3(0);
    hfloat3 sky_back = hfloat3(0);
    hfloat3 sky_specular = hfloat3(0);
    // The plastic number's 2D sequence, in fixed point.
    float2 shift = float2(uint2(seed * 0xc13fa9a9u, seed * 0x91e10da5u) >> 8) / 16777216.0;
    SggxBasis basis = sggxBasis(s, v);
    [unroll] for (uint k = 0; k < VOXEL_SAMPLES; k++) {
        float3 m = visibleNormal(basis, frac((k + 0.5) / VOXEL_SAMPLES + shift.x), frac(k * 0.618034 + shift.y));
        float nl = dot(m, l);
        float nv = max(dot(m, v), 1e-4);
        lit += seen_thin * abs(nl) + (1 - seen_thin) * max(nl, 0);
        if (nl > 0) {
            float nh = saturate(dot(m, h));
            float denom = nh * nh * (a2 - 1) + 1;
            float D = a2 / (PI * denom * denom);
            float V = 0.5 / (nl * sqrt(nv * nv * one_minus_a2 + a2) + nv * sqrt(nl * nl * one_minus_a2 + a2));
            highlight += D * V * nl;
        }
        hfloat3 m2v = hfloat3(m * m);
        hfloat3 front = m2v.x * (m.x > 0 ? ep0 : em0) + m2v.y * (m.y > 0 ? ep1 : em1) + m2v.z * (m.z > 0 ? ep2 : em2);
        hfloat3 back = m2v.x * (m.x > 0 ? em0 : ep0) + m2v.y * (m.y > 0 ? em1 : ep1) + m2v.z * (m.z > 0 ? em2 : ep2);
        sky_front += front;
        sky_back += back;
        float a004 = min(rx2, exp2(-9.28 * nv)) * r_spec.x + r_spec.y;
        float2 ab = float2(-1.04, 1.04) * a004 + r_spec.zw;
        sky_specular += hfloat(saturate(0.04 * ab.x + ab.y)) * front;
    }
    // Shadowed as seen from the voxel's centre, the light its thin surfaces pass on too.
    float4 world_clip = mul(sky.view_proj, float4(world, 1));
    float2 world_uv = float2(world_clip.x / world_clip.w * 0.5 + 0.5, 0.5 - world_clip.y / world_clip.w * 0.5);
    uint cascade;
    float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(world, sky.sun_direction.xyz, world_uv, cascade);
    sun *= cascadeTint(cascade);
    float3 sf = float3(sky_front);
    float3 sb = float3(sky_back);
    float3 ss = float3(sky_specular);
    float3 colour;
    if (gi.on != 0) {
        // The gather lights a splat as foliage, both sides: the gathered light shared out as the sky's was.
        float3 e = giAtUv(world, world_uv);
        float front = dot(sf, 1);
        float back = dot(sb, 1);
        float kept = giKept(e, (sf + sb) / VOXEL_SAMPLES);
        colour = (albedo / PI * sun * lit + sun * (fresnel * highlight) + ss / PI * kept) / VOXEL_SAMPLES + albedo / PI * e * (front + seen_thin * back) / max(front + back, 1e-6);
    } else {
        colour = (albedo / PI * (sun * lit + sf + seen_thin * sb) + sun * (fresnel * highlight) + ss / PI) / VOXEL_SAMPLES;
    }
    return applyHazeUv(colour, world, world_uv);
}

/// Radiance leaving voxel record `r` (`baked.Voxel`) of an instance turned by `q`, at `world`, towards `eye`, through
/// the haze; `seed` shifts the samples. The surfaces' normals inside are an SGGX distribution (Heitz et al. 2015) with their second moment,
/// thin surfaces weighed twice as both their sides face out. The mesh's own shading is
/// averaged over the normals the viewer sees, `VOXEL_SAMPLES` of them: thin surfaces lit by |n.l| and from both
/// sides, solid ones by max(n.l, 0) and from their own side, and each its GGX highlight where the sun is on the side
/// the viewer sees, so the highlight is the surfaces' lobe spread by their normals and shadowed where they turn
/// away. The sky is six irradiance samples along the instance's axes.
float3 shadeVoxel(uint4 r, uint seed, float4 q, float3 world, float3 eye) {
    float3 albedo = float3(unorm8(r.x, 0), unorm8(r.x, 8), unorm8(r.x, 16));
    albedo = select(albedo <= 0.04045, albedo / 12.92, pow((albedo + 0.055) / 1.055, 2.4));
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    return shadeMoments(albedo, md, mo, unorm8(r.w, 24), seed, q, world, eye);
}
