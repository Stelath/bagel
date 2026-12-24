// Lamps, the part `lights` of a game that names `bagel.lamps`: those of `Environment.lamps` nearest the camera.
// shortcut: they cast no shadow, and light what is behind a wall within their reach; draw a depth map for each when a
// game has lamps in rooms side by side.
import shared;
import sky;
import lighting;

struct Lamps : ILights {
    static uint count() { return sky.lamp_count; }

    static Light at(uint i, float3 position) {
        Lamp l = sky.lamps[i];
        Light o = (Light)0;
        float3 to = l.at.xyz - position;
        float d2 = dot(to, to);
        float share = d2 / (l.at.w * l.at.w);
        if (share >= 1) return o;
        o.to = to * rsqrt(max(d2, 1e-10));
        // A flat one gives less the flatter its face is seen, and ends softly at its spread.
        float ahead = -dot(o.to, l.facing.xyz);
        float shines = l.facing.w < -1 ? 1 : max(ahead, 0) * smoothstep(l.facing.w, lerp(l.facing.w, 1, 0.2), ahead);
        // The inverse square, of a disc rather than a point, and nothing left at its reach.
        float end = 1 - share * share;
        o.seen = shines > 0 ? 1 : 0;
        o.colour = l.light.rgb * shines * end * end / (d2 + l.light.w * l.light.w);
        o.open = o.colour;
        o.wide = l.light.w * rsqrt(max(d2, 1e-10));
        o.dull = l.more.x;
        return o;
    }
};
