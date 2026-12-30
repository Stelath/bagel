import shared;
import sky;
import lighting;
import realistic;
import layered;

static bool is_skin = false;
static bool is_hair = false;
static float3 strand = 0;
static float thin = 0;
static float kept = 1;
static float free = 1;
static float4 about = 0;
static float damp = 0;
static float3 film = 0;
static float unseen = 0;
static float lost = 0;
static float mirrored = 0;

static const float SKIN_F0 = 0.035;

struct People<Base : ISurface> : ISurface {
    override static void prepare(inout Surface s, Material m, float mask, float3 smooth) {
        is_hair = isHair(m);
        is_skin = m.vary.z == 0 && any(m.skin.rgb > 0);
        float pixel = 2 * length(s.position - sky.eye.xyz) / (length(sky.view_proj[1].xyz) * shadow.screen.y);
        if (is_skin) {
            thin = m.glow.w > 0 ? mask : 0;
            kept = 1 - s.metallic;
            s.metallic = 0;
            unseen = 0.04 * smoothstep(0.0001, 0.0010, pixel) * smoothstep(0.10, 0.16, s.roughness);
        }
        else if (is_hair) {
            strand = smooth;
            free = 1 - m.vary.w;
            lost = smoothstep(0.00012, 0.0005, pixel);
            float3 v = normalize(sky.eye.xyz - s.position);
            s.normal = normalize(v - strand * dot(v, strand) + 1e-4 * v);
            s.round = s.normal;
        } else {
            Base.prepare(s, m, mask, smooth);
            damp = m.skin.w < 0.05 ? m.coat.w : 0;
            film = smooth;
        }
    }

    override static void among(float4 hairs) { about = hairs; }

    /// Jimenez et al. 2010, Nagano et al. 2015.
    override static void strained(inout Surface s, float much) {
        if (!is_skin) return;
        float pressed = 1 - exp(min(0, 1.4 * much)), drawn = saturate(1.6 * much);
        kept = lerp(pow(kept, 1 + 2 * pressed), 1, drawn);
        s.base_color *= lerp(float3(1), float3(1.0, 0.88, 0.87), pressed) * lerp(float3(1), float3(1.03, 1.10, 1.08), drawn);
        s.normal = normalize(s.round + (s.normal - s.round) * (1 + 0.8 * pressed) * (1 - 0.6 * drawn));
    }

    override static float polish(float roughness) { return !is_skin ? Base.polish(roughness) : gi.on == 3 ? 1 - smoothstep(0.5, 0.7, roughness) : 1 - smoothstep(0.2, 0.45, roughness); }

    override static float apart() { return is_skin ? 1 / (2 + mirrored) : is_hair ? 0.95 - 0.4 * lost : 1; }

    override static bool folds() { return !is_hair; }

    override static bool lightBehind(Surface s) { return is_hair || (is_skin ? thin > 0 : Base.lightBehind(s)); }

    override static float sunReach(Surface s) {
        if (is_hair) return HAIR_DEEP;
        if (!is_skin && damp > 0) return 0.006;
        return is_skin ? 0.014 * thin * smoothstep(0.2, -0.1, dot(s.normal, sky.sun_direction.xyz)) : Base.sunReach(s);
    }

    static float3 respond(Surface s, Light light, float3 v, float gloss) {
        if (is_hair) {
            float past = max(0, about.w + dot(about.xyz, light.to));
            return (hairShines(s.base_color, s.roughness, strand, light.to, v) + hairPasses(s.base_color, strand, light.to, v, light.seen * exp(-past), saturate(about.w))) * light.colour * getsPast(past, s.base_color);
        }
        if (!is_skin) return Base.respond(s, light, v, gloss);
        float n_dot_l = dot(s.normal, light.to);
        // Chan 2018.
        float in_reach = saturate(dot(s.round, light.to) + 2 * kept * kept);
        float3 sent = s.base_color * max(n_dot_l, 0) * in_reach / PI;
        sent += thin * float3(0.11, 0.012, 0.010) * saturate(0.25 - 0.75 * n_dot_l) / PI;
        sent *= light.colour;
        if (n_dot_l > 0) {
            float3 h = normalize(v + light.to);
            float3 shine = lobes(s.normal, light.to, v, s.roughness, 0) * fresnelSchlick(saturate(dot(v, h)), SKIN_F0) * gloss * in_reach * light.colour * n_dot_l;
            mirrored += dot(shine, float3(1.0 / 3));
            sent += shine;
        }
        return sent;
    }

