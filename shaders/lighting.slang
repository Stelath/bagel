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
    float normalSpread = 0;
    if (m.normal_texture != 0) {
        // Normal maps keep x and y (BC5 has no third channel); z is what makes the normal unit length.
        float2 xy = materialTexel(m.normal_texture, 0, n0, n1, n2, n3, s, uv, uv_dx, uv_dy).xy * 2 - 1;
        // Probe the same material inside its pixel footprint, avoiding derivatives across visibility IDs.
        float2 stepUV = dot(uv_dx,uv_dx)>dot(uv_dy,uv_dy) ? uv_dx : uv_dy;
        float2 neighbourXY = materialTexel(m.normal_texture,0,n0,n1,n2,n3,s,uv+0.5*stepUV,uv_dx,uv_dy).xy*2-1;
        float2 variation = (neighbourXY - xy)*m.normal_scale;
        normalSpread = min(0.046,0.13*dot(variation,variation));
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
    o.roughness = min(1,sqrt(sqrt(pow(o.roughness,4) + normalSpread)));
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

// Evaluate the sun along the near part of the sightline. Beyond the
// cascades the atmosphere still receives the mean sky and cloud light.
float3 litAirUv(float3 colour, float3 world, float2 uv) {
#if defined(WEATHER) && !defined(MEAN_CLOUDS)
    if (sky.fog_shadow_range > 0 && shadow.count > 0) {
        float3 ray = world - sky.eye.xyz;
        float dist = max(length(ray), 1e-4);
        float reach = min(dist, sky.fog_shadow_range);
        float3 dir = ray / dist;
        float occluded;
        if (gi.on != 0) {
            float2 scale = min(gi.scene * 0.5, float2(1024,640));
            float2 at = uv * ceil(scale) - 0.5;
            float2 f = frac(at);
            float sum = 0, weight = 0;
            [unroll] for (int i = 0; i < 4; ++i) {
                int2 o = int2(i & 1, i >> 1);
                int2 texel = clamp(int2(floor(at)) + o, int2(0), int2(ceil(scale))-1);
                float2 t = gi_light.Load(int3(texel + int2(0,640),0)).rg;
                float diff = (reach-t.y)/(0.12*reach+0.05);
                float w = (o.x==0 ? 1-f.x : f.x)*(o.y==0 ? 1-f.y : f.y)/(1+diff*diff);
                sum += w*t.x;
                weight += w;
            }
            occluded = sum / max(weight,1e-6);
        } else {
            float jitter = gradientNoise(floor(uv*shadow.screen) + 5.588238 * float(shadow.frame & 63));
            occluded = shadowedAir(dir,reach,jitter,shadow.frame==0 ? 12 : 4);
        }
        return applyHazeUv(colour, world, uv, occluded * reach / dist);
    }
#endif
    return applyHazeUv(colour, world, uv);
}

float3 litAir(float3 colour, float3 world) {
    float4 clip = mul(sky.view_proj, float4(world, 1));
    float2 uv = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
    return litAirUv(colour, world, uv);
}

// The same tilted layers continue through exposed terrain and rock meshes.
float3 mineralTint(float3 position, float footprint) {
    float bedding = position.y - dot(position.xz,float2(0.065,-0.035)) - 1.7*sin(dot(position.xz,float2(0.044,0.016)));
    float strata = valueNoise(float2((position.x + position.z) / 34, bedding / 6), 2048, 27);
    float rock = valueNoise(position.xz * 0.48 + position.y * 0.28, 2048, 53);
    float band = sin(bedding * (2 * PI / 6)) * (1-smoothstep(0.5,3,footprint));
    return float3(1.05,0.99,0.89) * (0.54 + 0.42 * strata + 0.32 * rock + 0.08 * band);
}

// Share one tint between the clustered and voxel representations. The
// low-frequency field varies by stand, with a smaller per-tree offset.
float3 leafTint(float3 origin, bool regional = false) {
    if (sky.ground_albedo.w == 0) return float3(1);
    float stand = valueNoise(origin.xz * 0.034, 2048, 412);
    float tree = regional ? valueNoise(origin.xz * 0.18, 2048, 311) : hash01(asuint(origin.xz), 311);
    float t = saturate(0.52 * tree + 0.48 * stand);
    float3 tint = lerp(float3(0.42, 0.59, 0.87), float3(1.04, 1.04, 1.08), t);
    return lerp(float3(1), tint, sky.ground_albedo.w);
}

// Fade from individual leaf lighting to the projected crown as leaves
// shrink. Both cluster and voxel hits see the same sunward gradient.
float crownExposure(float3 world, float4 root) {
    float height = sky.sun_direction.w * root.w;
    if (height <= 0) return 1;
    float3 local = (world - root.xyz) / height;
    float weight = smoothstep(0.09, 0.26, local.y) * smoothstep(24, 104, length(world - sky.eye.xyz));
    float3 radial = (local - float3(0,0.68,0)) * float3(3.7,2.9,3.7);
    float3 n = radial * rsqrt(max(dot(radial, radial), 0.28));
    float side = saturate(0.48 + 0.58 * dot(n, sky.sun_direction.xyz));
    float outside = smoothstep(0.3, 0.94, length(radial));
    float sun = lerp(0.26, 1.12, side * (0.56 + 0.44 * outside));
    return lerp(1, sun, weight);
}

// A thin sheet passes a broad backlight lobe and a narrow forward peak.
// Use the same response for individual leaves and aggregate normals.
float3 leafSun(float3 colour, float nl, float viewSun) {
    float forward = pow(saturate(viewSun), 6);
    float3 transmission = lerp(colour, sqrt(saturate(colour)), 0.22 * forward);
    float grazing = 1 - abs(nl);
    return colour * (max(nl, 0) + 0.10 * grazing * grazing)
        + transmission * (max(-nl, 0) * (0.73 + 0.27 * forward));
}

// Estimate how much of the crown above this point catches sun. The
// inner sample sees nearby leaves, the outer ring sees neighbouring crowns.
float crownLight(float3 p, uint cascade, float fallback) {
    if (cascade >= CASCADES) return fallback;
    float4 c = shadow.cascade[cascade];
    float3 q = mul(shadow.proj[cascade], float4(p + float3(0, 1.35, 0), 1)).xyz;
    float2 uv = q.xy * float2(0.5, -0.5) + 0.5;
    float r = 1.45 * c.z / c.x;
    if (any(abs(uv - 0.5) + r >= 0.5)) return fallback;
    float lit = 0;
    const float2 offsets[4] = { float2(1,0), float2(0,1), float2(-1,0), float2(0,-1) };
    [unroll] for (uint i=0; i<4; ++i)
        lit += shadow_maps.SampleCmpLevelZero(shadow_compare, float3(uv + offsets[i]*r, float(cascade)), q.z);
    return lit * 0.25;
}

// A shaded leaf still receives light scattered from its sunlit neighbours.
// Sum successive scattering events with a bounded geometric series.
float3 leafIndirect(float3 diffuse, float3 ambient, float3 sun, float openness) {
    float3 bounce = 0.46 * saturate(diffuse) * (1 - openness);
    return (ambient * (0.54 + 0.46 * openness) + sun * openness * bounce * diffuse / PI) / (1 - bounce);
}

/// Radiance leaving `s` towards `eye`, as the camera sees it, with the sun's light times `contact` and the specular
/// times `specular`.
float3 shade(Surface s, float3 eye, float contact = 1, float specular = 1, float crown = 1, bool groundLight = false) {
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

    uint cascade = CASCADES;
    float3 direct = 0;
    if (n_dot_l > 0 || s.foliage) {
        float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(at, s.geo, at_uv, cascade) * contact;
        sun *= cascadeTint(cascade);
        direct = (s.foliage ? leafSun(diffuse, n_dot_l, -dot(v, l)) : diffuse * max(n_dot_l, 0)) * sun / PI;
        if (n_dot_l > 0) {
            float3 h = normalize(v + l);
            float3 highlight = distributionGGX(saturate(dot(n, h)), alpha) * visibilitySmithGGX(n_dot_v, n_dot_l, alpha) * fresnelSchlick(saturate(dot(v, h)), f0);
            direct += highlight * specular * sun * n_dot_l;
        }
    }
    float3 open = skyIrradiance(n);
    float3 spec_alb = specularAlbedo(f0, s.roughness, n_dot_v) * specular;
    float3 ambient;
    if (gi.on != 0) {
        // The gathered light in place of the open sky's; the sky's specular by the share of it the cones kept.
        // The gather sees the current silhouette. Only the cached shadows use rest positions.
        float2 giUV = at_uv;
#ifdef WIND
        if (wind_rested) {
            float4 clip = mul(sky.view_proj, float4(s.position, 1));
            giUV = (clip.xy / clip.w) * float2(0.5, -0.5) + 0.5;
        }
#endif
        float3 e = giAtUv(s.position, giUV, s.foliage && !groundLight);
        ambient = diffuse * e / PI + spec_alb * open / PI * giKept(e, s.foliage ? open + skyIrradiance(-n) : open);
    } else {
        ambient = (diffuse + spec_alb) * open / PI;
        if (s.foliage) ambient += diffuse * skyIrradiance(-n) / PI;
    }
    if (s.foliage && shadow.count > 0) {
        float c_open = crownLight(at, cascade, 1);
        ambient = leafIndirect(diffuse, ambient, sky.sun_illuminance.rgb * sky.cloud.w, c_open);
    }
    float3 lit_col = crown * direct + sqrt(crown) * ambient;
#ifdef WIND
    return wind_rested ? litAir(lit_col, s.position) : litAirUv(lit_col, s.position, at_uv);
#else
    return litAirUv(lit_col, s.position, at_uv);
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
float3 shadeMoments(float3 albedo, float3 md, float3 mo, float roughness, uint seed, float4 q, float3 world, float3 eye, float transmission = 1, float crown = 1) {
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
    float3 lit = 0;
    float highlight = 0;
    hfloat3 sky_front = hfloat3(0);
    hfloat3 sky_back = hfloat3(0);
    hfloat3 sky_specular = hfloat3(0);
    // The plastic number's 2D sequence, in fixed point.
    float2 shift = float2(uint2(seed * 0xc13fa9a9u, seed * 0x91e10da5u) >> 8) / 16777216.0;
    uint samples = shadow.frame == 0 ? VOXEL_SAMPLES : 4;
    if (shadow.frame != 0) shift = frac(shift + float(shadow.frame & 7u) * float2(0.125, 0.375));
    float view_sun = -dot(v, l);
    SggxBasis basis = sggxBasis(s, v);
    for (uint k = 0; k < samples; k++) {
        float3 m = visibleNormal(basis, frac((k + 0.5) / samples + shift.x), frac(k * 0.618034 + shift.y));
        float nl = dot(m, l);
        float nv = max(dot(m, v), 1e-4);
        lit += lerp(albedo * max(nl, 0), leafSun(albedo, nl, view_sun), seen_thin);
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
    // The proxy steps in only beyond the last shadow cascade.
    if (cascade == CASCADES) sun *= transmission;
    sun *= cascadeTint(cascade) * crown;
    float3 sf = float3(sky_front);
    float3 sb = float3(sky_back);
    float3 ss = float3(sky_specular);
    float3 colour;
    if (gi.on != 0) {
        // The gather lights a splat as foliage, both sides: the gathered light shared out as the sky's was.
        float3 e = giAtUv(world, world_uv, true);
        float front = dot(sf, 1);
        float back = dot(sb, 1);
        float kept = giKept(e, (sf + sb) / samples);
        colour = (sun * lit / PI + sun * (fresnel * highlight) + ss / PI * kept) / samples + albedo / PI * e * (front + seen_thin * back) / max(front + back, 1e-6);
    } else {
        colour = ((sun * lit + albedo * (sf + seen_thin * sb)) / PI + sun * (fresnel * highlight) + ss / PI) / samples;
    }
    if (seen_thin > 0 && shadow.count > 0) {
        float c_open = crownLight(world, cascade, transmission);
        float3 direct = (sun * lit / PI + sun * (fresnel * highlight)) / samples;
        float3 indirect = leafIndirect(albedo, colour - direct, sky.sun_illuminance.rgb * sky.cloud.w, c_open);
        colour = lerp(colour, direct + sqrt(crown) * indirect, seen_thin);
    }
    return litAirUv(colour, world, world_uv);
}

/// Radiance leaving voxel record `r` (`baked.Voxel`) of an instance turned by `q`, at `world`, towards `eye`, through
/// the haze; `seed` shifts the samples. The surfaces' normals inside are an SGGX distribution (Heitz et al. 2015) with their second moment,
/// thin surfaces weighed twice as both their sides face out. The mesh's own shading is
/// averaged over the normals the viewer sees, `VOXEL_SAMPLES` of them: thin surfaces lit by |n.l| and from both
/// sides, solid ones by max(n.l, 0) and from their own side, and each its GGX highlight where the sun is on the side
/// the viewer sees, so the highlight is the surfaces' lobe spread by their normals and shadowed where they turn
/// away. The sky is six irradiance samples along the instance's axes.
float3 shadeVoxel(uint4 r, uint seed, float4 q, float3 world, float3 eye, float4 origin) {
    float3 albedo = float3(unorm8(r.x, 0), unorm8(r.x, 8), unorm8(r.x, 16));
    albedo = select(albedo <= 0.04045, albedo / 12.92, pow((albedo + 0.055) / 1.055, 2.4));
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    float thin = saturate(2 * dot(md, float3(1)) - 1);
    albedo *= lerp(float3(1), leafTint(origin.xyz), thin);
    return shadeMoments(albedo, md, mo, unorm8(r.w, 24), seed, q, world, eye, 1, lerp(1, crownExposure(world, origin), thin));
}
