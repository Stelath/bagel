import shared;

ConstantBuffer<View> view;
ConstantBuffer<Occlusion> occlusion;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes;
StructuredBuffer<BakedMesh> meshes;
RWStructuredBuffer<Counts> counts;
StructuredBuffer<float> pyramid;
RWStructuredBuffer<uint> retest;
StructuredBuffer<Selectable> clusters;
RWStructuredBuffer<Pair> draws;

#ifdef WIND
static float wind_tilt = 0;

WindAt windOf(uint index, BakedMesh mesh) {
    WindAt a;
    a.s = 0;
    if (any(mesh.wind > 0) && view.wind.field.y > 0) a = windStood(view.wind, instances, index, mesh.wind.x);
    return a;
}

float4 movedSphere(WindAt a, BakedMesh mesh, Instance inst, Selectable cl, float3 world, float radius) {
    if (a.s <= 0) return float4(world, radius);
    float4 moved = windSphere(a, mesh.wind, world - inst.position, radius, world);
    uint own = cl.triangles >> 16;
    float lean = 2 * length(inst.rotation.xz);
    float share = lean > 0.3 ? 1 : min(((own & 0xff) / 255.0 + lean * (own >> 8) / 32.0) * max(inst.scale * inst.scale, 1), 1);
    moved.w -= a.s * a.bob * mesh.wind.z * BRANCH_MOST * (1 - share);
    return moved;
}

float grownRadius(Instance inst, BakedMesh mesh, float radius) {
    float s = view.wind.field.y;
    return s > 0 ? radius + windReach(s, mesh.wind, (mesh.bounds.y + mesh.bounds.w) * inst.scale) : radius;
}
#endif

bool hidden(float3 centre, float radius) {
    if (occlusion.valid == 0) return true;
    float4 clip = mul(occlusion.view_proj, float4(centre, 1));
    float near_w = clip.w - radius;
    if (near_w <= occlusion.near) return false;
    float far_w = clip.w + radius;
    float2 r = radius * occlusion.scale;
    float2 lo = min((clip.xy - r) / near_w, (clip.xy - r) / far_w);
    float2 hi = max((clip.xy + r) / near_w, (clip.xy + r) / far_w);
    return behind(lo, hi, near_w);
}

bool covered(uint2 pa, uint2 pb, uint k, float nearest_z) {
    uint4 l = occlusion.level[k];
    uint2 ta = pa >> (k + 1);
    uint2 tb = pb >> (k + 1);
    for (uint y = ta.y; y <= tb.y; y++) {
        uint row = l.z + y * l.x;
        for (uint x = ta.x; x <= tb.x; x++) {
            if (nearest_z >= pyramid[row + x]) return false;
        }
    }
    return true;
}

bool behind(float2 lo, float2 hi, float near_w) {
    float2 a = max(float2(lo.x * 0.5 + 0.5, 0.5 - hi.y * 0.5) * occlusion.size, 0);
    float2 b = min(float2(hi.x * 0.5 + 0.5, 0.5 - lo.y * 0.5) * occlusion.size, occlusion.size - 1);
    if (a.x > b.x || a.y > b.y) return true;
    uint2 pa = uint2(a);
    uint2 pb = uint2(b);
    uint extent = max(pb.x - pa.x, pb.y - pa.y) + 1;
    uint fine = extent <= 16 ? 0 : firstbithigh(extent - 1) - 3;
    uint last = occlusion.levels - 1;
    float nearest_z = occlusion.near / near_w;
    return covered(pa, pb, min(fine + 2, last), nearest_z) || covered(pa, pb, min(fine, last), nearest_z);
}

#ifdef WIND
float3 crest(float3 one, float3 other) {
    return tamed(sqrt(one * one + other * other));
}

float farStirs(WindAt a, float gives, float3 like, uint kind) {
    float far = gives * like.y;
    uint seed = windHash(a.seed + kind);
    return far * shown(a, far) * (length(crest(beatIn(view.wind, instances, kind, seed).xyz, beatIn(view.wind, instances, kind, windHash(seed)).xyz)) + like.z / like.y);
}

float2 farMost(WindAt a, float4 mw) {
    WindJoint j = windJoint(view.wind, instances, a, float4(mw.xzw, 0), float4(0, 0, 0, 1), 1, (Feet)0);
    float3 wave = crest(j.sway, j.turned);
    float gives = mw.z * BRANCH;
    return a.s * a.bob * float2(0.73 * j.limb * (LIMB_STREAM + length(float2(0.50 * (wave.x + wave.y), 0.45 * wave.z))),
        farStirs(a, gives, FAR_BOUGH, 2) + farStirs(a, gives, FAR_TWIG, 1));
}
#endif

bool hiddenFar(uint index, Instance inst, BakedMesh mesh, uint level) {
#ifdef WIND
    WindAt wind = windOf(index, mesh);
    float2 most = wind.s > 0 ? farMost(wind, mesh.wind) : 0;
#endif
    for (uint s = 0; s < MESH_SLICES; s++) {
        float3 a = mesh.slices[2 * s].xyz;
        float3 b = mesh.slices[2 * s + 1].xyz;
        if (a.x > b.x) continue;
        float grow = 2 * mesh.voxel * (1u << level) * inst.scale;
        float3 base = inst.position;
#ifdef WIND
        if (wind.s > 0) {
            float lean = 2 * length(inst.rotation.xz);
            float top = max(abs(a.y), abs(b.y)) * inst.scale + grow;
            float side = length(max(abs(a.xz), abs(b.xz))) * inst.scale + grow;
            float tall = 0.5 * (b.y - a.y) * inst.scale + grow + lean * (side + 0.5 * lean * top);
            float4 moved = windSphere(wind, float4(mesh.wind.x, 0, 0, 0), 0.5 * (a + b) * inst.scale, tall, base);
            base = moved.xyz;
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

bool facesAway(Instance inst, float4 cone, float3 centre, float radius) {
#ifdef WIND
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


void emit(uint instance, uint c, Selectable cl, uint dither, bool first) {
    if (dither != 0) cl.list |= ALPHA_TESTED_LIST;
    uint slot;
    if (first) {
        slot = counts[0].lists[cl.list].pairs.add(1);
        if (slot >= view.capacity) return;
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

void walk(uint index, uint lane, uint lanes, Instance inst, BakedMesh mesh, float3 centre, float radius, uint dither, bool first) {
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