    /// Two lobes, as Graham et al. 2013 measured them on foreheads and cheeks.
    static float lobes(float3 n, float3 to, float3 v, float roughness, float source) {
        float3 h = normalize(v + to);
        float n_dot_h = saturate(dot(n, h)), n_dot_v = max(dot(n, v), 1e-4), n_dot_l = saturate(dot(n, to));
        float rough = roughness * roughness;
        float broad = sqrt(rough * rough + unseen + source);
        float tight = sqrt(0.09 * rough * rough + 0.3 * unseen + source);
        float oily = filmShare(roughness);
        return (1 - oily) * distributionGGX(n_dot_h, broad) * visibilitySmithGGX(n_dot_v, n_dot_l, broad)
            + oily * distributionGGX(n_dot_h, tight) * visibilitySmithGGX(n_dot_v, n_dot_l, tight);
    }

    static float3 leaning(float3 at, float2 uv, float3 n, float4 found) {
        float3 way = 0;
        for (uint i = 0; i < 3; i++) {
            float3 axis = 0;
            axis[i] = 1;
            float2 to_and_fro = giTurned(at, uv, float3x3(n, axis, -axis), found);
            way += axis * (to_and_fro.x - to_and_fro.y);
        }
        return way;
    }

    static float3 respondAround(Surface s, Around around, float3 v, float gloss) {
        if (is_hair) {
            float past = max(0, about.w - 0.6 * length(about.xyz));
            float3 shine = around.open, glossy = 0;
            if (gi.on == 3) {
                float sin_v = dot(strand, v);
                float3 to = normalize(v - sin_v * strand + 1e-4 * s.normal), beside = cross(strand, to);
                float2 cone = sqrt(saturate(1 - sin_v * sin_v)) * float2(0.36, 0.93);
                float3x3 ways = { s.normal, -sin_v * strand + cone.x * to + cone.y * beside, -sin_v * strand + cone.x * to - cone.y * beside };
                float2 uv = screenUv(s.position);
                float4 found = giOn(s.position, uv, false, 0);
                float2 turned = giTurned(s.position, uv, ways, found);
                if (any(about.xyz != 0)) {
                    float3 open = -normalize(about.xyz);
                    around.light = found.rgb * giTurned(s.position, uv, float3x3(s.normal, open, -open), found).x;
                }
                shine = found.rgb * dot(turned, turned) / max(turned.x + turned.y, 1e-3);
                float3 way = leaning(s.position, uv, s.normal, found);
                float much = length(way);
                if (much > 0.02) {
                    way /= much;
                    float b = s.roughness * s.roughness;
                    glossy = hairShines(s.base_color, pow(b * b + 0.02, 0.25), strand, way, v) * found.rgb * much * getsPast(max(0, about.w + dot(about.xyz, way)), s.base_color);
                    shine *= 1 - 0.7 * saturate(much);
                }
            }
            // Chiang et al. 2016.
            return glossy + (s.base_color * around.light * getsPast(0.5 * past, s.base_color) + (0.07 + 0.10 * pow(s.base_color, 0.6)) * free * shine * exp(-past)) / PI;
        }
        if (!is_skin && damp > 0) {
            float seen = giKept(around.open, skyIrradiance(s.normal));
            float3 mirrored = 0;
            float known = 0;
            if (gi.on == 3) {
                float4 found = giGloss(s.position, screenUv(s.position), s.geo, 0);
                mirrored = found.rgb;
                known = found.w;
            }
            if (known < 1) mirrored = lerp(lerp(around.open / PI + glint(s, v), skyDiffuse(reflect(-v, film), false), smoothstep(0.08, 0.3, seen)), mirrored, known);
            return Base.respondAround(s, around, v, 0) + damp * fresnelSchlick(saturate(dot(film, v)), 0.04) * mirrored;
        }
        if (!is_skin) return Base.respondAround(s, around, v, gloss);
        around.light *= inFold(exp(-0.5 * max(0, about.w + 0.6 * dot(about.xyz, s.round))), s.base_color);
        float n_dot_v = max(max(dot(s.normal, v), 0.7 * dot(s.round, v)), 0.3);
        float broad = pow(s.roughness * s.roughness * s.roughness * s.roughness + unseen, 0.25);
        float3 shine = specularAlbedo(SKIN_F0, broad, n_dot_v) * gloss * kept * around.open / PI;
        if (gi.on == 3 && gi.gloss_factor > 1) {
            float2 uv = screenUv(s.position);
            float3 way = leaning(s.position, uv, s.round, giOn(s.position, uv, false, 0));
            float much = length(way);
            if (much > 0.02) {
                way /= much;
                float facing = saturate(dot(s.normal, way)), before = saturate(dot(s.round, way));
                shine *= clamp((lobes(s.normal, way, v, s.roughness, 0.008) * facing * much + 0.02) / (lobes(s.round, way, v, s.roughness, 0.008) * before * much + 0.02), 0.3, 4);
            }
        }
        mirrored += dot(shine, float3(1.0 / 3));
        return s.base_color * inFold(kept, s.base_color) * around.light / PI + shine;
    }

