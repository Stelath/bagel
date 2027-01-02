import shared;
import sky;
import shadow;
import lighting;

static const uint VOXEL_SAMPLES = 8;

struct Realistic : ISurface {
    static float3 respond(Surface s, Light light, float3 v, float gloss) {
        float3 n = s.normal;
        float n_dot_v = max(dot(n, v), 1e-4);
        float3 l = light.to;
        float n_dot_l = dot(n, l);
        float3 diffuse = s.base_color * (1 - s.metallic);
        float3 sent = (s.foliage ? leafSun(diffuse, n_dot_l, s.through) : diffuse * (s.cloth ? abs(n_dot_l) : max(n_dot_l, 0))) * light.colour / PI;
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
        if (s.foliage) diffuse *= lerp(USUALLY_THROUGH * s.through, 1, around.front) * 2 / (1 + USUALLY_THROUGH);
        return (diffuse * around.light + specularAlbedo(f0, s.roughness, n_dot_v) * gloss * around.open) / PI;
    }

    override static float3 respondFar(Far f, float3 to_eye) {
        float roughness = max(f.roughness, MIN_ROUGHNESS);
        float alpha = roughness * roughness;
        float a2 = alpha * alpha;
        float one_minus_a2 = 1 - a2;
        float4 qc = conjugate(f.q);
        float3 l = rotate(qc, sky.sun_direction.xyz);
        float3 v = rotate(qc, to_eye);
        float3 h = normalize(v + l);
        float fresnel = 0.04 + 0.96 * pow(1 - saturate(dot(v, h)), 5);
        float tr = max(f.md.x + f.md.y + f.md.z, 1e-3);
        float seen_thin = saturate(2 * tr - 1) / tr;
        float3x3 m1 = float3x3(f.md.x, f.mo.x, f.mo.y, f.mo.x, f.md.y, f.mo.z, f.mo.y, f.mo.z, f.md.z) / tr;
        float3x3 m2 = mul(m1, m1);
        float3x3 s = 0.99 * (0.61 * m1 + 0.39 / max(m2[0][0] + m2[1][1] + m2[2][2], 1e-6) * m2) + float3x3(0.01, 0, 0, 0, 0.01, 0, 0, 0, 0.01);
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
        float highlight = 0;
        hfloat3 sky_front = hfloat3(0);
        hfloat3 sky_back = hfloat3(0);
        hfloat3 sky_specular = hfloat3(0);
        float2 shift = float2(uint2(f.seed * 0xc13fa9a9u, f.seed * 0x91e10da5u) >> 8) / 16777216.0;
        uint samples = shadow.frame == 0 ? VOXEL_SAMPLES : 4;
        if (shadow.frame != 0) shift = frac(shift + float(shadow.frame & 7u) * float2(0.125, 0.375));
        SggxBasis basis = sggxBasis(s, v);
        for (uint k = 0; k < samples; k++) {
            float3 m = visibleNormal(basis, frac((k + 0.5) / samples + shift.x), frac(k * 0.618034 + shift.y));
            float nl = dot(m, l);
            float nv = max(dot(m, v), 1e-4);
            lit += lerp(f.albedo * max(nl, 0), leafSun(f.albedo, nl, 1), seen_thin);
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
        float2 uv = screenUv(f.position);
        uint cascade;
        float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(f.position, sky.sun_direction.xyz, uv, cascade);
        if (cascade == CASCADES) sun *= f.beyond;
        sun *= cascadeTint(cascade) * f.crown;
        float3 sf = float3(sky_front);
        float3 sb = float3(sky_back);
        float3 ss = float3(sky_specular);
        float3 colour;
        if (gi.on != 0) {
            float3 e = giAtUv(f.position, uv, true);
            float front = dot(sf, 1);
            float back = dot(sb, 1);
            float kept = giKept(e, (sf + sb) / samples);
            e *= lerp(1, passedOn(f.albedo, kept), seen_thin * (1 - shadow.baked));
            if (tr <= 0.75) front = back = 0.5;
            colour = (sun * lit / PI + sun * (fresnel * highlight) + ss / PI * kept) / samples + f.albedo / PI * e * (front + seen_thin * back) / max(front + back, 1e-6);
        } else {
            colour = ((sun * lit + f.albedo * (sf + seen_thin * sb)) / PI + sun * (fresnel * highlight) + ss / PI) / samples;
        }
        if (seen_thin > 0 && shadow.count > 0 && shadow.baked < 1) {
            float c_open = crownLight(f.position, cascade, f.beyond);
            float3 direct = (sun * lit / PI + sun * (fresnel * highlight)) / samples;
            float3 indirect = leafIndirect(colour - direct, c_open);
            colour = lerp(colour, direct + sqrt(f.crown) * indirect, seen_thin * (1 - shadow.baked));
        }
        if (shadow.show >= SHOW_DIRECT) {
            float3 direct = (sun * lit / PI + sun * (fresnel * highlight)) / samples;
            return shadow.show == SHOW_DIRECT ? direct : colour - direct;
        }
        return colour;
    }
};
