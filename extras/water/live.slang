static const float LIVE_WINDOW = 64;
static const float LIVE_DRAIN = 7;
static const float LIVE_DRY = 120;
static const float LIVE_THIN = 0.004;

float drawnDepth(float h, float about) {
    return h - 0.012 * (1 - smoothstep(0, LIVE_THIN, h)) - 0.04 * (1 - smoothstep(0, LIVE_THIN, max(h, about)));
}

float coveredBy(float h) {
    return smoothstep(LIVE_THIN, 2 * LIVE_THIN, h);
}

static const float LIVE_DEEPEST = 2.5;

struct LiveCell {
    float h;
    float qx;
    float qz;
    float foam;
    float film;
    float damp;
    float air;
    float curl;
    float2 way;
    float2 net_a;
    float2 net_b;
};

static const float NET_LASTS = 2.5;

float netShare(float t, float apart) {
    float since = frac(t / NET_LASTS);
    return smoothstep(0.17, 0.33, min(since, 1 - since) + 0.2 * (apart - 0.5));
}

static const float FROTH_LASTS = 4.5;
float frothShare(float t, float apart) {
    float since = frac(t / FROTH_LASTS);
    return smoothstep(0.1, 0.4, min(since, 1 - since) + 0.1 * (apart - 0.5));
}

float4 foamDisplacement(float4 wet, float4 across, float4 along, float2 offset, float spacing) {
    return wet + (offset.x * across + offset.y * along) / spacing;
}

float3 rollTurn(float2 heights, float2 way, float y, float rise, float thins, float3 churn) {
    float speed = sqrt(9.81 * heights.y) * saturate(heights.x / max(0.3 * heights.y, 1e-5));
    float shear = 2 * y - 1;
    return speed * (float3(shear * way.x, shear * rise + y * y * thins, shear * way.y) + churn);
}

struct Fleck {
    float2 at;
    float life;
    float age;
};

float2 fleckLayers(float age) {
    float risen = smoothstep(0, 0.25, age);
    return float2(1 - risen, risen * (1 + 4 * exp(-max(age, 0) / 2)));
}

struct Clump {
    float3 at;
    float age;
    float3 velocity;
    float size;
};

static const float SPRAY_LASTS = 1.4;

struct Live {
    float2 corner;
    float cell;
    float step;
    int2 shift;
    uint fresh;
    float on;
    float4 map;
    float4 shore;
    float level;
    uint pours;
    float tide;
    uint posts;
    uint lively;
    uint side;
    float2 wind;
    uint foam_side;
    uint flecks;
    uint clumps;
    uint cells;
    float4 pour[32];
    float4 post[32];
};

uint foamSteps(Live live) { return max(live.side / 256, 2); }

uint liveAt(int2 c, uint side) {
    return uint(c.y) * side + uint(c.x);
}

static const float LIVE_THROW = 0.5;
float throwLasts(Live live) {
    return live.lively == 2 ? clamp(sqrt(2 * 1.6 * live.shore.z / 9.81), 0.2, 2 * LIVE_THROW) : LIVE_THROW;
}

static const float LIVE_POST = 1000;

float liveShare(Live live, float2 xz) {
    float2 q = xz - live.corner;
    float side = min(min(q.x, q.y), LIVE_WINDOW - max(q.x, q.y));
    return live.on * smoothstep(1, 3.5, side);
}

static const float LIVE_LEAN = 0.2;

float2 liveLean(float2 flow, float deep, float cell) {
    float2 shift = LIVE_LEAN * smoothstep(0.03, 0.15, deep) * flow;
    float limit = 0.34 * cell;
    return shift * (limit * rsqrt(limit * limit + dot(shift, shift)));
}

float2 liveUv(Live live, float2 xz) {
    return (xz - live.corner) / LIVE_WINDOW;
}
