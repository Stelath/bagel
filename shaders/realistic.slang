// The engine's own surfaces, the part `surface` when a game picks no other: GGX highlights with a height-correlated
// Smith visibility term and Schlick's Fresnel, Lambert diffuse, and leaves that the sun shines through.
import shared;
import sky;
import shadow;
import lighting;

/// Visible normals averaged per voxel pixel, at points of a spiral over the disc `visibleNormal` maps the unit square
/// to, shifted per voxel. 8 fixed points are within 0.025 of the exact averages of n.l, rms, over random
/// distributions and directions, but their error is the same in every voxel, and a sharp highlight's far larger:
/// shifted, it averages out over a crown's voxels, as 64 fixed points would.
static const uint VOXEL_SAMPLES = 8;

struct Realistic : ISurface {
    static float3 respond(Surface s, Light light, float3 v, float gloss) {
        float3 n = s.normal;
        float n_dot_v = max(dot(n, v), 1e-4);
        float3 l = light.to;
        float n_dot_l = dot(n, l);
        float3 diffuse = s.base_color * (1 - s.metallic);
        float3 sent = (s.foliage ? leafSun(diffuse, n_dot_l, -dot(v, l), s.through) : diffuse * (s.cloth ? abs(n_dot_l) : max(n_dot_l, 0))) * light.colour / PI;
        if (n_dot_l > 0) {
            float3 h = normalize(v + l);
            float alpha = s.roughness * s.roughness;
            float3 f0 = lerp(float3(0.04), s.base_color, s.metallic);
            float3 highlight = distributionGGX(saturate(dot(n, h)), alpha) * visibilitySmithGGX(n_dot_v, n_dot_l, alpha) * fresnelSchlick(saturate(dot(v, h)), f0);
            sent += highlight * gloss * light.colour * n_dot_l;
        }
        return sent;
    }

    static float3 respondAround(Surface s, Around around, float3 v, float gloss) {
        float3 f0 = lerp(float3(0.04), s.base_color, s.metallic);
        float n_dot_v = max(dot(s.normal, v), 1e-4);
        float3 diffuse = s.base_color * (1 - s.metallic);
        if (s.foliage) diffuse *= leafSends(s.through);
        return (diffuse * around.light + specularAlbedo(f0, s.roughness, n_dot_v) * gloss * around.open) / PI;
    }

