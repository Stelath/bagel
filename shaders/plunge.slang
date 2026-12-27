// A plunging wave that breaks along its crest (src/render/plunge.zig): where a place in the world is in it. No globals.
import shared;

/// Cells along, up and by age of the textures that hold it, how far up they start and end, and the points of its surface at one
/// age, in the wave's own units. Mirrored in src/render/plunge.zig.
static const uint3 CELLS = uint3(512, 128, 128);
static const float LOW = -0.06;
static const float TOP = 1.22;
static const uint MARKERS = 256;
/// Slices of the shape for each age: from one age to the next the lip goes on by more than it is thick.
static const uint FINER = 4;
/// Where along its lip comes down, and the mark of the water there.
static const float TOUCH = 3.9;
static const float THROWN_MARK = 1.52;

/// Mirrored by `Uniform` in src/render/plunge.zig.
struct Plunge {
    float4 at; // where the lip comes down now: x, the still level, z; w metres to a unit, 0 for no wave
    float4 way; // xy the way it rolls along x and z, z ages a metre along its crest to where it has broken, w the age at `at`
};

/// The way along its crest to where it has yet to break, along x and z.
float2 crestWay(Plunge w) { return float2(w.way.y, -w.way.x); }

/// `p` in the wave: units along and up, and its age there.
float3 inWave(Plunge w, float3 p) {
    float2 to = p.xz - w.at.xz;
    return float3(dot(to, w.way.xy) / w.at.w + TOUCH, (p.y - w.at.y) / w.at.w, w.way.w - dot(to, crestWay(w)) * w.way.z);
}

/// The same of a way, a metre of it.
float3 wayInWave(Plunge w, float3 d) {
    return float3(dot(d.xz, w.way.xy) / w.at.w, d.y / w.at.w, -dot(d.xz, crestWay(w)) * w.way.z);
}

/// Whether the wave stands at `p`, a place on the still sea, in its stead.
bool takesOver(Plunge w, float3 p) {
    float3 q = inWave(w, p);
    return q.x > 0.3 && q.x < 2 * PI - 0.3 && q.z > 12;
}

/// Where `q` is in a texture with `finer` slices for each age.
float3 cellOf(float3 q, uint finer) {
    return float3(q.x / (2 * PI), (q.y - LOW) / (TOP - LOW), (q.z * float(finer) + 0.5) / float(CELLS.z * finer));
}
