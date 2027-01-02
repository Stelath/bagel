import shared;

static const uint3 CELLS = uint3(512, 128, 128);
static const float LOW = -0.06;
static const float TOP = 1.22;
static const uint MARKERS = 256;
static const uint2 FLIES = uint2(56, 96);
static const uint FINER = 10;
static const uint SLICES = CELLS.z + (FLIES.y - FLIES.x) * (FINER - 1);
static const float TOUCH = 3.9;
static const float THROWN_MARK = 1.52;
static const float ROLLS = 0.04757;

struct Plunge {
    float4 at;
    float4 way;
    float4 goes;
};

float2 crestWay(Plunge w) { return float2(w.way.y, -w.way.x); }

float ahead(float y) {
    return 0.6 * sin(1.9 * y) + 0.45 * sin(4.7 * y + 2 * sin(1.3 * y)) + 0.2 * sin(11.3 * y + 3 * sin(2.9 * y));
}

float3 inWave(Plunge w, float3 p) {
    float2 to = p.xz - w.at.xz;
    return float3(dot(to, w.way.xy) / w.at.w + TOUCH, (p.y - w.at.y) / w.at.w, w.way.w - dot(to, crestWay(w)) * w.way.z + ahead(dot(p.xz, crestWay(w)) / w.at.w));
}

float3 wayInWave(Plunge w, float3 d) {
    return float3(dot(d.xz, w.way.xy) / w.at.w, d.y / w.at.w, -dot(d.xz, crestWay(w)) * w.way.z);
}

float stillAt(Plunge w, float mark, float age) { return w.at.w * (mark - ROLLS * (age - w.way.w)) + dot(w.at.xz, w.way.xy); }

bool takesOver(Plunge w, float3 p) {
    float3 q = inWave(w, p);
    return q.x > 0.3 && q.x < 2 * PI - 0.3 && q.z > 12;
}

float3 cellOf(float3 q) {
    return float3(q.x / (2 * PI), (q.y - LOW) / (TOP - LOW), (q.z + 0.5) / float(CELLS.z));
}
float3 sliceOf(float3 q) {
    float z = min(q.z, float(FLIES.x)) + float(FINER) * clamp(q.z - float(FLIES.x), 0, float(FLIES.y - FLIES.x)) + max(q.z - float(FLIES.y), 0);
    return float3(cellOf(q).xy, (z + 0.5) / float(SLICES));
}
