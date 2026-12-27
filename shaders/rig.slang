// Moves the net that a person's mesh goes with (src/render/rigged.zig): by the shapes of the face, then by the joints. Out come
// the moves shaders/bend.slang bends the mesh by, one for each of the net's points, after them the two eyes', and then those of hairs.
import shared;

static const uint JOINTS = 64;
static const uint LEFT_EYE = 6;

struct Point {
    float3 rest;
    uint first; // of its deltas, which end where the next point's begin; of those past the net's last, the point a hair stands on
    uint2 beside; // points across it, 16 bits each: two one way and two the other
    uint bones;
    uint shares;
};
struct Delta {
    uint shape_x; // the shape, and a half
    uint yz;
};
struct Stance {
    Move joints[JOINTS];
    float4 shapes[18]; // four to each
    float4 eyes[2]; // the middle, then how far the white is from there
    uint4 count; // x the net's points, y those hairs stand on
};

ConstantBuffer<Stance> stance;
StructuredBuffer<Point> points;
StructuredBuffer<Delta> deltas;
RWStructuredBuffer<float4> shaped;
RWStructuredBuffer<Move> moves;

float4 nearer(float3 p) {
    return stance.eyes[distance(p, stance.eyes[0].xyz) < distance(p, stance.eyes[1].xyz) ? 0 : 1];
}

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_shape(uint3 id : SV_DispatchThreadID) {
    if (id.x >= stance.count.x) return;
    float3 rest = points[id.x].rest;
    uint end = points[id.x + 1].first;
    float4 eye = nearer(rest);
    float3 at = rest;
    float before = distance(rest, eye.xyz);
    float far = before;
    for (uint k = points[id.x].first; k < end; k++) {
        Delta d = deltas[k];
        uint shape = d.shape_x & 0xffff;
        float4 four = stance.shapes[shape >> 2];
        float much = four[shape & 3];
        if (much == 0) continue;
        float3 by = float3(f16tof32(d.shape_x >> 16), f16tof32(d.yz), f16tof32(d.yz >> 16));
        at += much * by;
        far += much * (distance(rest + by, eye.xyz) - before);
    }
    // A lid slides round the eye, where the straight way would go through it.
    // Nor does it ever go into the white.
    far = max(far, min(before, 1.10 * eye.w));
    float slides = 1 - smoothstep(1.15, 1.4, before / eye.w);
    float3 way = at - eye.xyz;
    // The cornea stands out under a shut one, and looks a little down there. The red lining stays under the skin.
    float2 off = way.xy + float2(0, 0.0015);
    far += 0.0015 * smoothstep(1.10, 1.18, before / eye.w) * smoothstep(0.002, 0.006, distance(at, rest)) * exp(-dot(off, off) / 5e-5);
    float now = max(length(way), 1e-4);
    shaped[id.x] = float4(at + way * ((far - now) / now * slides), 0);
}

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_move(uint3 id : SV_DispatchThreadID) {
    uint count = stance.count.x;
    bool hair = id.x >= count + 2;
    if (id.x >= count + 2 + stance.count.y) return;
    Move j;
    if (id.x >= count && !hair) {
        // By its rows: slangc cannot copy the whole from a uniform for WebGPU.
        Move eye = stance.joints[LEFT_EYE + id.x - count];
        j.x = eye.x;
        j.y = eye.y;
        j.z = eye.z;
        moves[id.x] = j;
        return;
    }
    uint which = hair ? points[id.x - 1].first : id.x;
    Point p = points[which];
    j.x = 0;
    j.y = 0;
    j.z = 0;
    for (int k = 0; k < 4; k++) {
        float share = float((p.shares >> (8 * k)) & 255) / 255;
        if (share == 0) continue;
        Move m = stance.joints[(p.bones >> (8 * k)) & 255];
        j.x += share * m.x;
        j.y += share * m.y;
        j.z += share * m.z;
    }
    // How the skin about it is drawn out and turned: two ways along it, and out of it, where it stays as thick as it was.
    uint l = p.beside.x & 0xffff, r = p.beside.x >> 16, d = p.beside.y & 0xffff, u = p.beside.y >> 16;
    float3 a = points[r].rest - points[l].rest, b = points[u].rest - points[d].rest;
    float3 a_now = shaped[r].xyz - shaped[l].xyz, b_now = shaped[u].xyz - shaped[d].xyz;
    float3 c = cross(a, b), c_now = cross(a_now, b_now);
    float3 now = shaped[which].xyz;
    float4 eye = nearer(p.rest);
    if (hair && distance(p.rest, eye.xyz) < 1.4 * eye.w) {
        // Lashes go round the eye with the lid's edge, whose skin folds in under it, and as it tips over they point down.
        a = normalize(p.rest - eye.xyz);
        a_now = normalize(now - eye.xyz);
        a_now += 0.35 * (a_now - a);
        c = cross(a, float3(1, 0, 0));
        c_now = cross(a_now, float3(1, 0, 0));
    }
    float area = dot(c, c);
    float3 x = float3(1, 0, 0), y = float3(0, 1, 0), z = float3(0, 0, 1);
    if (area > 1e-16) {
        if (hair) {
            // It turns with the skin and is not drawn out with it.
            a = normalize(a);
            a_now = normalize(a_now);
            c = normalize(c);
            c_now = normalize(c_now);
            b = cross(c, a);
            b_now = cross(c_now, a_now);
            area = 1;
        }
        // A lid that shuts is drawn smooth over the eye.
        float shut = hair ? 0 : smoothstep(0.0005, 0.003, distance(now, p.rest)) * (1 - smoothstep(1.5, 1.8, distance(p.rest, eye.xyz) / eye.w));
        c_now *= sqrt(area / max(dot(c_now, c_now), 1e-20)) * (1 - 0.9 * shut);
        // Points that lay folded on each other come far apart, as in a lid that shuts: their own places say so, and more here
        // would throw what lies between them out.
        a_now *= min(1, 2 * length(a) / max(length(a_now), 1e-9));
        b_now *= min(1, 2 * length(b) / max(length(b_now), 1e-9));
        float3 to_a = cross(b, c) / area, to_b = cross(c, a) / area, to_c = c / area;
        x = a_now.x * to_a + b_now.x * to_b + c_now.x * to_c;
        y = a_now.y * to_a + b_now.y * to_b + c_now.y * to_c;
        z = a_now.z * to_a + b_now.z * to_b + c_now.z * to_c;
    }
    float3 shift = now - float3(dot(x, p.rest), dot(y, p.rest), dot(z, p.rest));
    float4 to_x = float4(x, shift.x), to_y = float4(y, shift.y), to_z = float4(z, shift.z);
    Move o;
    o.x = j.x.x * to_x + j.x.y * to_y + j.x.z * to_z + float4(0, 0, 0, j.x.w);
    o.y = j.y.x * to_x + j.y.y * to_y + j.y.z * to_z + float4(0, 0, 0, j.y.w);
    o.z = j.z.x * to_x + j.z.y * to_y + j.z.z * to_z + float4(0, 0, 0, j.z.w);
    moves[id.x] = o;
}
