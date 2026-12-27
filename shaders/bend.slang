// Bends baked meshes as the game runs (src/render/bend.zig): writes a mesh's vertices into the geometry stream, where all passes
// read them, each moved by the four moves it goes with. Next to each it leaves the way back to where it was in the frame
// before, for the motion vectors (`wayBack`), and how much larger the surface about it has become (`drawnOut`).
import shared;

struct Bent {
    uint first; // of the mesh, in the stream's vertices
    uint count;
    uint fresh; // 1 where the stream does not hold the last frame's yet
    uint pad;
};
struct Follow {
    uint at; // two moves' numbers, 16 bits each
    uint at_more;
    uint share; // of each move, 8 bits
};

ConstantBuffer<Bent> bent;
StructuredBuffer<Vertex> rest;
StructuredBuffer<Follow> follows;
StructuredBuffer<Move> moves;
RWStructuredBuffer<Vertex> vertices;

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= bent.count) return;
    Vertex v = rest[id.x];
    Follow f = follows[id.x];
    uint at[4] = { f.at & 0xffff, f.at >> 16, f.at_more & 0xffff, f.at_more >> 16 };
    float4 x = 0, y = 0, z = 0;
    for (int k = 0; k < 4; k++) {
        float share = float((f.share >> (8 * k)) & 255) / 255;
        if (share == 0) continue;
        Move m = moves[at[k]];
        x += share * m.x;
        y += share * m.y;
        z += share * m.z;
    }
    float4 p = float4(v.position, 1);
    v.position = float3(dot(x, p), dot(y, p), dot(z, p));
    // As its faces turn: what is drawn out one way leans the other.
    float3 n = v.normal;
    n = float3(dot(cross(y.xyz, z.xyz), n), dot(cross(z.xyz, x.xyz), n), dot(cross(x.xyz, y.xyz), n));
    float area = sqrt(max(dot(n, n), 1e-12));
    // Skin that lies flatter than at rest is a lid that shuts (rig.slang): its fold is drawn open, wherever it went.
    float thick = dot(float3(dot(x.xyz, v.normal), dot(y.xyz, v.normal), dot(z.xyz, v.normal)), n) / area;
    float much = lerp(log2(area), max(log2(area), 0.7), smoothstep(0.6, 0.3, thick));
    v.normal = n / area;
    float3 back = bent.fresh != 0 ? float3(0) : vertices[bent.first + id.x].position - v.position;
    v.pivot.z = asfloat(f32tof16(back.x) | f32tof16(back.y) << 16);
    v.pivot.w = asfloat(f32tof16(back.z) | f32tof16(much) << 16);
    vertices[bent.first + id.x] = v;
}
