// Dust that hangs in the air of a room and shows where the sun gets in: the shaft, marched through the sun's shadows, and
// motes that wander and glint in it. An air part, `bagel.dust`, to stand before `bagel.haze`; it adds the boxes of
// `Environment.dust` nearest the camera.
import shared;
import sky;
import shadow;
import lighting;

struct Dusty : IAir {
    static float4 between(float3 world, float2 uv) {
        float4 air = float4(0, 0, 0, 1);
        // Without shadows the whole box would glow.
        if (shadow.count == 0) return air;
        float3 ray = world - sky.eye.xyz;
        float far = max(length(ray), 1e-4);
        float3 dir = ray / far;
        // Most goes on the way it was going, a little comes back.
        float towards = dot(dir, sky.sun_direction.xyz);
        float3 sun = sky.sun_illuminance.rgb * sky.cloud.w * (0.72 * hgPhase(0.62, towards) + 0.28 * hgPhase(-0.15, towards));
        for (uint i = 0; i < sky.dust_count; i++) {
            DustBox box = sky.dust[i];
            float3 slope = 1 / select(abs(dir) < 1e-6, 1e-6, dir);
            float3 a = (box.centre.xyz - box.half.xyz - sky.eye.xyz) * slope;
            float3 b = (box.centre.xyz + box.half.xyz - sky.eye.xyz) * slope;
            float3 enter = min(a, b);
            float3 leave = max(a, b);
            float t0 = max(max(enter.x, max(enter.y, enter.z)), 0);
            float t1 = min(min(leave.x, min(leave.y, leave.z)), far);
            if (t1 <= t0) continue;
            float thick = box.centre.w * (t1 - t0);
            float lit = shaft(box, dir, t0, t1, uv, thick);
            if (box.half.w > 0) lit += motes(box, dir, t0, t1);
            air = float4(seenThrough(air, sun * lit), air.a * exp(-thick));
        }
        return air;
    }

    override static float4 beyond(float3 dir) {
        float3 far = sky.eye.xyz + 1e5 * dir;
        return between(far, screenUv(far));
    }
};

/// The light the dust scatters from `t0` to `t1` along unit `dir`, of the sun's. `thick`, how much dust that is, becomes less for a puff.
float shaft(DustBox box, float3 dir, float t0, float t1, float2 uv, inout float thick) {
    float jitter = gradientNoise(floor(uv * shadow.screen) + 5.588238 * float(shadow.frame & 63));
    uint steps = shadow.frame == 0 ? 32 : 10;
    float dt = (t1 - t0) / steps;
    float sum = 0;
    float puffed = 0;
    [loop] for (uint k = 0; k < steps; k++) {
        float3 p = sky.eye.xyz + dir * (t0 + (k + jitter) * dt);
        float3 q = (p - box.centre.xyz) / box.half.xyz;
        // Thicker here and there, and slowly stirred.
        float3 wave = sin(5 * q + 2.6 * q.zxy + sky.seconds * float3(0.11, 0.07, 0.09));
        float stir = 1 + 0.4 * (wave.x * wave.y + wave.z) / 2;
        float middle = saturate(1 - dot(q, q));
        float there = box.mote.w > 0 ? middle * middle : smoothstep(1, 0.9, max(abs(q.x), max(abs(q.y), abs(q.z))));
        puffed += there;
        sum += stir * there * sunInAir(p);
    }
    if (box.mote.w > 0) thick *= puffed / steps;
    return box.centre.w * dt * sum;
}

/// The motes' light, of the sun's: one keeps to each cell the ray goes through (Amanatides and Woo 1987).
float motes(DustBox box, float3 dir, float t0, float t1) {
    float side = box.half.w;
    float3 eye = sky.eye.xyz;
    float3 slope = 1 / select(abs(dir) < 1e-6, 1e-6, dir);
    int3 way = int3(sign(slope));
    float3 from = (eye + dir * (t0 + 1e-5)) / side;
    int3 cell = int3(floor(from));
    float3 next = t0 + (float3(cell) + max(float3(way), 0) - from) * side * slope;
    // A pixel's half angle, which a mote is never drawn finer than.
    float pixel = 1 / (length(sky.view_proj[1].xyz) * shadow.screen.y);
    float sum = 0;
    // shortcut: 64 cells far, past which motes this close together are hard to tell apart; more for a lens that zooms in.
    [loop] for (uint k = 0; k < 64; k++) {
        uint2 key = uint2(uint(cell.x) * 73856093u ^ uint(cell.y) * 19349663u, uint(cell.z) * 83492791u);
        float3 h = float3(hash01(key, 81), hash01(key, 82), hash01(key, 83));
        // It wanders without leaving its cell, some millimetres a second, and keeps off its sides by its disc's width.
        float3 p = (float3(cell) + 0.25 + 0.5 * h + 0.1 * sin(sky.seconds * (0.3 + 0.8 * h.yzx) + 2 * PI * h.zxy)) * side - eye;
        float along = dot(p, dir);
        // As far out of focus as it is, not as what lies behind it is.
        float wide = min(max(2 * pixel * along, box.mote.y * abs(1 - along * box.mote.z)), 0.15 * side);
        float off = length(p - dir * along) / wide;
        if (along > 0.02 && along < t1 && off < 1) {
            // Few are big. What one sends is spread over the disc it is drawn as.
            float size = box.mote.x * lerp(0.3, 1, h.x * h.x) / wide;
            float turning = 1 + 0.75 * sin(sky.seconds * (1.5 + 5 * h.y) + 2 * PI * h.z);
            sum += min(size * size, 1) * turning * smoothstep(1, 0.6, off) * sunInAir(p + eye);
        }
        float t = min(next.x, min(next.y, next.z));
        if (t >= t1) break;
        if (next.x == t) { cell.x += way.x; next.x += abs(slope.x) * side; }
        else if (next.y == t) { cell.y += way.y; next.y += abs(slope.y) * side; }
        else { cell.z += way.z; next.z += abs(slope.z) * side; }
    }
    return sum;
}
