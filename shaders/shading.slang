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
    return seenThrough(AirPart.beyond(dir), skyRadiance(dir));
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

/// Radiance leaving `s` towards `eye`, as the camera sees it, with the sun's light times `contact.x`, light
/// bounced indoors by what `contact.y` leaves of it, and the specular times `specular`.
float3 shade(Surface s, float3 eye, float2 contact = 1, float specular = 1, float crown = 1, bool groundLight = false) {
#ifdef WEATHER
    if (!wetted) wet(s.base_color, s.roughness, s.metallic, s.foliage, s.normal.y);
#endif
    // A leaf's ribs and curl break up its gloss. Grass comes with its own.
    if (s.foliage && !groundLight) specular *= 0.4;
    float2 uv = screenUv(s.position);
    float3 v = normalize(eye - s.position);
    float3 sent = answer<SurfacePart>(s, uv, v, specular, contact, crown, groundLight);
    for (uint i = 0; i < LightsPart.count(); i++) {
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
    return seenThrough(AirPart.between(s.position, uv), sent);
}

/// Radiance leaving `f` towards `eye`, as the camera sees it.
float3 shadeFar(Far f, float3 eye) {
#ifdef WEATHER
    // As leaves, which most voxels and the canopy are.
    wet(f.albedo, f.roughness, 0, true, 1);
#endif
    shadows_sway = false; // too far off to see its shadows move
    float3 sent = SurfacePart.respondFar(f, normalize(eye - f.position));
    return seenThrough(AirPart.between(f.position, screenUv(f.position)), sent);
}

/// Radiance leaving voxel record `r` (`baked.Voxel`) of an instance turned by `q`, at `world`, towards `eye`, through
/// the air; `seed` shifts the samples. `m` is the material most of its surfaces have: they are prepared as the mesh's are up
/// close, as one that faces as those seen do on average.
float3 shadeVoxel(uint4 r, Material m, uint seed, float4 q, float3 world, float3 eye, float4 origin) {
    float3 albedo = float3(unorm8(r.x, 0), unorm8(r.x, 8), unorm8(r.x, 16));
    albedo = select(albedo <= 0.04045, albedo / 12.92, pow((albedo + 0.055) / 1.055, 2.4));
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    Surface s;
    s.position = world;
    float3 v = rotate(conjugate(q), normalize(eye - world));
    s.normal = normalize(rotate(q, mul(float3x3(md.x, mo.x, mo.y, mo.x, md.y, mo.z, mo.y, mo.z, md.z), v) + 1e-4 * v));
    s.base_color = albedo;
    s.metallic = float(r.w >> 6 & 7) / 7;
    s.roughness = max(unorm8(r.w, 24), MIN_ROUGHNESS);
    s.cloth = m.two_sided == 2;
    s.foliage = isLeaf(m);
    s.through = m.through;
    s.geo = s.normal;
    s.round = s.normal;
    s.bend = 0;
    SurfacePart.prepare(s, m, float(r.w >> 9 & 7) / 7, s.normal);
    // What is thin among solid things is their leaves.
    float sheets = m.two_sided != 0 && !isLeaf(m) ? 1 : 0;
    float leaves = saturate(2 * dot(md, float3(1)) - 1) * (1 - sheets);
    s.base_color *= lerp(float3(1), leafTint(origin.xyz), leaves);
    Far f = { world, s.base_color, s.roughness, md, mo, q, seed, 1, lerp(1, crownExposure(world, origin), leaves), s.metallic, 0, s.cloth ? 1 : 0, sheets, float3(int3(r.w << 16, r.w << 12, r.w << 8) >> 28) / 7 };
    return shadeFar(f, eye);
}