    override static float3 respondFar(Far f, float3 v) { return Base.respondFar(f, v); }
};

float3 glint(Surface s, float3 v) {
    if (gi.on < 2) return 0;
    float3 at = s.position - 0.0078 * film;
    float2 uv = screenUv(at);
    float4 found = giOn(at, uv, false, 0);
    float3 way = 0;
    float2 apart = float(lookTile(gi)) / gi.scene;
    for (uint i = 0; i < 12; i++) {
        float3 axis = 0;
        axis[i % 3] = 1;
        float3x3 ways = { normalize(sky.eye.xyz - at), axis, -axis };
        float2 to = giTurned(at, uv + apart * (float2(i / 3 & 1, i / 6) * 2 - 1), ways, found);
        way += 0.25 * axis * (to[0] - to[1]);
    }
    float much = length(way);
    if (much < 0.05) return 0;
    float inside = smoothstep(0.5, 0.6, s.roughness) * smoothstep(0.95, 0.985, dot(reflect(-v, film), normalize(way / much + 1.8 * v)));
    return found.rgb * much * inside / 0.2;
}

typealias RealisticPeople = People<LayeredRealistic>;

/// Marschner et al. 2003's three ways, in Karis 2016's fits, without the tilt of the scales.
float3 hairShines(float3 c, float roughness, float3 t, float3 l, float3 v) {
    c = max(c, 1e-3);
    float sin_l = clamp(dot(t, l), -1, 1);
    float sin_v = clamp(dot(t, v), -1, 1);
    float cos_d = cos(0.5 * abs(asin(sin_v) - asin(sin_l)));
    float3 lp = l - sin_l * t;
    float3 vp = v - sin_v * t;
    float cos_phi = dot(lp, vp) * rsqrt(dot(lp, lp) * dot(vp, vp) + 1e-4);
    float cos_half = sqrt(saturate(0.5 + 0.5 * cos_phi));
    float b = roughness * roughness;
    float across = sin_l + sin_v;
    float3 sent = lengthwise(b, across) * 0.25 * cos_half * fresnelSchlick(sqrt(saturate(0.5 + 0.5 * dot(v, l))), 0.0465).x;
    float a = 1 / (1.19 / cos_d + 0.36 * cos_d);
    float h = cos_half * (1 + a * (0.6 - 0.8 * cos_phi));
    float f = fresnelSchlick(cos_d * sqrt(saturate(1 - h * h)), 0.0465).x;
    sent += lengthwise(0.5 * b, across) * exp(-3.65 * cos_phi - 3.98) * (1 - f) * (1 - f) * pow(c, 0.5 * sqrt(max(1 - h * h * a * a, 0)) / cos_d);
    f = fresnelSchlick(cos_d * 0.5, 0.0465).x;
    sent += lengthwise(2 * b, across) * exp(17 * cos_phi - 16.78) * (1 - f) * (1 - f) * f * pow(c, 0.8 / cos_d);
    return sent * free;
}

/// After charbaby (MIT).
float3 manyTimes(float3 c, float left) {
    const float3 seen = float3(0.2126, 0.7152, 0.0722);
    float y = max(dot(c, seen), 1e-4);
    float3 hue = pow(max(c, 1e-5), 0.5 + 0.25 * saturate(4 * y));
    return hue * sqrt(y) / dot(hue, seen) / (1 - 0.89 * y * saturate(left));
}

float3 hairPasses(float3 c, float3 t, float3 l, float3 v, float seen, float among) {
    c = max(c, 1e-3);
    float3 n = normalize(v - t * dot(t, v) + 1e-4 * v);
    float around = 0.5 * saturate((dot(n, l) + 1) * 0.25) / PI;
    return manyTimes(c, seen * among) * around * pow(c / dot(c, float3(0.2126, 0.7152, 0.0722)), 0.5 * (1 - seen));
}

/// Zinke et al. 2008; the pigment is Chiang et al. 2016's.
float3 getsPast(float hairs, float3 c) {
    float3 absorbs = log(max(c, 1e-3)) / 5.9;
    return exp(-hairs * (1 - 0.65 * exp(-2 * absorbs * absorbs)));
}

float lengthwise(float b, float x) {
    return exp(-0.5 * x * x / (b * b)) / (sqrt(2 * PI) * b);
}
