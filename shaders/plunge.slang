// A plunging wave that breaks along its crest (src/render/plunge.zig): where a place in the world is in it. No globals.
import shared;

/// Cells along, up and by age of the textures that hold it, how far up they start and end, and the points of its surface at one
/// age, in the wave's own units. Mirrored in src/render/plunge.zig.
static const uint3 CELLS = uint3(512, 128, 128);
/// And of the two that hold what its inside glows with, and how much water lies about it.
static const uint3 GLOWS = uint3(256, 64, 128);
static const float LOW = -0.06;
static const float TOP = 1.22;
static const uint MARKERS = 256;
/// The ages between which its lip flies, by more than it is thick from each to the next, and the slices of the shape for each of
/// those; before and after there is one.
static const uint2 FLIES = uint2(56, 96);
static const uint FINER = 10;
static const uint SLICES = CELLS.z + (FLIES.y - FLIES.x) * (FINER - 1);
/// Where along its lip comes down, and the mark of the water there.
static const float TOUCH = 3.9;
static const float THROWN_MARK = 1.52;
/// Units that the wave in the table rolls on from one age to the next.
static const float ROLLS = 0.04757;

/// Mirrored by `Uniform` in src/render/plunge.zig.
struct Plunge {
    float4 at; // where the lip comes down now: x, the still level, z; w metres to a unit, 0 for no wave
    float4 way; // xy the way it rolls along x and z, z ages a metre along its crest to where it has broken, w the age at `at`
    float4 goes; // xy metres it has gone since last frame, along x and z; z the mark of the water where old foam begins, 0 for none
};

/// The way along its crest to where it has yet to break, along x and z.
float2 crestWay(Plunge w) { return float2(w.way.y, -w.way.x); }

/// By how many ages the wave is ahead at `y` units along its crest: no crest is as high all along. Its wall hardly changes from
/// one age to the next, its lip falls, so that hangs uneven.
float ahead(float y) {
    return 0.6 * sin(1.9 * y) + 0.45 * sin(4.7 * y + 2 * sin(1.3 * y)) + 0.2 * sin(11.3 * y + 3 * sin(2.9 * y));
}

/// `p` in the wave: units along and up, and its age there.
float3 inWave(Plunge w, float3 p) {
    float2 to = p.xz - w.at.xz;
    return float3(dot(to, w.way.xy) / w.at.w + TOUCH, (p.y - w.at.y) / w.at.w, w.way.w - dot(to, crestWay(w)) * w.way.z + ahead(dot(p.xz, crestWay(w)) / w.at.w));
}

/// And back: where `q` in the wave is in the world.
float3 fromWave(Plunge w, float3 q) {
    float2 crest = crestWay(w);
    float along = 0;
    [unroll] for (uint i = 0; i < 8; i++) along = (w.way.w - q.z + ahead((dot(w.at.xz, crest) + along) / w.at.w)) / w.way.z;
    float2 to = (q.x - TOUCH) * w.at.w * w.way.xy + along * crest;
    return float3(w.at.x + to.x, w.at.y + q.y * w.at.w, w.at.z + to.y);
}

/// The same of a way, a metre of it.
float3 wayInWave(Plunge w, float3 d) {
    return float3(dot(d.xz, w.way.xy) / w.at.w, d.y / w.at.w, -dot(d.xz, crestWay(w)) * w.way.z);
}

/// Where in the world the water of `mark`, seen where it is `age`, lay in still water: metres along the way the wave rolls. As it need not
/// roll as fast as the one in the table does, this is what goes with the water, and the mark is where in the wave it is.
float stillAt(Plunge w, float mark, float age) { return w.at.w * (mark - ROLLS * (age - w.way.w)) + dot(w.at.xz, w.way.xy); }

/// How high it stands, in its own units, how far its lip falls, what an age is of the time that a unit gives it, and of its own (`crestAge`).
static const float STANDS_HIGH = 0.906;
static const float FALLS_BY = 0.66;
static const float APART = 0.05;
static const float AN_AGE = APART / sqrt(STANDS_HIGH);

/// How far `q` in the wave is, in metres across and up, from where the lip comes down and throws spray up.
float2 fromLanding(Plunge w, float3 q) { return w.at.w * (q.xy - float2(TOUCH - 0.03, 0.05)); }
/// Units round there that hold it and its mist.
static const float SPRAYED = 0.333;

/// Whether the wave stands at `p`, a place on the still sea, in its stead.
bool takesOver(Plunge w, float3 p) {
    float3 q = inWave(w, p);
    return q.x > 0.3 && q.x < 2 * PI - 0.3 && q.z > 12;
}

/// Units along the wave between which its lip flies when it is thinner than the cells of the textures are wide: there they lie twice as
/// close, or its edge would come and go with them, and further apart in the level water past it.
static const float2 CLOSER = float2(2.85, 4.05);
static const float2 CLOSER_AT = float2(CLOSER.x / (2 * PI), CLOSER.x / (2 * PI) + (CLOSER.y - CLOSER.x) / PI);
/// Where along the textures, 0 to 1, `x` units along the wave are, and which are at `u`.
float cellAcross(float x) {
    if (x < CLOSER.x) return x / (2 * PI);
    return x < CLOSER.y ? CLOSER_AT.x + (x - CLOSER.x) / PI : lerp(CLOSER_AT.y, 1, (x - CLOSER.y) / (2 * PI - CLOSER.y));
}
float unitsAcross(float u) {
    if (u < CLOSER_AT.x) return u * 2 * PI;
    return u < CLOSER_AT.y ? CLOSER.x + (u - CLOSER_AT.x) * PI : lerp(CLOSER.y, 2 * PI, (u - CLOSER_AT.y) / (1 - CLOSER_AT.y));
}

/// Where in the wave cell `i` of `GLOWS` is, which is the one at `c`.
float3 glowAt(uint i, out uint3 c) {
    c = uint3(i % GLOWS.x, i / GLOWS.x % GLOWS.y, i / (GLOWS.x * GLOWS.y));
    float3 at = (float3(c) + 0.5) / float3(GLOWS);
    return float3(unitsAcross(at.x), lerp(LOW, TOP, at.y), at.z * float(CELLS.z) - 0.5);
}

/// Where `q` is in the texture of the marks, and in that of the shape.
float3 cellOf(float3 q) {
    return float3(cellAcross(q.x), (q.y - LOW) / (TOP - LOW), (q.z + 0.5) / float(CELLS.z));
}
float3 sliceOf(float3 q) {
    float z = min(q.z, float(FLIES.x)) + float(FINER) * clamp(q.z - float(FLIES.x), 0, float(FLIES.y - FLIES.x)) + max(q.z - float(FLIES.y), 0);
    return float3(cellOf(q).xy, (z + 0.5) / float(SLICES));
}
