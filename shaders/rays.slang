// What hardware rays meet indoors (src/render/rays.zig), for shaders/gi.slang's RAYS: triangles of the geometry stream, with
// their materials' base colour. The caller binds it all, as `IRayWorld` says.
import shared;

interface IRayWorld {
    RaytracingAccelerationStructure scene();
    /// Three a triangle, into the vertices.
    uint index(uint i);
    uint material(uint triangle);
    /// A mesh's first triangle, and its first of those with holes.
    uint2 start(uint mesh);
    Vertex vertex(uint i);
    Material materialOf(uint i);
    /// The base colour texel at `uv`, alpha in w, of level `level`.
    float4 colour(Material m, float2 uv, float level);
};

struct RayHit {
    float t; // negative where the ray met nothing
    float3 n; // the triangle's, unit, towards where the ray came from
    float3 albedo;
};

/// Mip levels up from the finest, for light that has spread over half the room: any texel of it would do.
static const float SPREAD_LEVEL = 5;

uint triangleOf<W : IRayWorld>(W w, uint mesh, uint geometry, uint primitive) {
    return w.start(mesh)[geometry] + primitive;
}

float2 uvOf<W : IRayWorld>(W w, uint triangle, float2 at) {
    Vertex a = w.vertex(w.index(3 * triangle)), b = w.vertex(w.index(3 * triangle + 1)), c = w.vertex(w.index(3 * triangle + 2));
    return float2(a.u, a.v) * (1 - at.x - at.y) + float2(b.u, b.v) * at.x + float2(c.u, c.v) * at.y;
}

/// Whether a triangle with holes is there at `at`.
bool solid<W : IRayWorld>(W w, uint triangle, float2 at) {
    Material m = w.materialOf(w.material(triangle));
    return w.colour(m, uvOf(w, triangle, at), 1).a >= m.alpha_cutoff;
}

RayDesc rayFrom(float3 from, float3 d, float far) {
    RayDesc ray;
    ray.Origin = from;
    ray.Direction = d;
    ray.TMin = 0;
    ray.TMax = far;
    return ray;
}

/// Whether anything stands within `far` of `from` along unit `d`.
bool blocked<W : IRayWorld>(W w, float3 from, float3 d, float far) {
    RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH> q;
    q.TraceRayInline(w.scene(), 0, 0xff, rayFrom(from, d, far));
    while (q.Proceed()) {
        if (solid(w, triangleOf(w, q.CandidateInstanceID(), q.CandidateGeometryIndex(), q.CandidatePrimitiveIndex()), q.CandidateTriangleBarycentrics()))
            q.CommitNonOpaqueTriangleHit();
    }
    return q.CommittedStatus() == COMMITTED_TRIANGLE_HIT;
}

RayHit nearest<W : IRayWorld>(W w, float3 from, float3 d, float far) {
    RayQuery<RAY_FLAG_NONE> q;
    q.TraceRayInline(w.scene(), 0, 0xff, rayFrom(from, d, far));
    while (q.Proceed()) {
        if (solid(w, triangleOf(w, q.CandidateInstanceID(), q.CandidateGeometryIndex(), q.CandidatePrimitiveIndex()), q.CandidateTriangleBarycentrics()))
            q.CommitNonOpaqueTriangleHit();
    }
    RayHit hit;
    hit.t = -1;
    hit.n = 0;
    hit.albedo = 0;
    if (q.CommittedStatus() != COMMITTED_TRIANGLE_HIT) return hit;
    hit.t = q.CommittedRayT();
    uint triangle = triangleOf(w, q.CommittedInstanceID(), q.CommittedGeometryIndex(), q.CommittedPrimitiveIndex());
    float3 a = w.vertex(w.index(3 * triangle)).position;
    float3 across = cross(w.vertex(w.index(3 * triangle + 1)).position - a, w.vertex(w.index(3 * triangle + 2)).position - a);
    float3 n = normalize(mul((float3x3)q.CommittedObjectToWorld3x4(), across));
    hit.n = dot(n, d) > 0 ? -n : n;
    Material m = w.materialOf(w.material(triangle));
    float3 base = w.colour(m, uvOf(w, triangle, q.CommittedTriangleBarycentrics()), SPREAD_LEVEL).rgb;
    // Metal sends on its colour too, only not every way alike.
    hit.albedo = base;
    return hit;
}
