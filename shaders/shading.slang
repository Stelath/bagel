// What a pass calls to light what it draws: lighting.slang's light, the game's lights part, its surface part and its air
// part, one after the other. `parts` is written when the game is built, by src/parts.zig, and names them.
import shared;
import sky;
import shadow;
import lighting;
import parts;

/// The air before `p`, at `uv` across the view, for water and drops (`IAir.quick`).
float4 airTo(float3 p, float2 uv) {
    return AirPart.quick(p, uv);
}

float4 airTo(float3 p) {
    return airTo(p, screenUv(p));
}

/// The sky along unit `dir`, where nothing hides it.
float3 skyBehind(float3 dir) {
    if (shadow.show >= SHOW_COLOUR) return 0;
    return seenThrough(AirPart.beyond(dir), SkyPart.behind(dir));
}

/// `materialSurface` with the game's textures part, made ready for its surface part.
Surface surfaceOf(Material m, float3 place, float3 position, float3 normal, bool back, float2 uv, float2 uv_dx, float2 uv_dy, float3 p_dx, float3 p_dy,
                  Texture2DArray<float4> b0, Texture2DArray<float4> b1, Texture2DArray<float4> b2, Texture2DArray<float4> b3,
                  Texture2DArray<float4> n0, Texture2DArray<float4> n1, Texture2DArray<float4> n2, Texture2DArray<float4> n3,
                  Texture2DArray<float4> r0, Texture2DArray<float4> r1, Texture2DArray<float4> r2, Texture2DArray<float4> r3, SamplerState sampler) {
    float mask;
    Surface s = materialSurface<TexturesPart>(m, place, mask, position, normal, back, uv, uv_dx, uv_dy, p_dx, p_dy, b0, b1, b2, b3, n0, n1, n2, n3, r0, r1, r2, r3, sampler);
    SurfacePart.prepare(s, m, mask, normalize(normal) * (back ? -1.0 : 1.0));
    return s;
}

#ifdef RAW
/// What a pass that shades draws in a build for a package that takes the grain out of light by rays itself: beside the light
/// what `Guides` in src/steps.zig holds.
struct Shaded {
    float4 light : SV_Target0;
    float4 diffuse : SV_Target1;
    float4 specular : SV_Target2;
    float4 normal : SV_Target3;
};

/// Of what was shaded last; until then the sky's.
static Shaded guides = { 0, 0.5, 0, 0 };

/// What a surface facing unit `n`, seen from along unit `v`, sends back of the light on it.
void guide(float3 base_color, float metallic, float roughness, float3 n, float3 v) {
    guides.diffuse = float4(base_color * (1 - metallic), 1);
    guides.specular = float4(specularAlbedo(lerp(float3(0.04), base_color, metallic), roughness, saturate(dot(n, v))), 1);
    guides.normal = float4(n, max(roughness, MIN_ROUGHNESS));
}

Shaded shaded(float3 light, float alpha = 1) {
    guides.light = float4(light, alpha);
    return guides;
}
#else
typealias Shaded = float4;

Shaded shaded(float3 light, float alpha = 1) {
    return float4(light, alpha);
}
#endif

float3 srgbDecode(float3 c) {
    return select(c <= 0.04045, c / 12.92, pow((c + 0.055) / 1.055, 2.4));
}

/// What `--show` draws of a surface `away` from the eye, for SHOW_COLOUR to SHOW_DEPTH. All but the colour come out of the
/// tone pass as the display values they are here: a normal n as (n + 1) / 2, depth as log2(1 + metres) / 16.
float3 partOf(float3 base_color, float3 normal, float roughness, float3 away) {
    if (shadow.show == SHOW_COLOUR) return base_color;
    if (shadow.show == SHOW_NORMALS) return srgbDecode(0.5 + 0.5 * normal);
    return srgbDecode(float3(shadow.show == SHOW_ROUGHNESS ? roughness : log2(1 + length(away)) / 16));
}

