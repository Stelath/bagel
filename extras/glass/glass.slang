import shared;
import sky;
import shadow;
import lighting;
import shading;
import waterlight;

struct Piece {
    float4 place;
    float4 rotation;
    float4 colour;
    float4 body;
    float4 wear;
    float4 wipe;
    float4 open;
};

ConstantBuffer<View> view;
ConstantBuffer<Piece> piece;
Texture2D<float4> scene;
Texture2D<float> depth;
Texture2D<float4> film;

struct VsIn {
    float3 position : POSITION;
    float3 normal : NORMAL;
    float3 map : MAP;
};

struct VsOut {
    float4 position : SV_Position;
    float3 world : POSITION;
    float3 normal : NORMAL;
    float3 own : OWN;
    float2 map : MAP;
};

[shader("vertex")]
VsOut vs_main(VsIn v) {
    VsOut o;
    o.world = piece.place.xyz + rotate(piece.rotation, v.position) * piece.place.w;
    o.position = mul(view.view_proj, float4(o.world, 1));
    o.normal = rotate(piece.rotation, v.normal);
    o.own = v.position * piece.place.w;
    o.map = v.map.xy;
    return o;
}

static const uint BLUR = 12;

float3 behind(float2 at, float radius, float surface, float angle) {
    if (radius < 0.75) return scene.SampleLevel(sky_sampler, at / view.size, 0).rgb;
    float3 sum = 0;
    float count = 0;
    for (uint i = 0; i < BLUR; i++) {
        float turn = angle + i * 2.399963;
        float2 p = clamp(at + radius * sqrt((i + 0.5) / BLUR) * float2(cos(turn), sin(turn)), 0.5, view.size - 0.5);
        if (depth.Load(int3(int2(p), 0)) > surface) continue;
        sum += scene.SampleLevel(sky_sampler, p / view.size, 0).rgb;
        count++;
    }
    return count > 0 ? sum / count : scene.SampleLevel(sky_sampler, at / view.size, 0).rgb;
}

static const float SCRATCH_CELL = 0.012;
static const uint SCRATCHES = 8;

/// How much of a pixel scratches cover, and how much they throw towards the eye of a light straight behind them.
/// A scratch keeps the share of a ray's way that runs along itself (Marschner et al., "Light Scattering from Human Hair Fibers", 2003).
float2 scratched(float3 p, float3 n, float3 past, float pixel) {
    float2 sum = 0;
    int3 base = int3(floor(p / SCRATCH_CELL - 0.5));
    for (uint i = 0; i < 8 * SCRATCHES; i++) {
        int3 cell = base + int3(i & 1, i >> 1 & 1, i >> 2 & 1);
        uint2 key = uint2(cell.xy) + uint(cell.z) * uint2(7919, 104729);
        uint own = 16 * (i >> 3);
        if (hash01(key, own) > piece.wear.x) continue;
        float3 off = p - (float3(cell) + float3(hash01(key, own + 1), hash01(key, own + 2), hash01(key, own + 3))) * SCRATCH_CELL;
        float away = dot(off, n) / SCRATCH_CELL;
        if (abs(away) > 0.25) continue;
        float3 way = float3(hash01(key, own + 4), hash01(key, own + 5), hash01(key, own + 6)) * 2 - 1;
        if (hash01(key, own + 7) < piece.wear.y) way = piece.wipe.xyz + 0.12 * way;
        way = normalize(way - n * dot(way, n));
        off -= n * dot(off, n);
        float long = dot(off, way), half = SCRATCH_CELL * (0.10 + 0.32 * hash01(key, own + 8));
        if (abs(long) > half) continue;
        float3 side = cross(n, way);
        float bow = 20 * (hash01(key, own + 9) * 2 - 1);
        float across = (dot(off, side) - bow * long * long) / pixel;
        float deep = hash01(key, own + 10);
        float cover = lerp(1.2e-6, 1.1e-5, deep * deep * deep) / pixel * exp(-across * across) * (1 - long * long / (half * half));
        float along = dot(past, normalize(way + 2 * bow * long * side)) / 0.014;
        sum += cover * float2(1, exp(-along * along));
    }
    return sum;
}

