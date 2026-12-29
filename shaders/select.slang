// Clustered LOD selection over the geometry stream, with culling, in two passes (Haar and Aaltonen 2015; Nanite).
// Pass one (cs_first, one thread per baked instance) keeps for pass two what fails last frame's depth pyramid, and
// sorts the rest by distance (`farClass`): near instances go to the walk list, far ones to the far entries, those
// in the band between to both. cs_walk then has WALK_LANES threads per entry of the walk list, one for each of
// an instance's `walkParts`, each walking its even share of the clusters, so a near instance's long walk is shared: each cluster its level of detail picks
// that passes the frustum, faces the eye and was not hidden either is appended to the pair list of its material's
// kind (see `listOf`). What last frame's pyramid hid, instances and clusters, is kept for pass two (cs_second),
// which runs once this frame's pass-one geometry, voxels and the terrain are drawn and built into a new pyramid,
// and draws what that one does not hide. So nothing visible is missed, whatever last frame saw. Far entries are
// sorted into voxel draws by shaders/far.slang after each pass.
// The CPU reference for what is drawn without occlusion is src/render/lod.zig; keep the two the same rule.
// Built again with WIND, for the camera's view under wind: instance spheres grow by the most their tops move, cluster
// spheres move with the wind at their centre and grow by its spread (`windSphere`), and the cones widen by the most it
// turns a normal. Levels of detail are chosen at rest. Voxels do not move.
import shared;

// cs_first binds the first eight, the other entry points all ten.
ConstantBuffer<View> view;
ConstantBuffer<Occlusion> occlusion; // last frame's pyramid in pass one, this frame's in pass two
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes; // the mesh of each instance, and whether it MOVES
StructuredBuffer<BakedMesh> meshes;
RWStructuredBuffer<Counts> counts;
StructuredBuffer<float> pyramid; // every level of `occlusion`'s, in turn
// `view.instance_total` words each: the instances pass one left for pass two; the far entries, pass one's then pass
// two's (instance, slot from SLOT_BIT). Then the pairs left for pass two, two words each (as `Pair`), at most four lists'
// worth. Then the walk list (instance, part from SLOT_BIT, dither above CLUSTER_MASK).
RWStructuredBuffer<uint> retest;
StructuredBuffer<Selectable> clusters;
RWStructuredBuffer<Pair> draws; // four lists of `view.stride` pairs

#ifdef WIND
/// Radians the wind may turn the normals of the instance being walked.
static float wind_tilt = 0;

/// The wind at instance `index`, of `mesh`: none for a mesh that does not move.
WindAt windOf(uint index, BakedMesh mesh) {
    WindAt a;
    a.s = 0;
    if (any(mesh.wind > 0) && view.wind.field.y > 0) a = windStood(view.wind, instances, index, mesh.wind.x);
    return a;
}

/// The sphere `cl.sphere` of `inst` under the wind `a`.
float4 movedSphere(WindAt a, BakedMesh mesh, Instance inst, Selectable cl, float3 world, float radius) {
    if (a.s <= 0) return float4(world, radius);
    float4 moved = windSphere(a, mesh.wind, world - inst.position, radius, world);
    // Of the branches' part only what its own can go. A larger tree's stand farther out, and so do a leaning one's, a fallen one's anywhere.
    uint own = cl.triangles >> 16;
    float lean = 2 * length(inst.rotation.xz);
    float share = lean > 0.3 ? 1 : min(((own & 0xff) / 255.0 + lean * (own >> 8) / 32.0) * max(inst.scale * inst.scale, 1), 1);
    moved.w -= a.s * a.bob * mesh.wind.z * BRANCH_MOST * (1 - share);
    return moved;
}

/// `radius` of `inst`'s sphere grown by the most its top moves under the wind.
float grownRadius(Instance inst, BakedMesh mesh, float radius) {
    float s = view.wind.field.y;
    return s > 0 ? radius + windReach(s, mesh.wind, (mesh.bounds.y + mesh.bounds.w) * inst.scale) : radius;
}
#endif