/// Radiance leaving `s` towards `eye`, as the camera sees it, with the sun's light times `contact.x`, light
/// bounced indoors by what `contact.y` leaves of it, and the specular times `specular`.
float3 shade(Surface s, float3 eye, float2 contact = 1, float specular = 1, float crown = 1, bool groundLight = false) {
#ifdef WEATHER
    if (!wetted) wet(s.base_color, s.roughness, s.metallic, s.foliage, s.normal.y);
    if (sky.snow.x > 0) snowOn(s, eye);
#endif
    // A leaf's ribs and curl break up its gloss, where its maps do not. Grass comes with its own.
    if (s.foliage && !s.veined && !groundLight) specular *= 0.4;
    if (shadow.show == SHOW_CLAY) {
        s.base_color = 0.5;
        s.metallic = 0;
        specular = 0;
    }
    float2 uv = screenUv(s.position);
    float3 v = normalize(eye - s.position);
#ifdef RAW
    guide(s.base_color, s.metallic, s.roughness, s.normal, v);
#endif
    if (shadow.show >= SHOW_COLOUR && shadow.show <= SHOW_DEPTH) return partOf(s.base_color, s.normal, s.roughness, s.position - eye);
    float3 sent = answer<SurfacePart>(s, uv, v, specular, contact, crown, groundLight);
    for (uint i = 0; i < LightsPart.count() && shadow.show != SHOW_INDIRECT; i++) {
        Light light = LightsPart.at(i, s.position);
        float facing = dot(s.normal, light.to);
        if (light.seen <= 0 || (facing <= 0 && !SurfacePart.lightBehind(s))) continue;
        if (!s.foliage && facing > 0) {
            // Bumps shade each other where the light grazes the surface they are on (Estevez, Lecocq and Stein 2019).
            float g = min(abs(dot(s.geo, light.to)) / max(facing * abs(dot(s.geo, s.normal)), 1e-4), 1);
            light.colour *= g * (1 + g - g * g);
        }
        // A broad light close by has a broad highlight (Karis 2013).
        Surface wider = s;
        wider.roughness = sqrt(saturate(s.roughness * s.roughness + 0.5 * light.wide));
        sent += SurfacePart.respond(wider, light, v, specular * (1 - light.dull));
    }
    return shadow.show >= SHOW_COLOUR ? sent : seenThrough(AirPart.between(s.position, uv), sent);
}

/// Radiance leaving `f` towards `eye`, as the camera sees it.
float3 shadeFar(Far f, float3 eye) {
#ifdef WEATHER
    // As leaves, which most voxels and the canopy are.
    wet(f.albedo, f.roughness, 0, true, 1);
#endif
    float3 v = normalize(eye - f.position);
    if (shadow.show == SHOW_CLAY) f.albedo = 0.5;
#ifdef RAW
    guide(f.albedo, 0, f.roughness, f.facing(v), v);
#endif
    if (shadow.show >= SHOW_COLOUR && shadow.show <= SHOW_DEPTH) return partOf(f.albedo, f.facing(v), f.roughness, f.position - eye);
    float3 sent = SurfacePart.respondFar(f, v);
    return shadow.show >= SHOW_COLOUR ? sent : seenThrough(AirPart.between(f.position, screenUv(f.position)), sent);
}

/// Radiance leaving voxel record `r` (`baked.Voxel`) of an instance turned by `q`, at `world`, towards `eye`, through
/// the air; `seed` shifts the samples.
float3 shadeVoxel(uint4 r, uint seed, float4 q, float3 world, float3 eye, float4 origin) {
    float3 albedo = srgbDecode(float3(unorm8(r.x, 0), unorm8(r.x, 8), unorm8(r.x, 16)));
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    float thin = saturate(2 * dot(md, float3(1)) - 1);
    albedo *= lerp(float3(1), leafTint(origin.xyz), thin);
    Far f = { world, albedo, unorm8(r.w, 24), md, mo, q, seed, 1, lerp(1, crownExposure(world, origin), thin) };
    return shadeFar(f, eye);
}
