// When a crest makes white water, for any wave: how much air gets into it, and how old it is in the wave's own time. It knows no wave:
// whoever has one tells where a place is from where the froth is born (`ICrest`). shaders/heap.slang draws it. No globals.
import shared;

/// Metres a second between which water that meets water begins to take air down with it, and takes all that it can hold.
static const float2 FAST = float2(1, 4);
/// How much of the air that it can hold gets into water that goes at `v` metres a second, 0 to 1: where it closes in on other water, `meets`
/// 0 to 1, or where it `falls`, 0 to 1 as nothing holds it up, with an edge as sharp as `convex`. After Ihmsen and others 2012, and for
/// `falls` Stomakhin and others 2023.
float crestAir(float v, float meets, float falls, float convex) {
    return smoothstep(FAST.x * FAST.x, FAST.y * FAST.y, v * v) * saturate(max(meets, falls * convex));
}

/// How old it is `seconds` after its air came in, in the own time of a wave `high` metres high.
float crestAge(float seconds, float high) { return seconds / sqrt(high / 9.81); }

/// How far drops that were thrown up have come at `age`, in heights of the wave.
float thrownUp(float age) {
    float t = clamp(age, 0, 1.04);
    return (0.566 - 0.468 * t) * t;
}

/// Where a wave makes froth.
interface ICrest {
    /// Metres across and up from there that `p` is, the first less than 0 on the side it is steeper to; metres along the crest; the age there.
    float4 from(float3 p);
}