/// Whether the sphere (world space) lies wholly behind the depth `occlusion` holds: tested at the pyramid level
/// where its screen rectangle spans at most two by two texels.
bool hidden(float3 centre, float radius) {
    if (occlusion.valid == 0) return true;
    float4 clip = mul(occlusion.view_proj, float4(centre, 1));
    // Clip w is the distance along the view direction; the sphere spans w - radius to w + radius.
    float near_w = clip.w - radius;
    if (near_w <= occlusion.near) return false;
    float far_w = clip.w + radius;
    // A box around the sphere in view space, projected: its corners bound the sphere's outline.
    float2 r = radius * occlusion.scale;
    float2 lo = min((clip.xy - r) / near_w, (clip.xy - r) / far_w);
    float2 hi = max((clip.xy + r) / near_w, (clip.xy + r) / far_w);
    return behind(lo, hi, near_w);
}

/// Whether what covers `lo` to `hi` of the clip plane, nowhere nearer than `near_w`, lies behind the depth `occlusion` holds.
bool behind(float2 lo, float2 hi, float near_w) {
    // Pixels, y down, clamped to the screen; off it, nothing of this view can hide or show it.
    float2 a = max(float2(lo.x * 0.5 + 0.5, 0.5 - hi.y * 0.5) * occlusion.size, 0);
    float2 b = min(float2(hi.x * 0.5 + 0.5, 0.5 - lo.y * 0.5) * occlusion.size, occlusion.size - 1);
    if (a.x > b.x || a.y > b.y) return true;
    uint2 pa = uint2(a);
    uint2 pb = uint2(b);
    uint extent = max(pb.x - pa.x, pb.y - pa.y) + 1;
    // Three levels finer than 2x2: the rectangle spans some 16x16 texels at most, culling tighter while staying conservative.
    uint k = min(extent <= 16 ? 0 : firstbithigh(extent - 1) - 3, occlusion.levels - 1);
    uint4 l = occlusion.level[k];
    uint2 ta = pa >> (k + 1);
    uint2 tb = pb >> (k + 1);
    // Reversed depth: the sphere's nearest point is at near / near_w, and is hidden only when farther than every texel.
    float nearest_z = occlusion.near / near_w;
    for (uint y = ta.y; y <= tb.y; y++) {
        uint row = l.z + y * l.x;
        for (uint x = ta.x; x <= tb.x; x++) {
            if (nearest_z >= pyramid[row + x]) return false;
        }
    }
    return true;
}

#ifdef WIND
/// The most that a `standingWave` of these two beats reaches anywhere, along each axis.
float3 crest(float3 one, float3 other) {
    return tamed(sqrt(one * one + other * other));
}

/// The most metres that `farStir` moves any piece just now, at strength 1.
float farStirs(WindAt a, float gives, float3 like, uint kind) {
    float far = gives * like.y;
    uint seed = windHash(a.seed + kind);
    return far * shown(a, far) * (length(crest(beatIn(view.wind, instances, kind, seed).xyz, beatIn(view.wind, instances, kind, windHash(seed)).xyz)) + like.z / like.y);
}

/// What `farOffset` adds to the bend just now, at the most: x, how fast the crown's sway turns, as `windOffsetAt` has it, 3.5 m out
/// and more; y, metres by its boughs and twigs.
float2 farMost(WindAt a, float4 mw) {
    WindJoint j = windJoint(view.wind, instances, a, float4(mw.xzw, 0), float4(0, 0, 0, 1), 1, (Feet)0);
    float3 wave = crest(j.sway, j.turned);
    float gives = mw.z * BRANCH;
    return a.s * a.bob * float2(0.73 * j.limb * (LIMB_STREAM + length(float2(0.50 * (wave.x + wave.y), 0.45 * wave.z))),
        farStirs(a, gives, FAR_BOUGH, 2) + farStirs(a, gives, FAR_TWIG, 1));
}
#endif

