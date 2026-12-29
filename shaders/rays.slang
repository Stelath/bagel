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
    /// Texels along each side of its map, 1 without one.
    float texels(Material m);
    /// The terrain's mean colour.
    float3 ground();
};

/// In place of its first triangle with holes: the terrain, whose triangles have the way they face for a material.
static const uint TERRAIN_MESH = ~0u;

struct RayHit {
    float t; // negative where the ray met nothing
    float3 n; // the triangle's, unit, towards where the ray came from
    float3 albedo;
    float3 sent; // the light it gives off itself
    float3 through; // what it lets through for each part it reflects, 0 for what is solid
    bool fine; // a leaf or a blade
    bool within; // met from inside something solid
    // For what mirrors: the way it faces with its corners' own smoothed between them, its material or NO_MATERIAL, where on its
    // maps, and how much of them what the ray stands for covers.
    float3 round;
    uint material;
    float2 uv;
    float wide;
    float bend; // about how many radians it turns within that
};

static const uint NO_MATERIAL = ~0u;

/// A unit vector in 32 bits, and back.
uint packWay(float3 n) {
    uint2 v = uint2((packUnit(n) * 0.5 + 0.5) * 65535 + 0.5);
    return v.x | v.y << 16;
}

float3 unpackWay(uint v) {
    return unpackUnit(float2(v & 0xffff, v >> 16) / 65535 * 2 - 1);
}

/// Light in 32 bits, 9 a channel and an exponent they share, and back.
uint packLight(float3 c) {
    c = clamp(c, 0, 65000);
    float most = max(max(c.r, max(c.g, c.b)), 1.6e-5);
    float e = floor(log2(most * 1.002)) + 1;
    uint3 q = min(uint3(c * exp2(9 - e) + 0.5), 511);
    return q.r | q.g << 9 | q.b << 18 | uint(e + 15) << 27;
}

float3 unpackLight(uint v) {
    return float3(v & 511, v >> 9 & 511, v >> 18 & 511) * exp2(float(v >> 27) - 24);
}

uint triangleOf<W : IRayWorld>(W w, uint mesh, uint geometry, uint primitive) {
    return w.start(mesh)[geometry] + primitive;
}

float2 uvOf<W : IRayWorld>(W w, uint triangle, float2 at) {
    Vertex a = w.vertex(w.index(3 * triangle)), b = w.vertex(w.index(3 * triangle + 1)), c = w.vertex(w.index(3 * triangle + 2));
    return float2(a.u, a.v) * (1 - at.x - at.y) + float2(b.u, b.v) * at.x + float2(c.u, c.v) * at.y;
}

/// The texel of one of a kind's arrays at `uv` over a footprint of `wide` across them, 1 being all of the map; `none` without one.
float4 texelAt(uint texture, float4 none, Texture2DArray<float4> c0, Texture2DArray<float4> c1, Texture2DArray<float4> c2, Texture2DArray<float4> c3, SamplerState s, float2 uv, float wide) {
    return materialTexel(texture, none, c0, c1, c2, c3, s, uv, float2(wide, 0), float2(0, wide));
}

/// Whether a triangle with holes is there at `at`.
bool solid<W : IRayWorld>(W w, uint triangle, float2 at) {
    Material m = w.materialOf(w.material(triangle));
    return w.colour(m, uvOf(w, triangle, at), 1).a >= m.alpha_cutoff;
}

RayDesc rayFrom(float3 from, float3 d, float near, float far) {
    RayDesc ray;
    ray.Origin = from;
    ray.Direction = d;
    ray.TMin = near;
    ray.TMax = far;
    return ray;
}

/// Of what rays meet, what the wind leaves alone, but the ground (src/render/rays.zig).
static const uint STILL = 2;

