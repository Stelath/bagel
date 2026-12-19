// The material and lighting model, shared by the resolve, the forward pass and the self-test's forward
// reference. Metallic-roughness materials; one directional sun with GGX specular, a height-correlated Smith
// visibility term and Schlick's Fresnel, Lambert diffuse; light from the sky through sky.slang. Two-sided
// alpha-tested materials are thin foliage: light from the far side passes through, tinted by the leaf colour.
// Units: radiance in `light_unit`s (src/render/renderer.zig) of lux per steradian, scene-referred; exposure and
// the tone curve come later, in tone.slang.
import shared;
import sky;

struct Surface {
    float3 position; // world space
    float3 normal; // unit; for a two-sided material it faces the viewer
    float3 base_color; // linear
    float metallic;
    float roughness; // perceptual, 0 to 1
    bool foliage;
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
    o.foliage = m.two_sided != 0 && m.alpha_cutoff > 0;
    return o;
}

/// Radiance leaving `s` towards `eye`, as the camera sees it.
float3 shade(Surface s, float3 eye) {
    float3 v = normalize(eye - s.position);
    float3 n = s.normal;
    float n_dot_v = max(dot(n, v), 1e-4);
    float3 l = sky.sun_direction.xyz;
    float n_dot_l = dot(n, l);
    float3 sun = sky.sun_illuminance.rgb;
    float3 diffuse = s.base_color * (1 - s.metallic);
    float3 f0 = lerp(float3(0.04), s.base_color, s.metallic);
    float alpha = s.roughness * s.roughness;

    float3 direct = 0;
    if (n_dot_l > 0) {
        float3 h = normalize(v + l);
        float3 specular = distributionGGX(saturate(dot(n, h)), alpha) * visibilitySmithGGX(n_dot_v, n_dot_l, alpha) * fresnelSchlick(saturate(dot(v, h)), f0);
        direct = (diffuse / PI + specular) * sun * n_dot_l;
    } else if (s.foliage) {
        // shortcut: the leaf passes on its own colour, as much as it reflects; add a transmission colour to the
        // material when an asset needs another value.
        direct = diffuse / PI * sun * -n_dot_l;
    }
    float3 ambient = (diffuse + specularAlbedo(f0, s.roughness, n_dot_v)) * skyIrradiance(n) / PI;
    if (s.foliage) ambient += diffuse * skyIrradiance(-n) / PI;
    return applyHaze(direct + ambient, s.position);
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

/// The area, in voxel faces, that voxel record `r`'s surfaces block along unit mesh-space direction `v`.
float blockedArea(uint4 r, float3 v) {
    return dot(abs(v), float3(unorm8(r.x, 24), unorm8(r.y, 0), unorm8(r.y, 8)));
}

/// A visible normal of the SGGX distribution `s` seen from `v`, from a point (u1, u2) of the unit square: the
/// SGGX paper's sampling (Heitz, Dupuy, Crassin and Dachsbacher 2015, "The SGGX Microflake Distribution").
float3 visibleNormal(float3x3 s, float3 v, float u1, float u2) {
    float r = sqrt(u1);
    float phi = 2 * PI * u2;
    float u = r * cos(phi);
    float w = r * sin(phi);
    float z = sqrt(max(1 - u * u - w * w, 0));
    float3 k = normalize(cross(abs(v.x) < 0.9 ? float3(1, 0, 0) : float3(0, 1, 0), v));
    float3 j = cross(v, k);
    float skk = dot(k, mul(s, k));
    float sjj = dot(j, mul(s, j));
    float sii = dot(v, mul(s, v));
    float skj = dot(k, mul(s, j));
    float ski = dot(k, mul(s, v));
    float sji = dot(j, mul(s, v));
    float det = abs(skk * sjj * sii - skj * skj * sii - ski * ski * sjj - sji * sji * skk + 2 * skj * ski * sji);
    float inv_sii = rsqrt(sii);
    float t = sqrt(max(sjj * sii - sji * sji, 1e-12));
    float3 mk = float3(sqrt(det) / t, 0, 0);
    float3 mj = float3(-inv_sii * (ski * sji - skj * sii) / t, inv_sii * t, 0);
    float3 mi = float3(inv_sii * ski, inv_sii * sji, inv_sii * sii);
    float3 m = normalize(u * mk + w * mj + z * mi);
    return m.x * k + m.y * j + m.z * v;
}

/// Visible normals averaged per voxel pixel, at fixed points of a spiral over the disc `visibleNormal` maps the unit
/// square to: 8 are within 0.025 of the exact averages of n.l, rms, over random distributions and directions.
static const uint VOXEL_SAMPLES = 8;

/// Radiance leaving voxel record `r` (`baked.Voxel`) of an instance turned by `q`, at `world`, towards `eye`, through
/// the haze. The normals inside are an SGGX microflake distribution: their second moment M (two-sided surfaces
/// weighed twice, as both their sides face out) over its trace, widened by the surfaces' own GGX roughness a,
/// S = (1 - a^2) M / tr(M) + a^2 I, so a flat patch is a GGX surface and a crown a spread of flakes. The sun's
/// highlight is that distribution's lobe, D(h) F / (4 sigma(v)) with Smith's masking at the surfaces' roughness;
/// the sun's diffuse light and the sky are averaged over the normals the viewer sees, two-sided surfaces lit by
/// |n.l| and from both sides, one-sided ones by max(n.l, 0) and from their own side. The sky is six irradiance
/// samples along the instance's axes.
float3 shadeVoxel(uint4 r, float4 q, float3 world, float3 eye) {
    float3 albedo = float3(unorm8(r.x, 0), unorm8(r.x, 8), unorm8(r.x, 16));
    albedo = select(albedo <= 0.04045, albedo / 12.92, pow((albedo + 0.055) / 1.055, 2.4));
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    float roughness = max(unorm8(r.w, 24), MIN_ROUGHNESS);
    float4 qc = conjugate(q);
    float3 l = rotate(qc, sky.sun_direction.xyz);
    float3 v = rotate(qc, normalize(eye - world));
    float tr = max(md.x + md.y + md.z, 1e-3);
    // Area shares as the bake weighs them, tr = thin + solid / 2, and their shares of what the viewer sees.
    float thin = saturate(2 * tr - 1);
    float seen_thin = thin / tr;
    // shortcut: roughness under 0.3 widens to 0.3, keeping S invertible in 32-bit floats; store a sharper moment if a
    // glossy far mesh needs it.
    float a = max(roughness, 0.3);
    float a2 = a * a * a * a;
    float3x3 s = (1 - a2) / tr * float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z) + float3x3(a2, 0, 0, 0, a2, 0, 0, 0, a2);
    float3 sun = sky.sun_illuminance.rgb;
    float3 ep[3];
    float3 em[3];
    for (int i = 0; i < 3; i++) {
        float3 axis = rotate(q, float3(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0));
        ep[i] = skyIrradiance(axis);
        em[i] = skyIrradiance(-axis);
    }
    float lit = 0;
    float3 sky_front = 0;
    float3 sky_back = 0;
    float3 sky_specular = 0;
    for (uint k = 0; k < VOXEL_SAMPLES; k++) {
        float3 m = visibleNormal(s, v, (k + 0.5) / VOXEL_SAMPLES, frac(k * 0.618034));
        float nl = dot(m, l);
        lit += seen_thin * abs(nl) + (1 - seen_thin) * max(nl, 0);
        float3 m2 = m * m;
        float3 front = 0;
        float3 back = 0;
        for (int i = 0; i < 3; i++) {
            front += m2[i] * (m[i] > 0 ? ep[i] : em[i]);
            back += m2[i] * (m[i] > 0 ? em[i] : ep[i]);
        }
        sky_front += front;
        sky_back += back;
        sky_specular += specularAlbedo(float3(0.04), roughness, saturate(dot(m, v))) * front;
    }
    float3 colour = albedo / PI * (sun * lit + sky_front + seen_thin * sky_back) / VOXEL_SAMPLES + sky_specular / (PI * VOXEL_SAMPLES);
    float3 hv = v + l;
    float hl = length(hv);
    if (hl > 1e-4) {
        float3 h = hv / hl;
        float vh = saturate(dot(v, h));
        // D(h) = det(S)^1.5 / (pi (h.adj(S).h)^2), by the adjugate, so a nearly flat S needs no inverse.
        float3x3 adj = float3x3(cross(s[1], s[2]), cross(s[2], s[0]), cross(s[0], s[1]));
        float det = max(dot(s[0], adj[0]), 1e-12);
        float q2 = dot(h, mul(adj, h));
        float d = det * sqrt(det) / (PI * q2 * q2);
        float sigma = sqrt(max(dot(v, mul(s, v)), 1e-8));
        float alpha = roughness * roughness;
        float masking = visibilitySmithGGX(vh, vh, alpha) * 4 * vh * vh;
        colour += sun * fresnelSchlick(vh, float3(0.04)) * d / (4 * sigma) * masking;
    }
    return applyHaze(colour, world);
}
