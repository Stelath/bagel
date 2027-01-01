import shared;

static const uint3 FLOW_SIZE = uint3(128, 64, 128);
static const float FLOW_CELL = 0.125;
static const float AIR = 1.29;

struct Flow {
    float4 corner;
    float4 was;
    float4 wind;
    float4 colour;
    float2 scene;
    float seconds;
    uint fresh;
    uint solids;
    uint known;
    uint moved;
    uint pad;
    float4 carried;
};

static const uint FLOW_WORDS = 6;
static const float GIVE_HOLD = 1e-9;
static const float GIVE_PUSH = 4e-9;
static const float GIVE_FACE = 1e-8;

uint3 flowCell(uint i) { return uint3(i & 127, i >> 7 & 63, i >> 13); }
uint flowAt(uint3 c) { return c.x | c.y << 7 | c.z << 13; }
float3 flowUv(Flow f, float3 p) { return (p - f.corner.xyz) / (FLOW_CELL * float3(FLOW_SIZE)); }
bool inFlow(float3 uv) { return all(uv > 0.004) && all(uv < 0.996); }

struct Lit {
    float deep;
    float seen;
    float open;
    float among;
};

Lit litOf(float4 v) {
    Lit l;
    l.deep = v.x;
    l.seen = v.y;
    l.open = v.z;
    l.among = v.w;
    return l;
}

float scattered(Lit l, float phase, float loses = 0.8) {
    return l.seen * (phase * exp(-l.deep) + 0.42 * (1 - exp(-0.35 * l.among)) / (1 + loses * l.deep));
}

float goneOver(float wide, float3 uv, float least = 0) {
    float3 rim = 10 * min(uv, 1 - uv);
    return smoothstep(0.28, 0.6, wide / FLOW_CELL) * max(least, saturate(min(rim.x, min(rim.y, rim.z))));
}

static const uint3 FROST_SIZE = uint3(320, 180, 48);
static const float FROST_REACH = 14;
float asAir(float ahead) { return 1 - smoothstep(0.9, 2.2, ahead); }
