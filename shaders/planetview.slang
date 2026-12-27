// The sky-view table over `Environment.planet`, instead of atmosphere.slang's `fs_sky_view`: a ray that lands meets the sea there and
// the weather's clouds as white sheets. Whatever ray meets nothing reads this table and the light from below is summed from it, so
// mirrors show the clouds and hulls are lit by them. All of the ground's light is in it, so its alpha is 0.
//
// shortcut: the table is folded at the sun's plane, so either half of the planet is the other's mirror image, and the sun's glint is
// left out: fine for a dish or a hull; a clean flat mirror needs a sightline of its own (planet.slang).
import shared;
import air;
import sky;
import planet;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// The sightline through `texel` of the table.
Sightline lineAt(float2 texel) {
    Air a = world.air;
    bool lands;
    float2 at = skyViewParams(a.ground_radius, a.camera_radius, texel / float2(SKY_VIEW_SIZE), lands);
    float2 sun = sunAzimuth(a.sun_direction.xyz), flat = float2(at.y, sqrt(saturate(1 - at.y * at.y))) * sqrt(saturate(1 - at.x * at.x));
    Sightline l = Sightline.along(float3(flat.x * sun.x - flat.y * sun.y, at.x, flat.x * sun.y + flat.y * sun.x));
    // On the horizon's own row the table says which side of it this is.
    l.lands = lands;
    l.air = l.within(a.top_radius);
    return l;
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    Air a = world.air;
    Sightline l = lineAt(position.xy);
    if (l.air.y <= l.air.x) return 0;
    a.sun_direction.xyz = l.sun;
    Scattering o = integrate(a, air_through, air_again, sky_sampler, l.at(l.air.x), l.dir, l.air.y - l.air.x, 32, a.camera_radius <= a.top_radius, true, true, false);
    if (!l.lands) return float4(o.light, 0);
    // The weather is finer than a texel.
    const uint n = 3;
    for (uint i = 0; i < n * n; i++) {
        Sightline k = lineAt(floor(position.xy) + (float2(i % n, i / n) + 0.5) / n);
        float3 p = k.at(k.air.y), up = normalize(p);
        Scattering seen = { 0, 1, 0 };
        float ice = k.within(a.ground_radius + world.cirrus.z).x;
        if (world.cirrus.x > 0 && ice > 0) iceAt(seen, a, k, ice);
        float depth = cloudsAlong(p, up, world.clouds.y, cloudTops(), 6, 0.5, max(0.01 * k.air.y, 0.5));
        float m = max(dot(up, l.sun), 0.02), white = sentBack(m, depth), even = sentBack(0.67, depth);
        float3 sun = sunAt(a, p) * m, dome = domeAt(a, p);
        // Of an even sky the sea's face sends back a sixteenth.
        seen.light += seen.transmittance / PI * (sun * (white + (1 - white) * world.sea.rgb) + dome * (even + (1 - even) * (world.sea.rgb + 0.06)));
        o.light += o.transmittance * seen.light / (n * n);
    }
    return float4(o.light, 0);
}