/// Whether anything of `kinds` stands from `near` to `far` metres off `from` along unit `d`.
bool blocked<W : IRayWorld>(W w, float3 from, float3 d, float near, float far, uint kinds = 0xff) {
    RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH> q;
    q.TraceRayInline(w.scene(), RAY_FLAG_CULL_BACK_FACING_TRIANGLES, kinds, rayFrom(from, d, near, far));
    while (q.Proceed()) {
        if (solid(w, triangleOf(w, q.CandidateInstanceID(), q.CandidateGeometryIndex(), q.CandidatePrimitiveIndex()), q.CandidateTriangleBarycentrics()))
            q.CommitNonOpaqueTriangleHit();
    }
    return q.CommittedStatus() == COMMITTED_TRIANGLE_HIT;
}

/// `spread` is how wide what the ray stands for grows a metre: maps are read as coarse as that.
RayHit nearest<W : IRayWorld>(W w, float3 from, float3 d, float near, float far, float spread) {
    RayQuery<RAY_FLAG_NONE> q;
    q.TraceRayInline(w.scene(), RAY_FLAG_CULL_BACK_FACING_TRIANGLES, 0xff, rayFrom(from, d, near, far));
    while (q.Proceed()) {
        if (solid(w, triangleOf(w, q.CandidateInstanceID(), q.CandidateGeometryIndex(), q.CandidatePrimitiveIndex()), q.CandidateTriangleBarycentrics()))
            q.CommitNonOpaqueTriangleHit();
    }
    RayHit hit;
    hit.t = -1;
    hit.n = 0;
    hit.albedo = 0;
    hit.sent = 0;
    hit.through = 0;
    hit.fine = false;
    hit.within = false;
    hit.round = 0;
    hit.material = NO_MATERIAL;
    hit.uv = 0;
    hit.wide = 0;
    hit.bend = 0;
    if (q.CommittedStatus() != COMMITTED_TRIANGLE_HIT) return hit;
    hit.t = q.CommittedRayT();
    uint triangle = triangleOf(w, q.CommittedInstanceID(), q.CommittedGeometryIndex(), q.CommittedPrimitiveIndex());
    if (w.start(q.CommittedInstanceID()).y == TERRAIN_MESH) {
        // Met from above only: far off the ground is drawn coarser than it is here, and lies under it in places.
        hit.n = unpackWay(w.material(triangle));
        hit.round = hit.n;
        hit.albedo = w.ground();
        return hit;
    }
    Vertex a = w.vertex(w.index(3 * triangle)), b = w.vertex(w.index(3 * triangle + 1)), c = w.vertex(w.index(3 * triangle + 2));
    float3x3 turn = (float3x3)q.CommittedObjectToWorld3x4();
    float3 across = cross(mul(turn, b.position - a.position), mul(turn, c.position - a.position));
    float area = length(across);
    float3 n = across / max(area, 1e-20);
    hit.n = dot(n, d) > 0 ? -n : n;
    Material m = w.materialOf(w.material(triangle));
    float2 uv = float2(a.u, a.v), along = float2(b.u, b.v) - uv, up = float2(c.u, c.v) - uv, at = q.CommittedTriangleBarycentrics();
    hit.wide = spread * hit.t * sqrt(abs(along.x * up.y - along.y * up.x) / max(area, 1e-20));
    hit.uv = uv + at.x * along + at.y * up;
    hit.material = w.material(triangle);
    float3 faces = normalize(mul(turn, a.normal * (1 - at.x - at.y) + b.normal * at.x + c.normal * at.y));
    faces = dot(faces, hit.n) < 0 ? -faces : faces;
    hit.round = dot(faces, d) < 0 ? faces : hit.n;
    hit.bend = spread * hit.t * max(length(a.normal - b.normal), length(a.normal - c.normal)) / max(sqrt(area), 1e-6);
    float3 base = w.colour(m, hit.uv, log2(max(hit.wide * w.texels(m), 1))).rgb;
    // Metal sends on its colour too, only not every way alike.
    hit.albedo = base;
    if (m.glow.w == 0) hit.sent = m.glow.rgb;
    hit.fine = isLeaf(m);
    if (isLeaf(m)) hit.through = USUALLY_THROUGH * m.through;
    else if (m.two_sided == 2) hit.through = 1;
    else hit.within = m.two_sided == 0 && dot(mul(turn, a.normal + b.normal + c.normal), d) > 0;
    return hit;
}