/// Whether the voxels of instance `index`, `inst`, at `level` lie behind it: each slice of the mesh's height for itself, where
/// the wind has it now. In a closed wood it drops a third of the trees that `hidden` lets through.
bool hiddenFar(uint index, Instance inst, BakedMesh mesh, uint level) {
#ifdef WIND
    WindAt wind = windOf(index, mesh);
    float2 most = wind.s > 0 ? farMost(wind, mesh.wind) : 0;
#endif
    for (uint s = 0; s < MESH_SLICES; s++) {
        float3 a = mesh.slices[2 * s].xyz;
        float3 b = mesh.slices[2 * s + 1].xyz;
        if (a.x > b.x) continue;
        // A coarse voxel stands out of the finest ones' box by up to a side, and its splat out of it by nearly another.
        float grow = 2 * mesh.voxel * (1u << level) * inst.scale;
        float3 base = inst.position;
#ifdef WIND
        if (wind.s > 0) {
            // What leans, by this sine at the most, stands farther out by its height and higher or lower by its width.
            float lean = 2 * length(inst.rotation.xz);
            float top = max(abs(a.y), abs(b.y)) * inst.scale + grow;
            float side = length(max(abs(a.xz), abs(b.xz))) * inst.scale + grow;
            // Of a sphere's place only the height counts, so one as tall as the slice goes as far as any of it.
            float tall = 0.5 * (b.y - a.y) * inst.scale + grow + lean * (side + 0.5 * lean * top);
            // All of a far form bends alike, and does not flutter.
            float4 moved = windSphere(wind, float4(mesh.wind.x, 0, 0, 0), 0.5 * (a + b) * inst.scale, tall, base);
            base = moved.xyz;
            // Its branches go the less the nearer they are to the trunk.
            float reach = side + lean * top;
            float turn = most.x * saturate(reach / BRANCH_REACH);
            grow += moved.w - tall + turn * min(1.06 * reach / 3.5, 1) * (1 + 0.5 * turn / 3.5) + most.y * saturate(reach / 2);
        }
#endif
        float2 lo = FLT_MAX;
        float2 hi = -FLT_MAX;
        float near_w = FLT_MAX;
        for (uint c = 0; c < 8; c++) {
            bool3 far = bool3((c & 1) != 0, (c & 2) != 0, (c & 4) != 0);
            float3 p = select(far, b * inst.scale + grow, a * inst.scale - grow);
            float4 clip = mul(occlusion.view_proj, float4(base + rotate(inst.rotation, p), 1));
            if (clip.w <= occlusion.near) return false;
            lo = min(lo, clip.xy / clip.w);
            hi = max(hi, clip.xy / clip.w);
            near_w = min(near_w, clip.w);
        }
        if (!behind(lo, hi, near_w)) return false;
    }
    return true;
}

/// Whether every triangle of a one-sided cluster faces away from the eye, from every point of its sphere: the eye
/// lies more than 90 degrees from every normal in the cone, seen from anywhere in the sphere.
bool facesAway(Instance inst, float4 cone, float3 centre, float radius) {
#ifdef WIND
    // A fifth more than the tilt's bound, for the drop's share.
    cone.w += 1.2 * wind_tilt;
#endif
    if (cone.w >= 1) return false;
    float3 d = centre - view.eye.xyz;
    return dot(rotate(inst.rotation, cone.xyz), d) > length(d) * cone.w + radius * (1 + cone.w);
}

bool inFrustum(float3 centre, float radius) {
    for (int i = 0; i < 6; i++)
        if (dot(view.planes[i].xyz, centre) + view.planes[i].w < -radius) return false;
    return true;
}

/// Whether a shadow caster can matter: its sphere, swept away from the sun, reaches the region whose receivers
/// read this cascade, and is not wholly inside the finer cascade's square.
bool casts(float3 centre, float radius) {
    if (occlusion.finer.x > 0) {
        float4 c = mul(view.view_proj, float4(centre, 1));
        if (all(abs(c.xy) + radius * occlusion.finer.y < occlusion.finer.x)) return false;
    }
    if (occlusion.sweep.w <= 0) return true;
    float3 end = centre - occlusion.sweep.xyz * occlusion.sweep.w;
    for (int i = 0; i < 6; i++) {
        float4 p = occlusion.region[i];
        if (dot(p.xyz, centre) + p.w < -radius && dot(p.xyz, end) + p.w < -radius) return false;
    }
    return true;
}


/// Appends a pair to its list: pass one from the start, pass two from the end, together at most `capacity`. A pair
/// of the band goes to the alpha-tested list of its kind, whose fragment shader can discard.
void emit(uint instance, uint c, Selectable cl, uint dither, bool first) {
    if (dither != 0) cl.list |= ALPHA_TESTED_LIST;
    uint slot;
    if (first) {
        slot = counts[0].lists[cl.list].pairs.add(1);
        if (slot >= view.capacity) return; // dropped; `pairs` past `capacity` reports it
    } else {
        uint kept = counts[0].lists[cl.list].draw.instance_count.load();
        uint n = counts[0].lists[4 + cl.list].pairs.add(1);
        if (kept + n >= view.capacity) return;
        slot = view.stride - 1 - n;
    }
    uint args = first ? cl.list : 4 + cl.list;
    draws[cl.list * view.stride + slot].instance = instance;
    draws[cl.list * view.stride + slot].cluster = c | dither << 28;
    counts[0].lists[args].draw.instance_count.add(1);
    counts[0].lists[args].triangles.add(cl.triangles & 0xffff);
}