float3 worn(float3 light, VsOut input, float3 n, float3 v, float nv) {
    float4 back = piece.rotation * float4(-1, -1, -1, 1);
    float3 p = input.world, past = v + sky.sun_direction.xyz;
    float pixel = 0.5 * length(view.eye.xyz - p) / view.proj_px;
    float4 print = film.Sample(sky_sampler, input.map);
    float2 cut = piece.wear.x > 0 ? scratched(input.own, rotate(back, n), rotate(back, past), pixel) / max(nv, 0.3) : 0;
    uint cascade;
    float3 sun = sky.sun_illuminance.rgb * sunVisibility(p, n, cascade) + sky.top_illuminance * piece.open.yzw;
    float3 about = (skyIrradiance(n) + skyIrradiance(-n)) * (0.5 / PI);
    float from = dot(past, past);
    float lobe = 1 / (from + 0.01);
    float wiped = dot(past, rotate(piece.rotation, piece.wipe.xyz)) / 0.045;
    float veil = piece.wear.z * (1 + 6 * print.a);
    float cover = saturate(cut.x + piece.wear.z + print.a);
    float sent = 0.6 * cut.y * lobe + veil * (0.02 / (from + 0.0008) + piece.wear.y * 0.1 * exp(-wiped * wiped) / (from + 0.03));
    return light * (1 - cover) + cover * about + sent * sun + piece.wear.w * print.rgb;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    float2 pixel = input.position.xy;
    float surface = input.position.z;
    if (depth.Load(int3(int2(pixel), 0)) > surface) discard;
    float3 p = input.world;
    float3 v = normalize(view.eye.xyz - p);
    float3 n = normalize(input.normal);
    if (dot(n, v) < 0) n = normalize(n - 1.02 * dot(n, v) * v);
    float nv = max(dot(n, v), 1e-3);
    float roughness = max(piece.colour.w, MIN_ROUGHNESS);
    float ior = piece.body.y;
    float f0 = (ior - 1) * (ior - 1) / ((ior + 1) * (ior + 1));
    float jitter = gradientNoise(pixel + 5.588238 * float(view.frame & 63));

    float3 bent = refract(-v, n, 1 / ior);
    float inside = max(-dot(bent, n), 0.2);
    bool round = piece.body.z > 0;
    float through_length = round ? piece.body.x * inside : piece.body.x / inside;
    float3 leaves = p + bent * through_length;
    float2 at = toPixel(view, mul(view.view_proj, float4(leaves, 1)));
    if (any(at < 0) || any(at >= view.size) || depth.Load(int3(int2(at), 0)) > surface) at = pixel;
    float far = view.near / max(depth.Load(int3(int2(at), 0)), 1e-6);
    float gap = 1 - saturate(view.near / surface / far);
    float3 through = behind(at, 0.35 * roughness * roughness * gap * view.proj_px * (piece.colour.w > 0 ? 1 : 0), surface, 2 * PI * jitter);
    if (round) {
        float3 out_way = 2 * dot(bent, -v) * bent + v;
        float3 met;
        float known;
        trace(view, scene, depth, leaves, out_way, jitter, met, known);
        through = lerp(skyBehind(out_way) * skyKept(p), met, known);
    }
    through *= pow(max(piece.colour.rgb, 1e-3), through_length / max(piece.body.x, 1e-6));

    float3 r = reflect(-v, n);
    float3 mirrored;
    float fade;
    trace(view, scene, depth, p + n * 0.002, r, jitter, mirrored, fade);
    float3 sky_there = skyBehind(r);
    float3 open = min(sky_there, 40 * skyIrradiance(float3(0, 1, 0))) * skyKept(p) * piece.open.x;
    mirrored = lerp(open, mirrored, fade * saturate(1 - 2 * roughness));
    float f = f0 + (1 - f0) * pow(1 - nv, 5);
    f = 2 * f / (1 + f);

    float3 l = sky.sun_direction.xyz;
    float nl = dot(n, l);
    float3 shine = 0;
    if (nl > 0) {
        uint cascade;
        float seen = sunVisibility(p, n, cascade);
        float3 h = normalize(v + l);
        float alpha = roughness * roughness;
        shine = distributionGGX(saturate(dot(n, h)), alpha) * visibilitySmithGGX(nv, nl, alpha) * fresnelSchlick(saturate(dot(v, h)), f0) * nl * seen * sky.sun_illuminance.rgb;
    }
    if (any(piece.wear > 0)) through = worn(through, input, n, v, nv);
    float4 air = airTo(p);
    return float4(through * (1 - f) + seenThrough(float4(air.rgb * f, air.a), f * mirrored + shine), 1);
}