    /// Averaged over the normals the viewer sees, `VOXEL_SAMPLES` of them, an SGGX distribution (Heitz et al. 2015) with
    /// `f`'s second moment, thin surfaces weighed twice as both their sides face out: thin ones lit by |n.l| and from both
    /// sides, solid ones by max(n.l, 0) and from their own side, with what `through` lets through of the other's, and each
    /// its GGX highlight where the sun is on the side the viewer sees, so the highlight is the surfaces' lobe spread by their normals and shadowed where they turn
    /// away. The sky is six irradiance samples along the frame's axes.
    override static float3 respondFar(Far f, float3 to_eye) {
        float roughness = max(f.roughness, MIN_ROUGHNESS);
        float alpha = roughness * roughness;
        float a2 = alpha * alpha;
        float one_minus_a2 = 1 - a2;
        float4 qc = conjugate(f.q);
        float3 l = rotate(qc, sky.sun_direction.xyz);
        float3 v = rotate(qc, to_eye);
        float3 h = normalize(v + l);
        float3 f0 = lerp(float3(0.04), f.albedo, f.metallic);
        float3 fresnel = fresnelSchlick(saturate(dot(v, h)), f0) * (1 - f.dull);
        float3 albedo = f.albedo * (1 - f.metallic);
        float tr = max(f.md.x + f.md.y + f.md.z, 1e-3);
        // Area shares as the bake weighs them, tr = thin + solid / 2, and the thin ones' share of what the viewer sees.
        float seen_thin = saturate(2 * tr - 1) / tr * (1 - f.sheets);
        float3 passes = lerp(f.through, float3(1), seen_thin);
        // An SGGX matrix equal to the moment spreads its normals wider than the moment does, from its long tails:
        // sharpened towards the moment's square, so its own moment matches within 0.02 for one-axis spreads. Then
        // widened by a hundredth, to stay invertible when every normal is one.
        float3x3 m1 = float3x3(f.md.x, f.mo.x, f.mo.y, f.mo.x, f.md.y, f.mo.z, f.mo.y, f.mo.z, f.md.z) / tr;
        float3x3 m2 = mul(m1, m1);
        float3x3 s = 0.99 * (0.61 * m1 + 0.39 / max(m2[0][0] + m2[1][1] + m2[2][2], 1e-6) * m2) + float3x3(0.01, 0, 0, 0, 0.01, 0, 0, 0, 0.01);
        // Rotation matrix columns of unit quaternion f.q, avoiding 3 generic rotate() calls and local-array spills.
        float3 q2 = f.q.xyz * 2.0;
        float3 axis0 = float3(1 - f.q.y * q2.y - f.q.z * q2.z, f.q.x * q2.y + f.q.w * q2.z, f.q.x * q2.z - f.q.w * q2.y);
        float3 axis1 = float3(f.q.x * q2.y - f.q.w * q2.z, 1 - f.q.x * q2.x - f.q.z * q2.z, f.q.y * q2.z + f.q.w * q2.x);
        float3 axis2 = float3(f.q.x * q2.z + f.q.w * q2.y, f.q.y * q2.z - f.q.w * q2.x, 1 - f.q.x * q2.x - f.q.y * q2.y);
        hfloat3 ep0 = hfloat3(skyIrradiance(axis0));
        hfloat3 em0 = hfloat3(skyIrradiance(-axis0));
        hfloat3 ep1 = hfloat3(skyIrradiance(axis1));
        hfloat3 em1 = hfloat3(skyIrradiance(-axis1));
        hfloat3 ep2 = hfloat3(skyIrradiance(axis2));
        hfloat3 em2 = hfloat3(skyIrradiance(-axis2));
        float4 r_spec = roughness * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
        float rx2 = r_spec.x * r_spec.x;
        float3 lit = 0;
        float seen = 0;
        float highlight = 0;
        hfloat3 sky_front = hfloat3(0);
        hfloat3 sky_back = hfloat3(0);
        hfloat3 sky_specular = hfloat3(0);
        hfloat3 sky_mirror = hfloat3(0);
        // The plastic number's 2D sequence, in fixed point.
        float2 shift = float2(uint2(f.seed * 0xc13fa9a9u, f.seed * 0x91e10da5u) >> 8) / 16777216.0;
        uint samples = shadow.frame == 0 ? VOXEL_SAMPLES : 4;
        if (shadow.frame != 0) shift = frac(shift + float(shadow.frame & 7u) * float2(0.125, 0.375));
        float view_sun = -dot(v, l);
        float3 wrapped = 1 / ((1 + f.wrap) * (1 + f.wrap)); // as `Layered.respond`'s
        // What turns its back shows through the holes in what stands before it (`turnsBack`), and does as that: on a rounded
        // thing it faces the way that does, mirrored along the view.
        float behind = facesIt(f.facing, f.md / tr, v) < 0.5 ? 1 : 0;
        SggxBasis basis = sggxBasis(s, v * (1 - 2 * behind));
        for (uint k = 0; k < samples; k++) {
            float3 m = visibleNormal(basis, frac((k + 0.5) / samples + shift.x), frac(k * 0.618034 + shift.y));
            float w = max(facesIt(f.facing, f.md / tr, m), 0.01);
            m -= 2 * behind * dot(m, v) * v;
            float nl = dot(m, l);
            float nv = max(dot(m, v), 1e-4);
            seen += w;
            lit += w * lerp(albedo * (saturate((nl + f.wrap) * wrapped) + f.through * max(-nl, 0)), leafSun(albedo, nl, view_sun), seen_thin);
            if (nl > 0) {
                float nh = saturate(dot(m, h));
                float denom = nh * nh * (a2 - 1) + 1;
                float D = a2 / (PI * denom * denom);
                float V = 0.5 / (nl * sqrt(nv * nv * one_minus_a2 + a2) + nv * sqrt(nl * nl * one_minus_a2 + a2));
                highlight += w * D * V * nl;
            }
            hfloat3 m2v = hfloat3(w * m * m);
            hfloat3 front = m2v.x * (m.x > 0 ? ep0 : em0) + m2v.y * (m.y > 0 ? ep1 : em1) + m2v.z * (m.z > 0 ? ep2 : em2);
            hfloat3 back = m2v.x * (m.x > 0 ? em0 : ep0) + m2v.y * (m.y > 0 ? em1 : ep1) + m2v.z * (m.z > 0 ? em2 : ep2);
            sky_front += front;
            sky_back += back;
            float a004 = min(rx2, exp2(-9.28 * nv)) * r_spec.x + r_spec.y;
            float2 ab = float2(-1.04, 1.04) * a004 + r_spec.zw;
            sky_specular += hfloat(ab.x) * front;
            sky_mirror += hfloat(ab.y) * front;
        }
        // Shadowed as seen from the voxel's centre, the light its thin surfaces pass on too: solid ones from outside the voxels
        // beside it, whose splats stand out of a wall that the sun grazes.
        // Not before the loop above, which would have to hold it in registers.
        float2 uv = screenUv(f.position);
        uint cascade;
        float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(f.position + sky.sun_direction.xyz * ((f.side + f.deep) * (1 - seen_thin)), sky.sun_direction.xyz, uv, cascade);
        // The proxy steps in only beyond the last shadow cascade.
        if (cascade == CASCADES) sun *= f.beyond;
        sun *= cascadeTint(cascade) * f.crown;
        float3 sf = float3(sky_front);
        float3 sb = float3(sky_back);
        float3 ss = max(f0 * float3(sky_specular) + float3(sky_mirror), 0) * (1 - f.dull);
        float3 colour;
        if (gi.on != 0) {
            // The gather lights a splat as foliage, both sides: the gathered light shared out as the sky's was.
            float3 e = giAtUv(f.position, uv, true);
            float front = dot(sf, 1);
            float back = dot(sb, 1);
            float kept = giKept(e, (sf + sb) / seen);
            e *= lerp(1, passedOn(albedo, kept), seen_thin * (1 - shadow.baked));
            colour = (sun * lit / PI + sun * (fresnel * highlight) + ss / PI * kept) / seen + albedo / PI * e * (front + passes * back) / max(front + back, 1e-6);
        } else {
            colour = ((sun * lit + albedo * (sf + passes * sb)) / PI + sun * (fresnel * highlight) + ss / PI) / seen;
        }
        if (seen_thin > 0 && shadow.count > 0 && shadow.baked < 1) {
            float c_open = crownLight(f.position, cascade, f.beyond);
            float3 direct = (sun * lit / PI + sun * (fresnel * highlight)) / seen;
            float3 indirect = leafIndirect(colour - direct, c_open);
            colour = lerp(colour, direct + sqrt(f.crown) * indirect, seen_thin * (1 - shadow.baked));
        }
        return colour;
    }
};