uint walkList() {
    return 2 * view.instance_total + 8 * view.stride;
}

/// Selects `inst`'s clusters `lane`, `lane + lanes` and so on, and draws those that pass. In pass one a cluster
/// last frame's pyramid hides is left for pass two, or drawn now if pass two has no room for it.
void walk(uint index, uint lane, uint lanes, Instance inst, BakedMesh mesh, float3 centre, float radius, uint dither, bool first) {
    // No cluster of this instance is nearer than this, so it bounds every projected error from above. Clusters
    // are sorted by parent error, every lane's share too, so a lane stops at its first cluster under the bound.
    float nearest = max(length(centre - view.eye.xyz) - radius, view.near);
#ifdef WIND
    WindAt a = windOf(index, mesh);
    wind_tilt = a.s * (mesh.wind.x + mesh.wind.y) * TILT_BEND + a.s * (mesh.wind.z * a.bob * TILT_BRANCH + mesh.wind.w * 0.28);
#endif
    for (uint c = mesh.cluster_base + lane; c < mesh.cluster_base + mesh.cluster_count; c += lanes) {
        Selectable cl = clusters[c];
        // Tested apart: FLT_MAX times anything overflows, and WGSL lets implementations assume no infinities.
        bool terminal = cl.parent_error >= FLT_MAX;
        if (!terminal && cl.parent_error * inst.scale * view.proj_px / (nearest * relaxed(view, nearest)) <= view.threshold_px) break;
        if (!terminal && pixels(view, inst, cl.parent_sphere, cl.parent_error) <= view.threshold_px) continue;
        if (pixels(view, inst, cl.self_sphere, cl.self_error) > view.threshold_px) continue;
        float3 sc = inst.position + rotate(inst.rotation, cl.sphere.xyz) * inst.scale;
        float sr = cl.sphere.w * inst.scale;
#ifdef WIND
        float4 moved = movedSphere(a, mesh, inst, cl, sc, sr);
        sc = moved.xyz;
        sr = moved.w;
#endif
        if ((occlusion.flags & CULL_FRUSTUM) != 0 && !inFrustum(sc, sr)) continue;
        if (!casts(sc, sr)) continue;
        if ((occlusion.flags & CULL_CONES) != 0 && facesAway(inst, cl.cone, sc, sr)) continue;
        if ((occlusion.flags & CULL_CLUSTERS) != 0 && hidden(sc, sr)) {
            if (!first) continue;
            uint slot = counts[0].retest_pairs.add(1);
            if (slot < 4 * view.stride) {
                retest[2 * view.instance_total + 2 * slot] = index;
                retest[2 * view.instance_total + 2 * slot + 1] = c | dither << 28;
                continue;
            }
        }
        emit(index, c, cl, dither, first);
    }
}

