import shared;
import sky;
import shadow;
import lighting;
import shading;
import live;
import drops;

ConstantBuffer<View> view;
StructuredBuffer<Clump> clumps;
Texture2D<float> depth;

static const float GRID = 11;
static const float FINE = 0.0006;
static const float COARSE = 0.0042;

struct Point {
    float4 position : SV_Position;
    float2 uv : UV;
    nointerpolation float4 colour : COLOUR;
    nointerpolation float4 size : SIZE;
    nointerpolation uint seed : SEED;
};

float metresTo(float d) {
    return view.near / max(d, 1e-7);
}

[shader("vertex")]
Point vs_main(uint vid : SV_VertexID) {
    Point o;
    o.position = float4(0, 0, -1, 1);
    o.uv = 0;
    o.colour = 0;
    o.size = 1;
    o.seed = 0;
    Clump c = clumps[vid / 3];
    if (c.age <= 0) return o;
    float3 away = c.at - view.eye.xyz;
    float z = dot(away, normalize(view.ray_z.xyz));
    if (z < 0.3) return o;
    float wide = c.size + 0.35 * c.age;
    float3 to_eye = -normalize(away);
    float3 lean = float3(0, 1.5, 0) + 0.5 * c.velocity;
    float3 axis = normalize(lean - to_eye * dot(lean, to_eye) + float3(0, 1e-4, 0));
    float3 side = cross(axis, to_eye);
    static const float2 corners[3] = { float2(0, 2), float2(-1.7320508, -1), float2(1.7320508, -1) };
    float2 corner = corners[vid % 3];
    float tall = 1 + 0.45 * length(c.velocity);
    o.uv = corner;
    o.position = projectRelative(view, away + wide * (side * corner.x + axis * (corner.y * tall)));
    if (vid % 3 == 0) o.colour = float4(seenThrough(airTo(c.at), waterLight(view.eye.xyz, c.at, float3(0, 1, 0), sunAt(view.eye.xyz, c.at))), 0.035 * exp(-c.age / 0.25));
    o.size = float4(wide, wide * view.proj_px / z, z, smoothstep(0, 0.12, c.age) * saturate((SPRAY_LASTS - c.age) / 0.3) * smoothstep(0.3, 0.8, z));
    o.seed = (vid / 3) % 4096;
    return o;
}

[shader("fragment")]
float4 fs_main(Point input) : SV_Target {
    float e = dot(input.uv, input.uv);
    if (e >= 1) discard;
    float behind = metresTo(depth.Load(int3(int2(input.position.xy), 0))) - input.size.z;
    float share = input.size.w * saturate(behind / 0.08 + 0.5);
    if (share <= 0.002) discard;
    float bell = (1 - e) * (1 - e) * smoothstep(0.1, 0.55, valueNoise(input.uv * 1.7 + 50, 4096, input.seed));
    float2 at = (input.uv * 0.5 + 0.5) * GRID;
    int2 cell = int2(floor(at));
    float cells = GRID / (2 * input.size.x);
    float pixel = GRID / (2 * input.size.y);
    float held = saturate(1.6 * bell);
    float u = hashCell(cell, 4096, input.seed * 4);
    float r = (FINE + COARSE * u * u * u * u * u) * cells;
    float drawn = max(r, 0.6 * pixel);
    float2 middle = float2(cell) + 0.5 + 0.6 * (float2(hashCell(cell, 4096, input.seed * 4 + 1), hashCell(cell, 4096, input.seed * 4 + 2)) - 0.5);
    float there = hashCell(cell, 4096, input.seed * 4 + 3);
    float one = there < held ? saturate((drawn - length(at - middle)) / pixel + 0.5) * min(1, (r * r) / (drawn * drawn)) : 0;
    float all_of_it = held * PI * (FINE * FINE + FINE * COARSE / 3 + COARSE * COARSE / 11) * cells * cells;
    float a = lerp(one, min(all_of_it, 1), smoothstep(0.35, 0.8, pixel));
    float glint = lerp(0.55 + 2.2 * pow(frac(there * 97.3), 5), 0.9, smoothstep(0.35, 0.8, pixel));
    float fine = input.colour.a * bell;
    return float4(input.colour.rgb * glint, (a + fine * (1 - a)) * share);
}
