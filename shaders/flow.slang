// The air about the eye (src/render/flow.zig): a box of cells that blows, is dragged along by what flies through it, and
// carries what hangs in it. What its shaders share; no globals.
import shared;

static const uint3 FLOW_SIZE = uint3(128, 64, 128);
/// Metres.
static const float FLOW_CELL = 0.125;
/// Kilograms a cubic metre.
static const float AIR = 1.29;

/// Mirrored by `Flow` in src/render/flow.zig.
struct Flow {
    float4 corner; // world metres of the box's lowest, w one while there is anything in it
    float4 was; // likewise the last frame's
    float4 wind; // metres a second, w what of it hanging matter loses a second
    float4 colour; // rgb the share of light that hanging matter sends on, w the share of the sun's it sends forwards
    float2 scene; // pixels of the depth
    float seconds;
    uint fresh; // 1 to begin with the wind alone
    uint solids;
    uint known; // 1 when the last frame's depth is there
    uint moved; // 1 when the box is not where it was
    uint pad;
    float4 carried; // xyz metres the wind has gone so far
};

/// Words a cell that whatever flies or sprays lays down for the next frame's air: how much air it holds on to, in GIVE_HOLD
/// kilograms, that times its speed, in GIVE_PUSH kilogram metres a second along each axis, the face it shows the light, in
/// GIVE_FACE square metres, and as much that stays hanging there.
static const uint FLOW_WORDS = 6;
static const float GIVE_HOLD = 1e-9;
static const float GIVE_PUSH = 4e-9;
static const float GIVE_FACE = 1e-8;

uint3 flowCell(uint i) { return uint3(i & 127, i >> 7 & 63, i >> 13); }
uint flowAt(uint3 c) { return c.x | c.y << 7 | c.z << 13; }
float3 flowUv(Flow f, float3 p) { return (p - f.corner.xyz) / (FLOW_CELL * float3(FLOW_SIZE)); }
bool inFlow(float3 uv) { return all(uv > 0.004) && all(uv < 0.996); }

/// How light reaches a place in the air (shaders/flowlight.slang).
struct Lit {
    float deep; // how much lies between it and the sun, in optical depths
    float seen; // the share of the sun that things standing about leave it
    float open; // the share of the light from all about that comes through
    float among; // how much lies about it
};

Lit litOf(float4 v) {
    Lit l;
    l.deep = v.x;
    l.seen = v.y;
    l.open = v.z;
    l.among = v.w;
    return l;
}

/// The share a steradian of the sun's light that matter there sends on: once, by `phase`, and what has gone from one grain to
/// another many times, which comes out evenly and nearly all of it. A fit between the lone grain and the white of deep snow. The more they only bend
/// it, the less `loses` it on the way through.
float scattered(Lit l, float phase, float loses = 0.8) {
    return l.seen * (phase * exp(-l.deep) + 0.42 * (1 - exp(-0.35 * l.among)) / (1 + loses * l.deep));
}

/// The part of what a puff stands for, `wide` metres round at `uv` in the box, that has gone over to what hangs in the air,
/// whose cells can show it by then; `least` of it out of the box too.
float goneOver(float wide, float3 uv, float least = 0) {
    float3 rim = 10 * min(uv, 1 - uv);
    return smoothstep(0.28, 0.6, wide / FLOW_CELL) * max(least, saturate(min(rim.x, min(rim.y, rim.z))));
}

/// Slices of the view's own image of it, and how far they go.
static const uint3 FROST_SIZE = uint3(320, 180, 48);
static const float FROST_REACH = 14;
/// The part of a puff's matter that is drawn here, `ahead` metres off, and not as a puff of its own (shaders/graindraw.slang).
float asAir(float ahead) { return 1 - smoothstep(0.9, 2.2, ahead); }