/// Appends the instance to its pass's far entries, and counts it in its voxel draw.
void appendFar(uint index, BakedMesh mesh, FarClass f, bool first) {
    uint slot = 2 * (mesh.far_base + f.level) + (f.dither != 0 ? 1 : 0);
    uint k = first ? counts[0].far_first.add(1) : counts[0].far_first.load() + counts[0].far_second.add(1);
    retest[view.instance_total + k] = index | slot << SLOT_BIT;
    counts[0].far[(first ? 0 : FAR_SLOTS) + slot].draw.instance_count.add(1);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_first(uint3 id : SV_DispatchThreadID) {
    uint index = id.x;
    if (index >= view.instance_total) return;
    uint entry = instance_meshes[index];
    if ((occlusion.flags & ((entry & MOVES) != 0 ? SKIP_MOVING : SKIP_STILL)) != 0) return;
    BakedMesh mesh = meshes[meshOf(entry)];
    if (mesh.cluster_count == 0) return;
    Instance inst = instances[index];
    if (inst.scale == 0) return;
    float3 centre = inst.position + rotate(inst.rotation, mesh.bounds.xyz) * inst.scale;
    float radius = mesh.bounds.w * inst.scale;
#ifdef WIND
    float grown = grownRadius(inst, mesh, radius);
#else
    float grown = radius;
#endif
    if (!inFrustum(centre, grown) || !casts(centre, grown)) return;
    counts[0].instances.add(1);
    if ((occlusion.flags & CULL_INSTANCES) != 0 && hidden(centre, grown)) {
        retest[counts[0].retest_instances.add(1)] = index;
        return;
    }
    float d = length(centre - view.eye.xyz);
    FarClass f = farClass(view, mesh, inst.scale, d);
    if (mesh.switch_px >= 0) f = handOver(view, f, d);
    if (f.voxels && !f.clusters && (occlusion.flags & CULL_INSTANCES) != 0 && hiddenFar(index, inst, mesh, f.level)) {
        retest[counts[0].retest_instances.add(1)] = index;
        return;
    }
    if (f.voxels) appendFar(index, mesh, f, true);
    if (!f.clusters) return;
    for (uint part = walkParts(mesh.cluster_count); part-- > 0;)
        retest[walkList() + counts[0].walk_instances.add(1)] = index | part << SLOT_BIT | f.dither << 28;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_walk(uint3 id : SV_DispatchThreadID) {
    uint n = counts[0].walk_instances.load() * WALK_LANES;
    for (uint i = id.x; i < n; i += view.walk_threads) {
        uint entry = retest[walkList() + i / WALK_LANES];
        uint index = entry & INSTANCE_MASK;
        BakedMesh mesh = meshes[meshOf(instance_meshes[index])];
        Instance inst = instances[index];
        float3 centre = inst.position + rotate(inst.rotation, mesh.bounds.xyz) * inst.scale;
        float radius = mesh.bounds.w * inst.scale;
        uint part = (entry & CLUSTER_MASK) >> SLOT_BIT;
        walk(index, part * WALK_LANES + i % WALK_LANES, walkParts(mesh.cluster_count) * WALK_LANES, inst, mesh, centre, radius, entry >> 28, true);
    }
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_second(uint3 id : SV_DispatchThreadID) {
    uint n = counts[0].retest_instances.load() * WALK_LANES;
    for (uint i = id.x; i < n; i += RETEST_THREADS) {
        uint index = retest[i / WALK_LANES];
        BakedMesh mesh = meshes[meshOf(instance_meshes[index])];
        Instance inst = instances[index];
        float3 centre = inst.position + rotate(inst.rotation, mesh.bounds.xyz) * inst.scale;
        float radius = mesh.bounds.w * inst.scale;
#ifdef WIND
        float grown = grownRadius(inst, mesh, radius);
#else
        float grown = radius;
#endif
        if (hidden(centre, grown)) continue;
        float d = length(centre - view.eye.xyz);
        FarClass f = farClass(view, mesh, inst.scale, d);
        if (mesh.switch_px >= 0) f = handOver(view, f, d);
        if (f.voxels && i % WALK_LANES == 0 && (f.clusters || !hiddenFar(index, inst, mesh, f.level))) appendFar(index, mesh, f, false);
        // shortcut: a large mesh that was wholly hidden is walked whole by WALK_LANES, in parts when that shows in a frame.
        if (f.clusters) walk(index, i % WALK_LANES, WALK_LANES, inst, mesh, centre, radius, f.dither, false);
    }
    uint m = min(counts[0].retest_pairs.load(), 4 * view.stride);
    for (uint i = id.x; i < m; i += RETEST_THREADS) {
        uint instance = retest[2 * view.instance_total + 2 * i];
        uint c = retest[2 * view.instance_total + 2 * i + 1];
        Selectable cl = clusters[c & CLUSTER_MASK];
        Instance inst = instances[instance];
        float3 sc = inst.position + rotate(inst.rotation, cl.sphere.xyz) * inst.scale;
#ifdef WIND
        BakedMesh mesh = meshes[meshOf(instance_meshes[instance])];
        float4 moved = movedSphere(windOf(instance, mesh), mesh, inst, cl, sc, cl.sphere.w * inst.scale);
        if (!hidden(moved.xyz, moved.w)) emit(instance, c & CLUSTER_MASK, cl, c >> 28, false);
#else
        if (!hidden(sc, cl.sphere.w * inst.scale)) emit(instance, c & CLUSTER_MASK, cl, c >> 28, false);
#endif
    }
}
