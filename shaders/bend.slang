import shared;

struct Bent {
    uint first;
    uint count;
    uint fresh;
    uint pad;
};
struct Follow {
    uint at;
    uint at_more;
    uint share;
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
    float3 n = v.normal;
    n = float3(dot(cross(y.xyz, z.xyz), n), dot(cross(z.xyz, x.xyz), n), dot(cross(x.xyz, y.xyz), n));
    float area = sqrt(max(dot(n, n), 1e-12));
    float thick = dot(float3(dot(x.xyz, v.normal), dot(y.xyz, v.normal), dot(z.xyz, v.normal)), n) / area;
    float much = lerp(log2(area), max(log2(area), 0.7), smoothstep(0.6, 0.3, thick));
    v.normal = n / area;
    float3 back = bent.fresh != 0 ? float3(0) : vertices[bent.first + id.x].position - v.position;
    v.joints.z = f32tof16(back.x) | f32tof16(back.y) << 16;
    v.joints.w = f32tof16(back.z) | f32tof16(much) << 16;
    vertices[bent.first + id.x] = v;
}
