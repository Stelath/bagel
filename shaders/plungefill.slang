// A plunging wave's ages as textures: for each cell of a slice across it how far the surface is, less than 0 in the water, and
// the mark of the water there, and how far it is along the surface from the lip's edge. Once, from the points of src/render/breaker.zig.
import shared;
import plunge;

StructuredBuffer<float4> points; // MARKERS an age: along, up, mark
[format("r32f")] WTexture3D<float> gap;
[format("r32f")] WTexture3D<float> label;
[format("r32f")] WTexture3D<float> hem;

/// Point `i` at `age`, which may lie between two.
float3 pointAt(float age, int i) {
    int round = i < 0 ? -1 : i >= int(MARKERS) ? 1 : 0;
    uint k = uint(i - round * int(MARKERS));
    uint row = uint(age);
    float3 p = lerp(points[row * MARKERS + k], points[min(row + 1, CELLS.z - 1) * MARKERS + k], age - float(row)).xyz;
    return p + 2 * PI * float(round) * float3(1, 0, 1);
}

/// Between the second and third of four points in a row, on the smooth curve through all (Catmull and Rom 1974).
float3 between(float3 p[4], float t) {
    return p[1] + 0.5 * t * (p[2] - p[0] + t * (2 * p[0] - 5 * p[1] + 4 * p[2] - p[3] + t * (3 * (p[1] - p[2]) + p[3] - p[0])));
}

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = uint3(id.x % CELLS.x, id.x / CELLS.x % CELLS.y, id.x / (CELLS.x * CELLS.y));
    float2 q = float2((float(c.x) + 0.5) / float(CELLS.x) * 2 * PI, lerp(LOW, TOP, (float(c.y) + 0.5) / float(CELLS.y)));
    float best = 1e9;
    int near = 0;
    float at = 0;
    uint above = 0;
    uint flown = clamp(c.z, FLIES.x, FLIES.x + (FLIES.y - FLIES.x) * FINER) - FLIES.x;
    float age = float(c.z - flown) + float(flown) / float(FINER);
    float3 a = pointAt(age, -1);
    [loop] for (int i = 0; i <= int(MARKERS); i++) {
        float3 b = pointAt(age, i);
        float2 ab = b.xy - a.xy;
        float t = saturate(dot(q - a.xy, ab) / max(dot(ab, ab), 1e-12));
        float2 off = q - a.xy - t * ab;
        if (dot(off, off) < best) {
            best = dot(off, off);
            near = i - 1;
            at = t;
        }
        // Water lies under an odd number of surfaces.
        if ((a.x <= q.x) != (b.x <= q.x) && a.y + (q.x - a.x) / ab.x * ab.y > q.y) above++;
        a = b;
    }
    // The surface is round between its points, or its facets would show in what it mirrors.
    float3 p[4] = { pointAt(age, near - 1), pointAt(age, near), pointAt(age, near + 1), pointAt(age, near + 2) };
    [unroll] for (int k = 0; k < 4; k++) {
        float2 here = between(p, at).xy - q;
        float2 along = (between(p, at + 0.01).xy - between(p, at - 0.01).xy) / 0.02;
        at = clamp(at - dot(here, along) / max(dot(along, along), 1e-12), 0, 1);
    }
    float3 on = between(p, at);
    gap.Store(c, length(on.xy - q) * ((above & 1) != 0 ? -1.0 : 1.0));
    if (flown % FINER != 0) return;
    uint3 cell = uint3(c.xy, c.z - flown + flown / FINER);
    label.Store(cell, on.z);
    // Along the surface to the water that goes first in the lip.
    float along = 0;
    float here = 0;
    float edge = 0;
    a = pointAt(age, 0);
    [loop] for (int j = 0; j < int(MARKERS); j++) {
        float3 b = pointAt(age, j + 1);
        float step = length(b.xy - a.xy);
        if (j == near) here = along + at * step;
        if (a.z <= THROWN_MARK && b.z > THROWN_MARK) edge = along + (THROWN_MARK - a.z) / (b.z - a.z) * step;
        along += step;
        a = b;
    }
    hem.Store(cell, abs(here - edge));
}
