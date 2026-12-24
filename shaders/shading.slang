// What a pass calls to light what it draws: lighting.slang's light, the game's surface part and its air part, one after
// the other. `parts` is written when the game is built, by src/parts.zig, and names the two.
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

/// Radiance leaving `s` towards `eye`, as the camera sees it, with the sun's light times `contact.x`, light
/// bounced indoors by what `contact.y` leaves of it, and the specular times `specular`.
float3 shade(Surface s, float3 eye, float2 contact = 1, float specular = 1, float crown = 1, bool groundLight = false) {
#ifdef WEATHER
    if (!wetted) wet(s.base_color, s.roughness, s.metallic, s.foliage, s.normal.y);
#endif
    // A leaf's ribs and curl break up its gloss. Grass comes with its own.
    if (s.foliage && !groundLight) specular *= 0.4;
    float2 uv = screenUv(s.position);
    float3 sent = answer<SurfacePart>(s, uv, normalize(eye - s.position), specular, contact, crown, groundLight);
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
/// the air; `seed` shifts the samples.
float3 shadeVoxel(uint4 r, uint seed, float4 q, float3 world, float3 eye, float4 origin) {
    float3 albedo = float3(unorm8(r.x, 0), unorm8(r.x, 8), unorm8(r.x, 16));
    albedo = select(albedo <= 0.04045, albedo / 12.92, pow((albedo + 0.055) / 1.055, 2.4));
    float3 md = float3(unorm8(r.y, 16), unorm8(r.y, 24), unorm8(r.z, 0));
    float3 mo = 0.5 * float3(snorm8(r.z, 8), snorm8(r.z, 16), snorm8(r.z, 24)); // xy, xz, yz
    float thin = saturate(2 * dot(md, float3(1)) - 1);
    albedo *= lerp(float3(1), leafTint(origin.xyz), thin);
    Far f = { world, albedo, unorm8(r.w, 24), md, mo, q, seed, 1, lerp(1, crownExposure(world, origin), thin) };
    return shadeFar(f, eye);
}
