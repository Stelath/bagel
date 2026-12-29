// Mirrored by src/render/shared.zig; `zig build test` checks the layouts against slangc's reflection.

import extras;

#ifdef USE_FP16
typedef half hfloat;
typedef half2 hfloat2;
typedef half3 hfloat3;
typedef half4 hfloat4;
#else
typedef float hfloat;
typedef float2 hfloat2;
typedef float3 hfloat3;
typedef float4 hfloat4;
#endif

/// One placed copy of a mesh: 32 bytes.
struct Instance {
    float3 position;
    float scale; // uniform
    float4 rotation; // unit quaternion, xyz then w
};

/// An instance changed since the last frame, in a list in the order of `key.x`, its slot.
struct Motion {
    uint4 key; // y is 1 for a mesh that is bent (bend.slang)
    Instance current;
    Instance previous;
};

/// Per instance set of a plain mesh, rewritten each frame.
struct Camera {
    float4x4 view_proj;
    float4 planes[6]; // inside where dot(xyz, p) + w >= 0, xyz normalised
    float4 bounds; // the mesh's bounding sphere: xyz centre, w radius
    float4 eye; // xyz; a float3 here would be 16 bytes in Metal and 12 elsewhere
    float4 color;
    uint instance_total;
    uint _pad0, _pad1, _pad2;
};

/// The wind as `windAt` and `windOffset` take it, mirrored by `shared.Wind`: all zero for none, as the sun's cascades
/// and every pass but the wind variants see it. Phases and the gust field's scroll are wrapped on the CPU in 64 bits.
struct Wind {
    // xz unit direction it blows towards, y strength (1 at 10 m/s), w where in `instances` shaders/windstand.slang puts what it does
    // to each and, as far past that, its beats (`beatOf`), 0 for nowhere
    float4 field;
    // xy the gust field's scroll in metres, wrapped by its tile; z how far into its clock's round, 0 to 1; w 1 for last frame's
    // wind, whose part of what lies there is `rotation`
    float4 drift;
    float4 eye; // xyz the eye, w how many pixels a metre spans a metre from it
};

/// The frame's view, for the baked geometry stream, its passes and the resolve.
struct View {
    float4x4 view_proj;
    float4 planes[6];
    float4 eye; // xyz eye, w maximum voxel width in pixels (zero uses two)
    // The view ray through the pixel at normalised device coordinates (x, y) is ray_z + x ray_x + y ray_y.
    float4 ray_x;
    float4 ray_y;
    float4 ray_z; // w: how much more error a metre of distance allows, src/render/lod.zig's `relax`
    float2 size; // surface in pixels
    float proj_px; // screen height in pixels / (2 tan(fov_y / 2))
    float threshold_px; // most error a drawn cluster may show, in pixels
    float near;
    uint instance_total; // baked instances
    uint capacity; // pairs each list keeps
    uint stride; // list l's pairs start at l * stride in the pair list
    float band; // metres past the switch over which clusters and voxels share pixels (see `farClass`)
    uint walk_threads; // threads of selection's walk, which strides its list by this many
    float switch_px; // the switch of meshes without their own (see `farClass`); 0 for clusters at every distance
    uint far_positions; // where each voxel record's position starts in the voxel buffer (see `FAR_RECORDS`)
    // With temporal anti-aliasing (src/render/taa.zig), changing every frame so the dithers resolve to coverage;
    // both 0 without it.
    uint dither; // xored into the band's `bayer` value
    uint frame; // salts the hashes of the alpha test's cutoff and the splats' keep
    float handover; // past it instances give way to the canopy over `handover_band` metres (see `handOver`); 0 for none
    float handover_band;
    Wind wind; // read only by the wind variants (src/render/wind.zig)
};

/// A wide lens (`Lens.wide` in src/render/environment.zig) draws what lies `t` radians off its axis tan(c t) / c from the
/// middle of the picture: c is 1 for the ordinary flat picture, 1/2 for the stereographic, 0 for the equidistant one, and
/// below 0 it is sin(-c t) / -c. A camera's projection carries 1 - c where depth has no use for it, so last frame's matrix
/// brings last frame's lens with it.
float wideOf(float4x4 view_proj) {
    return WIDE_LENS && any(view_proj[3].xyz != 0) ? view_proj[2].x : 0;
}

/// `clip`, where the flat picture of `view_proj` has the point `p` from the eye, as its lens draws it. Only w changes, and
/// what is drawn past the middle by the anti-aliasing: x and y over w is the place in the picture, near over w the depth.
float4 throughLens(float4x4 view_proj, float4 clip, float3 p) {
    float wide = wideOf(view_proj);
    if (wide == 0) return clip;
    float3 ahead = view_proj[3].xyz;
    float z = dot(ahead, p);
    float across = sqrt(max(dot(p, p) - z * z, 0));
    float angle = atan2(across, z);
    // Straight behind is on all sides at once: what lies near it is left out, cut off at the triangle's other corners.
    if (angle > 2.7) return float4(0, 0, -1, 0);
    float c = 1 - wide;
    float r = c > 1e-3 ? tan(min(c * angle, 1.5)) / c : (c < -1e-3 ? sin(min(-c * angle, 0.5 * PI)) / -c : angle);
    float w = angle < 1e-3 ? z : across / r;
    return float4(clip.xy + float2(dot(view_proj[0].xyz, ahead), dot(view_proj[1].xyz, ahead)) * (w - z), clip.z - wide * p.x, w);
}

/// `throughLens` for a point of the world, seen from `eye`.
float4 projected(float4x4 view_proj, float3 eye, float3 world) {
    float4 clip = mul(view_proj, float4(world, 1));
    if (wideOf(view_proj) == 0) return clip;
    float3 p = world - eye;
    clip.z += view_proj[2].x * (p.x - world.x);
    return throughLens(view_proj, clip, p);
}

/// What `way`, the flat picture's through a pixel, is through the lens `wide` that looks along `ahead`: as long as makes near
/// over depth times it the place.
float3 lensRay(float wide, float3 ahead, float3 way) {
    if (!WIDE_LENS || wide == 0) return way;
    float3 across = way - ahead;
    float c = 1 - wide;
    float r = length(across);
    float angle = c > 1e-3 ? atan(c * r) / c : (c < -1e-3 ? asin(min(-c * r, 1)) / -c : r);
    return ahead * (r < 1e-3 ? 1 : r / tan(angle)) + across;
}

// Project eye-relative coordinates directly. Orthographic shadow passes
// reuse the alpha and terrain vertex stages with a world-space projection.
float4 projectRelative(View v, float3 p) {
    if (all(v.view_proj[3].xyz == 0)) return mul(v.view_proj, float4(p + v.eye.xyz, 1));
    return throughLens(v.view_proj, mul(v.view_proj, float4(p, 0)) + float4(0,0,v.near,0), p);
}

/// Boxes up the height of a voxel form that tell whether all of it is hidden: a sphere around a tree is three times as wide.
static const uint MESH_SLICES = 4;
/// A baked mesh in the geometry stream.
struct BakedMesh {
    float4 bounds; // bounding sphere in the mesh's own space: xyz centre, w radius
    uint cluster_base; // its clusters, sorted by parent_error largest first
    uint cluster_count;
    uint far_base; // its voxel levels, finest first, are far levels far_base to far_base + far_levels - 1
    uint far_levels; // 0 without a voxel form, or with the switch off: clusters at every distance
    float size; // side of its voxel form's cube, or without a switch of its own of 16 of its finest voxels, mesh units: the size the switch measures
    float voxel; // side of its finest voxel, mesh units
    float switch_px; // own switch, 0 inherits, negative keeps landmark clusters
    float minimum_px; // discard details smaller than this projected diameter
    float4 wind; // over its materials' `Material.wind`: the bend's middle and half its range, the most branch and flutter
    float4 slices[2 * MESH_SLICES]; // of its voxel form, each a share of its height: the least and the most corner of what is in it, mesh units; the least above the most where nothing is
};

/// One voxel level of one baked mesh, with what its splats need of the mesh: three words of the voxel buffer.
struct FarLevel {
    float4 origin; // xyz the mesh-space corner of voxel (0, 0, 0), w the voxel's side
    float4 bounds; // the mesh's bounding sphere
    uint first; // its voxel records and positions
    uint count;
    float size; // the mesh's `BakedMesh.size` and `switch_px`
    float switch_px;
    float4 wind; // the mesh's `BakedMesh.wind`
};

/// Voxel draws per pass: two per far level, outside the band and in it, at most this many far levels.
static const uint FAR_SLOTS = 512;
/// The far list: where each voxel draw's instances start in it, then where its splats start in the order of
/// their ids (pass one's draws then pass two's), then instance indices sorted by draw.
static const uint FAR_HEADER = 4 * FAR_SLOTS;
/// The voxel buffer: a `FarLevel` per far level, then from here the voxel records of every level, then their
/// positions, four to a word, from `View.far_positions`.
static const uint FAR_RECORDS = 4 * (FAR_SLOTS / 2);

FarLevel farLevel(StructuredBuffer<uint4> voxels, uint i) {
    uint4 c = voxels[4 * i + 2];
    FarLevel l = { asfloat(voxels[4 * i]), asfloat(voxels[4 * i + 1]), c.x, c.y, asfloat(c.z), asfloat(c.w), asfloat(voxels[4 * i + 3]) };
    return l;
}

/// Which voxel a splat draws: of far level `level` of instance `instance`, the record `record`.
struct Splat {
    FarLevel level;
    uint instance, record;
};

/// The splat numbered `splat` in the order of the far list's splat starts: the last voxel draw starting at or before
/// it, then its instance and record there.
Splat splatOf(StructuredBuffer<uint> far_list, StructuredBuffer<uint4> voxels, uint splat) {
    uint base = far_list[2 * FAR_SLOTS + FAR_SLOTS] <= splat ? FAR_SLOTS : 0;
    // Most scenes have <= 8 voxel levels (16 slots per pass); narrow the search window before bisecting.
    uint lo = base;
    uint hi = far_list[2 * FAR_SLOTS + base + 16] > splat ? base + 15 : base + FAR_SLOTS - 1;
    while (lo < hi) {
        uint mid = (lo + hi + 1) >> 1;
        if (far_list[2 * FAR_SLOTS + mid] <= splat) lo = mid;
        else hi = mid - 1;
    }
    Splat s;
    s.level = farLevel(voxels, (lo % FAR_SLOTS) / 2);
    uint local = splat - far_list[2 * FAR_SLOTS + lo];
    s.instance = far_list[FAR_HEADER + far_list[lo] + local / s.level.count];
    s.record = s.level.first + local % s.level.count;
    return s;
}

/// World space, the centre of the voxel at `position` (x | y << 10 | z << 20) of level `l` of `inst`, without wind.
float3 voxelCentre(FarLevel l, Instance inst, uint position) {
    float3 local = l.origin.xyz + (float3(position & 1023, (position >> 10) & 1023, position >> 20) + 0.5) * l.origin.w;
    return inst.position + rotate(inst.rotation, local) * inst.scale;
}
/// Instance indices fit below the flag bits of selection's lists: the dither in bits 28 up, a slot from SLOT_BIT up.
static const uint SLOT_BIT = 23;
static const uint INSTANCE_MASK = (1u << SLOT_BIT) - 1;
/// `Pair.cluster` holds the cluster below this, its instance's dither (see `farClass`) above.
static const uint CLUSTER_MASK = (1u << 28) - 1;

/// How an instance is drawn this frame.
struct FarClass {
    bool clusters;
    bool voxels;
    uint level; // of its voxel form
    uint dither; // 0 outside the band; else 1 to 15: voxels keep the pixels whose `bayer` is below it, clusters the rest
};

/// A mesh's switch: its own, or else the view's.
float switchOf(View view, float own) {
    return own > 0 && view.switch_px > 0 ? own : view.switch_px;
}

/// Distance from the eye at which an instance at `scale` of a mesh of voxel cube `size` turns to voxels.
float switchDistance(View view, float size, float switch_px, float scale) {
    return size * scale * view.proj_px / switch_px;
}

/// The band's dither at distance `d`, `into` metres past the switch, `into` under `view.band`.
uint ditherOf(View view, float into) {
    return 1 + uint(into / view.band * 15);
}

/// The instance of `m` at `scale` whose sphere centre is `d` from the eye: clusters nearer than the switch, where
/// its voxel form's cube is `switchOf` pixels tall, voxels beyond it, both over the band. The level is the coarsest whose voxel is at most the larger of the configured width and the
/// finest voxel, a sixteenth of the object for the default bake: at one pixel it drew twice the splats for no measured gain at 8 and 16 pixels tall.
/// Same arithmetic order as `lod.farClass`.
FarClass farClass(View view, BakedMesh m, float scale, float d) {
    FarClass f = { true, false, 0, 0 };
    if (m.minimum_px > 0 && 2 * m.bounds.w * scale * view.proj_px < d * m.minimum_px) {
        f.clusters = false;
        return f;
    }
    float px = switchOf(view, m.switch_px);
    if (m.switch_px < 0 || m.far_levels == 0 || !(px > 0)) return f;
    float into = d - switchDistance(view, m.size, px, scale);
    if (into < 0) return f;
    f.voxels = true;
    if (view.band > 0 && into < view.band) f.dither = ditherOf(view, into);
    else f.clusters = false;
    float voxel_px = m.voxel * scale * view.proj_px / d;
    while (f.level + 1 < m.far_levels && voxel_px <= max(1.0, view.eye.w * 0.5)) {
        voxel_px *= 2;
        f.level++;
    }
    return f;
}

/// The hand-over's dither at distance `d`: instances keep the pixels whose `bayer` is at least it, the canopy
/// (shaders/canopy.slang) the rest. 0 nearer than `view.handover` or without one, 16 past the band.
uint handoverOf(View view, float d) {
    if (!(view.handover > 0) || d <= view.handover) return 0;
    return min(1 + uint((d - view.handover) / view.handover_band * 15), 16u);
}

/// `f` for an instance `d` from the eye, past the hand-over too: drawn neither way past its band, its clusters
/// keeping their share of it in it. Its voxels draw in the band's draw, which takes the hand-over's share itself.
/// Same arithmetic as `lod.handOver`.
FarClass handOver(View view, FarClass f, float d) {
    uint h = handoverOf(view, d);
    if (h >= 16) {
        f.clusters = false;
        f.voxels = false;
    }
    if (h > 0) f.dither = max(f.dither, h);
    return f;
}

/// A value in [0, 1) from two words and a salt.
float hash01(uint2 p, uint salt) {
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0;
}

/// A 4x4 ordered-dither value from 0 to 15 for pixel `p`.
uint bayer(uint2 p) {
    static const uint m[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    return m[(p.y & 3) * 4 + (p.x & 3)];
}

/// Which of the four pair lists a draw reads: alpha-tested in bit 1, two-sided in bit 0. Pass one fills each list
/// from its start, pass two from its end down (`top` 1), so the two share the list's room and pair indices.
struct List {
    uint index;
    uint top;
    uint far_slots; // of FAR_SLOTS, those the scene has levels for
    uint _pad0;
};

static const uint ALPHA_TESTED_LIST = 2;
static const uint TWO_SIDED_LIST = 1;

/// A visibility-buffer pixel: the pair (its index in the pair list) in the upper 25 bits, the triangle in its
/// cluster in the lower 7; NO_ID where nothing was drawn, TERRAIN_ID where the terrain is nearest, which the
/// forward pass shades.
static const uint NO_ID = 0xffffffff;
static const uint TERRAIN_ID = 0xfffffffe;
/// Where the canopy (shaders/canopy.slang) is nearest, which its own forward pass shades too.
static const uint CANOPY_ID = 0xfffffffd;
/// Where a grass blade (shaders/grass.slang) is nearest, which its own forward pass shades too.
// Wind variants store 20 bits of blade index and 6 bits of curve weight.
static const uint GRASS_ID = 0xf8000000;
bool isGrass(uint id) { return (id >> 26) == (GRASS_ID >> 26); }
// From here up to GRASS_ID, a voxel splat: its index in the order of the far list's splat starts. Pair ids stay below.
static const uint VOXEL_BASE = 1u << 29;
/// Set in the id of a splat that is mostly wood or stone: it is lit from the side seen, those of leaves from both.
static const uint VOXEL_WOOD = 1u << 30;
bool isWood(uint id) { return (id >> 29) == 3; }
/// The number of the splat with `id`.
uint splatIn(uint id) { return (id & ~VOXEL_WOOD) - VOXEL_BASE; }


/// Laid out as every API's indexed indirect draw arguments.
struct DrawArgs {
    uint index_count;
    Atomic<uint> instance_count;
    uint first_index;
    int base_vertex;
    uint first_instance;
};

/// A baked mesh's draw arguments, whose instance count is the pairs kept, then what selection counted.
struct ClusterArgs {
    DrawArgs draw;
    Atomic<uint> pairs; // selected, kept or not: more than `capacity` means some were dropped
    Atomic<uint> triangles; // in the pairs kept
};

/// One voxel draw: instances of one far level, in the band or not, and where the far list's scatter has got to.
struct FarArgs {
    DrawArgs draw;
    Atomic<uint> cursor;
    uint _pad0, _pad1;
};

/// What selection counts in a frame: pass one's four lists, then pass two's; what pass one left for pass two to
/// test against this frame's depth; pass one's instances to walk; each pass's far entries; the voxel draws,
/// pass one's FAR_SLOTS then pass two's; and indirect mesh dispatch arguments (x, y, z, pad) for each list and far draw.
struct Counts {
    ClusterArgs lists[8];
    Atomic<uint> retest_instances;
    Atomic<uint> retest_pairs;
    Atomic<uint> walk_instances;
    Atomic<uint> far_first;
    Atomic<uint> far_second;
    Atomic<uint> instances; // pass one's past the frustum and the shadow casters' tests
    uint _pad1, _pad2;
    FarArgs far[2 * FAR_SLOTS];
    uint4 mesh[8];
    uint4 far_mesh[2 * FAR_SLOTS];
};

/// The parts of culling switched on, in `Occlusion.flags`.
static const uint CULL_INSTANCES = 1; // instance spheres against the depth pyramid
static const uint CULL_CLUSTERS = 2; // cluster spheres against the depth pyramid
static const uint CULL_FRUSTUM = 4; // cluster spheres against the frustum
static const uint CULL_CONES = 8; // clusters of one-sided materials facing away as a whole
static const uint SKIP_MOVING = 16; // instances marked MOVES
static const uint SKIP_STILL = 32; // all others

/// Marks, in the list of the instances' meshes, one that has been moved: the sun's cascades draw it apart.
static const uint MOVES = 1u << 31;

/// The mesh of an entry of that list.
uint meshOf(uint entry) {
    return entry & ~MOVES;
}

/// One view's depth pyramid. Level k is ceil(size / 2^(k+1)) texels, each the farthest (smallest, since depth is
/// reversed) depth of the pixels it covers, so pixel p falls in texel p >> (k+1).
struct Occlusion {
    float4x4 view_proj;
    float2 size; // pixels of the depth it was built from
    float2 scale; // the projection's: clip x is scale.x times view-space x, clip y scale.y times y
    float near;
    uint valid; // 0 before a pyramid exists: everything counts as hidden, so pass one leaves it to pass two
    uint flags; // CULL_*
    uint levels;
    uint4 level[16]; // width, height, first texel in the pyramid buffer, unused
    // A sun shadow cascade's (src/render/shadow.zig), nothing for the camera's: casters whose sphere, swept
    // `sweep.w` metres away from the sun (`sweep.xyz` towards it), is outside a plane of `region` cast on nothing
    // the camera sees (sweep.w 0: no test); nor do those wholly inside the square, `finer.x` wide either side of
    // this view's centre in its clip space (0: none), that the finer cascade covers. finer.y: clip units per metre.
    float4 region[6];
    float4 sweep;
    float4 finer;
};

/// One compute pass of the pyramid's build: up to four levels at once from `src` (the depth itself for level 0).
struct PyramidLevel {
    uint2 src_size;
    uint2 dst_size;
    uint src_offset;
    uint dst_offset;
    uint count; // levels written by this pass, 1 to 4
    uint tiles_x; // ceil(dst_size.x / 8)
    uint4 levels[4]; // per output level: x width, y height, z offset, w unused
};

/// Threads of selection's pass two, which walk its lists in strides of this many.
static const uint RETEST_THREADS = 65536;
/// Threads that share the walk of one instance's clusters in selection.
static const uint WALK_LANES = 32;
/// A mesh of more clusters than this is walked in parts, each by as many threads: at most 32, which fit below the dither in
/// a walk entry.
static const uint PART_CLUSTERS = 8192;

uint walkParts(uint clusters) {
    return min((clusters + PART_CLUSTERS - 1) / PART_CLUSTERS, 32);
}

struct Cluster {
    float3 position; // where the part it is of stands in the mesh (see `standing`), as an `Instance`
    float scale; // 0 for a cluster of the mesh's own
    float4 rotation;
    uint index_offset;
    uint triangle_count_material; // triangles in the low 8 bits, the material index in the high 24
    uint2 _pad;
};

static const float PI = 3.14159265358979;

uint triangleCount(Cluster c) {
    return c.triangle_count_material & 0xff;
}

/// Into the material table: the mesh's own as baked, every mesh's once in the geometry stream.
uint materialIndex(Cluster c) {
    return c.triangle_count_material >> 8;
}

/// `baked.Material` as the renderer uploads it: each texture is 0 for none, else ((layer << 2) | class) + 1, a
/// layer of one of its kind's four texture arrays, one per size class.
struct Material {
    float4 base_color_factor;
    uint base_color_texture;
    uint normal_texture;
    uint metallic_roughness_texture;
    float normal_scale;
    float metallic_factor;
    float roughness_factor;
    float alpha_cutoff; // below it a pixel is discarded; 0 for opaque
    uint two_sided; // 1 when both faces are drawn, 2 for cloth
    float3 through; // of each colour a leaf lets through, against USUALLY_THROUGH of what it reflects
    uint under; // `underOf`
    float4 wind; // how much it moves in the wind (src/render/wind.zig): x the bend, y the branches, z the flutter, w negative for stone weathering
    // What the package `layered` makes of it (`Finish` in src/render/shared.zig); the other surfaces read none of it.
    float4 coat; // rgb the light its clear coat passes each way, w how much of it there is
    float4 cloth; // rgb the colour of its fuzz, w that fuzz's roughness
    float4 skin; // rgb how far light spreads under it, or what comes through where `vary.z` is 1; w the coat's roughness
    float4 glow; // rgb its own light, w above 0 where the red of its roughness texture says how much of all this there is, or of a leaf how much light it lets through (lighting.slang)
    float4 vary; // x metres over which the package `varied` moves its textures, 0 for not; y metres of itself the sun shines into where there is `skin`; z 1 for a thin sheet, 2 for hair; w how much less than usual it mirrors
    float brushed; // how much narrower its highlight is along the texture's v than along u
    uint _pad0, _pad1, _pad2;
};

/// `Finish.under` of src/render/baked.zig: a leaf's lower side beside its upper, its colour and in w how deep its relief is.
float4 underOf(Material m) {
    return float4(m.under >> uint4(0, 8, 16, 24) & 255) / 64;
}

/// GGX's share of facets that face `n_dot_h` off the surface.
float distributionGGX(float n_dot_h, float alpha) {
    float a2 = alpha * alpha;
    float d = n_dot_h * n_dot_h * (a2 - 1) + 1;
    return a2 / (PI * d * d);
}

/// Smith's height-correlated masking and shadowing for GGX, with the BRDF's 1 / (4 n.l n.v) folded in.
float visibilitySmithGGX(float n_dot_v, float n_dot_l, float alpha) {
    float a2 = alpha * alpha;
    float v = n_dot_l * sqrt(n_dot_v * n_dot_v * (1 - a2) + a2);
    float l = n_dot_v * sqrt(n_dot_l * n_dot_l * (1 - a2) + a2);
    return 0.5 / (v + l);
}

/// What a leaf lets through for each part it reflects.
static const float USUALLY_THROUGH = 0.62;

/// What a leaf sends on either way of each colour, against one that lets through the usual.
float3 leafSends(float3 through) {
    return (1 + USUALLY_THROUGH * through) / (1 + USUALLY_THROUGH);
}

/// Thin and in a crown: light passes through it, and its fellows shade it.
bool isLeaf(Material m) {
    return m.two_sided == 1 && m.alpha_cutoff != 0;
}

/// `Finish.hair`. What hair keeps from hair is counted where it is lit (`among`): light and the sun look past this many metres of it.
bool isHair(Material m) {
    return m.vary.z == 2;
}
static const float HAIR_DEEP = 0.035;

/// The texel of material texture `texture` at `uv`, from its class's array; `none` without a texture. The gradients
/// are explicit since the class varies from pixel to pixel.
float4 materialTexel(uint texture, float4 none, Texture2DArray<float4> c0, Texture2DArray<float4> c1, Texture2DArray<float4> c2,
                     Texture2DArray<float4> c3, SamplerState s, float2 uv, float2 uv_dx, float2 uv_dy) {
    if (texture == 0) return none;
    float3 at = float3(uv, (texture - 1) >> 2);
    switch ((texture - 1) & 3) {
    case 0: return c0.SampleGrad(s, at, uv_dx, uv_dy);
    case 1: return c1.SampleGrad(s, at, uv_dx, uv_dy);
    case 2: return c2.SampleGrad(s, at, uv_dx, uv_dy);
    default: return c3.SampleGrad(s, at, uv_dx, uv_dy);
    }
}

struct Vertex {
    float3 position;
    float u; // texture coordinates, (0, 0) at the top left of the image
    float3 normal;
    float v;
    uint4 joints; // what it turns about in the wind, as `baked.Joints` has them: see `feetOf`; of a mesh with hairs `hairsOf`, of a bent one `wayBack`
};

/// Hairs in the way of light at `v` of a mesh with hairs (src/render/hairs.zig): `ISurface.among`'s.
float4 hairsOf(Vertex v) {
    uint2 h = v.joints.xy;
    return float4(f16tof32(h.x), f16tof32(h.x >> 16), f16tof32(h.y), f16tof32(h.y >> 16));
}

/// Of a vertex of a bent mesh (bend.slang): by how many powers of two its surface is larger than at rest, below 0 where it is pressed together.
float drawnOut(Vertex v) { return f16tof32(v.joints.w >> 16); }

/// Of a vertex of a bent mesh (bend.slang): from where it is to where it was a frame before, in the mesh's space.
float3 wayBack(Vertex v) {
    uint2 h = v.joints.zw;
    return float3(f16tof32(h.x), f16tof32(h.x >> 16), f16tof32(h.y));
}

/// Where a point goes, as rows: a turn and then a shift.
struct Move {
    float4 x;
    float4 y;
    float4 z;
};

/// What selection reads of one cluster: the baked cluster's level-of-detail fields, then what the renderer computes
/// from its triangles and material when the stream is built (`lod.Bounds`).
struct Selectable {
    float4 self_sphere;
    float4 parent_sphere;
    float self_error;
    float parent_error;
    uint triangles; // how many, and from bit 16 the share of BRANCH_MOST that its branches can go at scale 1, as `wind.branchShare` packs it
    uint list; // the pair list its material draws in, as `listOf`
    float4 sphere; // around the cluster's own triangles, mesh space
    float4 cone; // xyz unit axis of its triangles' normals, w the sine of their spread; w >= 1 when it never faces away whole
};

/// One cluster of one instance, drawn as one instance of the cluster draw.
struct Pair {
    uint instance;
    uint cluster;
};

/// Compact meshlet descriptor for hardware mesh shaders: unique vertex slice and local 8-bit triangle slice.
struct Meshlet {
    uint vert_offset;
    uint tri_offset;
    uint vert_count;
    uint tri_count;
};

static const float FLT_MAX = 3.402823466e+38;

uint listOf(Material m) {
    return (m.alpha_cutoff != 0 ? ALPHA_TESTED_LIST : 0) + (m.two_sided != 0 ? TWO_SIDED_LIST : 0);
}

float3 rotate(float4 q, float3 v) {
    return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

/// Where in the first `count` of `objects` the one of slot `key` is; `count` if it has not moved.
uint findMotion(StructuredBuffer<Motion> objects, uint count, uint key) {
    uint lo = 0, hi = count;
    while (lo < hi) {
        uint mid = (lo + hi) / 2;
        uint id = objects[mid].key.x;
        if (id == key) return mid;
        if (id < key) lo = mid + 1;
        else hi = mid;
    }
    return count;
}

/// Cell `c` of a tile that repeats every `period` cells, up to 1024 tiles below 0: what the remainder of less than 0 is Vulkan leaves
/// to the card.
uint2 cellOf(int2 c, uint period) {
    return uint2(c + int(1024 * period)) % period;
}

/// Value noise on a lattice tiling every `period` cells, 0 to 1.
float valueNoise(float2 p, uint period) {
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * (3 - 2 * f);
    uint2 c = cellOf(int2(i), period);
    uint2 n = (c + 1) % period;
    float a = hash01(c, 3);
    float b = hash01(uint2(n.x, c.y), 3);
    float d = hash01(uint2(c.x, n.y), 3);
    float e = hash01(n, 3);
    return lerp(lerp(a, b, f.x), lerp(d, e, f.x), f.y);
}

// The wind's displacement, with no baked weights (Sousa 2007, GPU Gems 3 ch. 16): a bend along the wind growing as
// the height squared, its gust from a field of GUST_CELL metre cells scrolling with the wind. A tree sways in two crossed
// modes of nearly one frequency, about 0.45 Hz in leaf (Burcham et al. 2025 measured 0.50 and 0.52); its boughs, twigs and
// leaves each keep a beat of their own that wanders (`wander`), for in films of trees in a gale no crown keeps time and no
// wave runs through one. Leaves stir with the square of the gust (Goldshmid et al. 2025). Every beat is a whole number of
// cycles in the clock's round (src/render/wind.zig), so none jumps when it starts again. Mirrored by src/render/wind.zig and
// shaders/wind.metal.
static const float GUST_CELL = 40;
static const uint GUST_PERIOD = 64;
/// Metres the top of a thing GUST_HEIGHT tall bends at strength 1; above twice that the bend grows no more.
static const float BEND = 0.4;
static const float GUST_HEIGHT = 10;
/// Metres branch tips bob and leaves flutter at strength 1; branches reach full bob BRANCH_REACH from the axis. A twig
/// swings by no more than TWIG of what a bough does.
static const float BRANCH = 0.3;
static const float BRANCH_REACH = 4;
static const float FLUTTER = 0.03;
static const float TWIG = 0.5;
/// How far a beat wanders at the most (`wander`), and how rough it is: the share of its quick second part, 0 for a soft sway.
static const float WANDERS = 1.3;
static const float UNREST = 0.3;
/// The same of a bough. What is quick is its twigs' own: a quick beat that a whole bough keeps shows it as one stiff piece, and
/// in films of trees in a gale places a metre apart have next to nothing in common past two beats a second.
static const float BOUGH_UNREST = 0.1;
/// Of what a bough's tip bobs, how much the thick limbs that carry it sway, and slowly.
static const float LIMB_SWAY = 1.3;
/// How far limbs stream with the wind, whichever way they grow, beside a swing of 0.5: a gust pushes all of a crown one way.
static const float LIMB_STREAM = 0.6;
/// A gust takes hold of a part of a crown at a time, a few boughs of it, and the rest is calm: the share of their swing that
/// limbs keep there, and how much finer than their sway the `standingWave` is that says where.
static const float LULL = 0.15;
static const float PUFFS = 1.7;
/// A bend past which a thing is grass or a herb and no tree: it lies over and rises with the gusts as they come.
static const float LIMP = 30;
/// By the class of a limb's length: its longest in metres, the share of BRANCH its tip bobs by, for long ones are slender, and
/// how often a second it swings: two thirds of 2.55 L^-0.59 for the L metres most of them have (Habel et al. 2009), and less for
/// twigs, whose own four a second would only flicker.
static const float4 LIMB_LONG = float4(0.6, 1.5, 3, 6);
/// The share of that which most of them have, by which they bend.
static const float LIMB_USUAL = 0.667;
static const float4 LIMB_GIVES = float4(0.09, 0.35, 0.92, 1.15);
static const float4 LIMB_BEAT = float4(2, 1.7, 1.15, 0.75);
/// Bounds on what `windOffset` adds, at strength 1 and a response of 1: `WindAt.lean`'s length (a push of 1.41, a sway of
/// 0.42 by 1.22 by WANDERS), its `bob`, and at a bob of 1 the branches' (a bough's three spins together 1.6, those of
/// the crown's sway 1.26, and 1.66 with what a wide turn adds: enough for the forest's trees up to 27 m/s).
static const float LEAN_MOST = 2.08;
static const float BOB_MOST = 1.5;
static const float BRANCH_MOST = (1.6 * LIMB_GIVES.w + 1.66 * LIMB_SWAY + WANDERS * TWIG) * BRANCH;
/// Radians the wind may turn a surface's normal at strength 1, its bend's and, at a bob of 1, its branches' share: for the cones.
static const float TILT_BEND = 4 * BEND / GUST_HEIGHT * LEAN_MOST;
static const float TILT_BRANCH = WANDERS * BRANCH * (2 * LIMB_SWAY / BRANCH_REACH + 2);

/// The wind at one instance, which every point of it shares.
struct WindAt {
    float s; // strength; 0 moves nothing
    float shows; // pixels that what moves by a metre at strength 1 goes on the screen
    float2 lean; // xz, the bend's direction and size over `bendAt`: gusting along the wind, swaying across it
    float bob; // the branches' and leaves' gust
    float detail; // `windDetail`: how much leaves move by themselves
    uint seed;
};

/// A well-mixed `x`, and one of its shares: the bits from `at` up as 0 to 1. Of values as stored, never of ones worked
/// out, for every pass must give a leaf the same.
uint windHash(uint x) {
    x *= 0x9e3779b9u;
    x ^= x >> 15;
    x *= 0x2c1b3c6du;
    return x ^ x >> 12;
}

float share(uint x, uint at) {
    return float((x >> at) & 4095u) / 4096.0;
}

/// How much of a plant `away` metres off is large enough on the screen for its leaves to shiver by themselves: 1 near by, 0 where
/// that comes to about a pixel, which would only flicker. From there on boughs and twigs alone move. Mirrored by
/// shaders/wind.metal.
float windDetail(Wind w, float away) {
    return 1 - smoothstep(0.00257, 0.01026, away / max(w.eye.w, 1.0));
}

/// The share of a swing of `metres` at strength 1 that is drawn: all of one that goes three pixels, none of one within a
/// pixel, which would flicker. The bend of the whole goes on as far as one sees.
float shown(WindAt a, float metres) {
    return smoothstep(1, 3, metres * a.shows);
}

/// Three numbers from -1 to 1 out of `x`.
float3 thrice(uint x) {
    return 2 * float3(share(x, 0), share(x, 10), share(x, 20)) - 1;
}

/// Three swings `cycles` times in the clock's round, about, whose size and beat wander: each beat is a pull one way and a turn
/// about it, on the way from one draw to the next.
float3 wandering(Wind w, float cycles, uint seed) {
    float u = cycles * w.drift.z;
    float beat = min(floor(u), cycles - 1);
    float f = u - beat;
    uint from = windHash(seed ^ uint(beat) * 0x85ebca6bu);
    uint to = windHash(seed ^ (beat + 1 == cycles ? 0 : uint(beat) + 1) * 0x85ebca6bu);
    float q = f * f * (3 - 2 * f);
    float turn = 2 * PI * f;
    return 1.3 * lerp(thrice(from), thrice(to), q) + lerp(thrice(windHash(from + 1)), thrice(windHash(to + 1)), q) * cos(turn)
        + lerp(thrice(windHash(from + 2)), thrice(windHash(to + 2)), q) * sin(turn);
}

/// The same with a quicker, smaller one on top.
float3 roughly(Wind w, float cycles, uint seed, float unrest = UNREST) {
    if (unrest == 0) return wandering(w, cycles, seed);
    return wandering(w, cycles, seed) + unrest * wandering(w, floor(2.6 * cycles), windHash(seed + 1));
}

/// Of any size, no further than WANDERS, about; 0.64 on the average of the squares.
float3 tamed(float3 x) {
    return x / sqrt(1 + x * x / (1.4 * 1.4));
}

float3 wander(Wind w, float cycles, uint seed, float unrest = UNREST) {
    return tamed(roughly(w, cycles, seed, unrest));
}

/// Cycles in the clock's round of a beat `often` a second, more or less by `seed`.
float cyclesOf(float often, uint seed) {
    return floor(64 * often * (0.85 + 0.3 * share(seed, 0)));
}

/// The beats that boughs, twigs and crowns keep: BEATS of each of BEAT_KINDS, of which each takes one by its seed, so that
/// shaders/windstand.slang can work them out once a frame. First a kind for each class of a limb's length, a bough's three and a
/// twig's one; then the crown's `sway` and `turned` where the boughs are known, and both where they are guessed.
static const uint BEATS = 512;
static const uint BEAT_KINDS = 8;

float4 beatOf(Wind w, uint kind, uint i) {
    uint seed = windHash((kind < 4 ? kind : kind & 6) * BEATS + i + 1);
    if (kind < 4) {
        float cycles = cyclesOf(LIMB_BEAT[kind], seed);
        return float4(wander(w, cycles, seed, BOUGH_UNREST), wander(w, cycles, windHash(seed)).x);
    }
    bool guessed = kind >= 6, turned = (kind & 1) != 0;
    float often = (guessed ? 0.8 : 0.55) * (turned ? 1.1 : 1);
    return float4(roughly(w, cyclesOf(often, seed), turned ? windHash(seed) : seed, guessed ? UNREST : 0), 0);
}

/// `beatOf` for `seed`, as shaders/windstand.slang left it if it did.
float4 beatIn(Wind w, StructuredBuffer<Instance> instances, uint kind, uint seed) {
    uint i = seed % BEATS;
    if (w.field.w == 0) return beatOf(w, kind, i);
    Instance beat = instances[2 * uint(w.field.w) + kind * BEATS + i];
    return w.drift.w == 0 ? float4(beat.position, beat.scale) : beat.rotation;
}

/// How hard the wind presses on grass at `at`, 0 to 1. It lies down under a gust as that comes over the field; within it patches
/// a few metres wide swell and die where they are, as in films of a field, each a mix of its own of the same two swings. `own`,
/// -1 to 1, is what one tuft or blade does by itself; `wide` how many metres a pixel spans, for what is smaller fades out.
float grassPress(Wind w, float2 at, float own, float wide = 0) {
    float gust = lerp(valueNoise((at - w.drift.xy) / GUST_CELL, GUST_PERIOD), 0.5, smoothstep(0.3 * GUST_CELL, GUST_CELL, wide));
    float2 spot = 2 * float2(valueNoise(at / 5, 512), valueNoise(at / 5 + 77, 512)) - 1;
    float swell = saturate(0.5 + 0.7 * dot(spot, wander(w, 27, 1).xy) * (1 - smoothstep(1.5, 5, wide)));
    return (0.12 + 0.88 * gust) * (0.15 + 0.65 * swell + 0.15 * own);
}

/// `grassPress` on the average.
static const float GRASS_PRESS = 0.27;

/// How much lighter grass is that lies over, its long sides to the sky, than as it usually stands in a wind of strength `s`.
float grassSheen(float press, float s) {
    return 1 + 0.8 * min(s, 1) * (press - GRASS_PRESS);
}

/// What is quickly told of the wind at an instance that stands at `base`: all but `lean` and `bob`.
WindAt windSeen(Wind w, float3 base) {
    WindAt a = (WindAt)0;
    float away = length(base - w.eye.xyz);
    a.s = w.field.y;
    a.shows = w.field.y * w.eye.w / max(away, 1);
    a.detail = windDetail(w, away);
    a.seed = windHash(asuint(base.x) ^ asuint(base.z) * 0x85ebca6bu);
    return a;
}

/// `windAt` of instance `i`, as shaders/windstand.slang left it if it did. A material limp on a mesh that is not, or the other way
/// round, works out its own. Of last frame's wind only for an instance that has not moved since.
WindAt windStood(Wind w, StructuredBuffer<Instance> instances, uint i, float bends) {
    float3 base = instances[i].position;
    Instance stood = instances[uint(w.field.w) + i];
    if (w.field.w == 0 || (stood.scale > 0) != (bends > LIMP)) return windAt(w, base, bends);
    WindAt a = windSeen(w, base);
    float3 gust = w.drift.w == 0 ? stood.position : stood.rotation.xyz;
    a.lean = gust.xy;
    a.bob = gust.z;
    return a;
}

/// The wind at an instance that stands at `base`, for what bends by `bends` (a response's).
WindAt windAt(Wind w, float3 base, float bends) {
    WindAt a = windSeen(w, base);
    float2 at = base.xz - w.drift.xy;
    float gust = valueNoise(at / GUST_CELL, GUST_PERIOD);
    float eddy = valueNoise((base.xz - w.drift.xy * 0.5) / 8.0, 160);
    // The field as it was a moment ago, for heavy limbs answer late.
    float lag = valueNoise((at + w.field.xz * (4.5 * w.field.y)) / GUST_CELL, GUST_PERIOD);
    float blow = 0.26 + 0.50 * lag + 0.18 * gust + 0.19 * eddy;
    // Drag goes with the square of the air's speed, so a lull is still and a gust stands out.
    float push = 1.1 * blow * blow;
    float turn = share(a.seed, 0) * 2 * PI;
    float cycles = 22 + floor(14 * share(a.seed, 8));
    float2 sway = wander(w, cycles, a.seed).xy * float2(1, 0.7) * (0.08 + 0.24 * push);
    a.lean = w.field.xz * push + float2(cos(turn) * sway.x - sin(turn) * sway.y, sin(turn) * sway.x + cos(turn) * sway.y);
    a.bob = min(0.15 + 1.1 * blow * blow, BOB_MOST);
    if (bends > LIMP) {
        // Every tuft stirs by itself too.
        float2 own = wander(w, cyclesOf(1.4, a.seed), a.seed).xy;
        float press = grassPress(w, base.xz, own.x);
        a.lean = 1.5 * press * (w.field.xz + 0.25 * own.y * float2(w.field.z, -w.field.x));
    }
    return a;
}

/// The bend at height `h` metres, at strength 1 and a response of 1, before `WindAt.lean`.
float bendAt(float h) {
    return BEND * min(h * h * (1 / (GUST_HEIGHT * GUST_HEIGHT)), 4);
}

/// A bend of `full` metres at height `h` as a stem gives it, less and less: never past 0.8 of its height, so a gale lays
/// a herb over and does not stretch it. It grows with neither `full` nor `h` faster than the bend itself does, so
/// `windReach` and `windSphere` bound it by that.
float given(float full, float h) {
    return full / (1 + full / (0.8 * clamp(h, 0.01, 2 * GUST_HEIGHT)));
}

/// The drop that keeps a bent point's distance from the base, roughly, for a bend of `xz` metres at height `h`.
float dropAt(float xz, float h) {
    return 0.5 * xz * xz / max(h, 1);
}

/// A shadow map's depth with its lowest bit telling whether its caster gives way to the wind (shaders/shadow.slang moves
/// those shadows alone): 0.1 mm of its 1000 m or so.
float shadowDepth(float z, bool gives) {
    return asfloat(gives ? asuint(z) | 1u : asuint(z) & ~1u);
}

/// How far `arm` goes as it turns about its foot by `spin`, an axis as long as the angle: never further than the arc, by which
/// the culling's bounds go.
float3 hinge(float3 arm, float3 spin) {
    float angle = max(length(spin), 1e-4);
    float3 moved = cross(spin, arm);
    return moved * (sin(angle) / angle) + cross(spin, moved) * ((1 - cos(angle)) / (angle * angle));
}

/// `v` of `cl` in its mesh's space, where a part's own is scaled, turned and moved to its place. Its `joints` stay the part's.
Vertex standing(Cluster cl, Vertex v) {
    if (cl.scale == 0) return v;
    v.position = cl.position + rotate(cl.rotation, v.position) * cl.scale;
    v.normal = rotate(cl.rotation, v.normal);
    return v;
}

/// What a vertex turns about in the wind, in its mesh's space: the foot of its leaf, of its twig and of its bough, the last
/// two with the length of the longest limbs of their class in w, 0 for none.
struct Feet {
    float3 leaf;
    float4 twig, bough;
    uint3 seeds; // of the leaf, 0 for none, the twig and the bough
    uint2 classes; // of the twig's length and the bough's
    bool guessed; // nobody says which bough it is on
};

float4 footOf(Cluster cl, uint code) {
    if (code < 2) return 0;
    float3 at = (float3(code >> 22, (code >> 12) & 1023u, (code >> 2) & 1023u) - float3(512, 128, 512)) * 0.04;
    float long = LIMB_LONG[code & 3];
    return cl.scale == 0 ? float4(at, long) : float4(cl.position + rotate(cl.rotation, at) * cl.scale, long * cl.scale);
}

/// Of a vertex of `cl` whose `joints` these are.
Feet feetOf(Cluster cl, uint4 joints) {
    Feet f;
    f.leaf = (float3(joints.x & 0x1fffffu, (joints.x >> 21) | (joints.y & 0x7ffu) << 11, joints.y >> 11) - 1048576.0) * 0.001;
    if (cl.scale != 0) f.leaf = cl.position + rotate(cl.rotation, f.leaf) * cl.scale;
    f.twig = footOf(cl, joints.z);
    f.bough = footOf(cl, joints.w);
    // By what is stored, never by where it comes to stand, for every pass must find the same.
    uint place = cl.scale == 0 ? 0 : windHash(asuint(cl.position.x) ^ asuint(cl.position.y) * 0x85ebca6bu ^ asuint(cl.position.z) * 0xc2b2ae35u);
    f.seeds = uint3(all(joints.xy == 0) ? 0 : windHash(joints.x ^ joints.y * 0x85ebca6bu ^ place) | 1u, windHash(joints.z ^ place), windHash(joints.w ^ place));
    f.classes = joints.zw & 3;
    f.guessed = joints.w == 0;
    return f;
}

/// How a leaf, its twig and its bough turn, each about its foot, at strength 1: what all of a leaf shares.
struct WindJoint {
    float3 leaf, leaf_axis;
    float4 twig, bough; // w 1 / the limb's length squared
    float3 twig_axis;
    float3 waves; // the bough's own three: along the wind, across it and about the upright
    float3 sway, turned; // the crown's three, and its other three
    float shiver, swing;
    float heave; // metres the bough's tip bobs, 0 for none
    float limb; // metres the crown's shapes move what is far out, 0 for none
};

WindJoint windJoint(Wind w, StructuredBuffer<Instance> instances, WindAt a, float4 r, float4 rotation, float scale, Feet f) {
    WindJoint j = (WindJoint)0;
    if (!any(r.yz > 0)) return j;
    // Where nobody says which bough a leaf is on, the crown's shapes are all that moves it. Else they are the thick limbs' sway.
    j.limb = r.y * BRANCH * (f.guessed ? 1 : LIMB_SWAY);
    j.limb *= shown(a, j.limb);
    if (r.y > 0) {
        uint seed = windHash(a.seed + 1);
        uint kind = f.guessed ? 6 : 4;
        j.sway = beatIn(w, instances, kind, seed).xyz;
        j.turned = beatIn(w, instances, kind + 1, seed).xyz;
    }
    float3 across = float3(w.field.z, 0, -w.field.x);
    float held = 1;
    if (f.bough.w > 0) {
        uint seed = windHash(f.seeds.z ^ a.seed);
        float long = LIMB_USUAL * f.bough.w * scale;
        j.bough = float4(rotate(rotation, f.bough.xyz) * scale, 1 / (long * long));
        j.waves = beatIn(w, instances, f.classes.y, seed).xyz;
        j.heave = r.y * BRANCH * LIMB_GIVES[f.classes.y];
        j.heave *= shown(a, j.heave);
        // All of a bough is in the same puff.
        held = puffAt(j.bough.xyz, j.sway, j.turned);
        j.heave *= held;
        j.limb *= held;
    }
    // A twig swings about its joint, each at a beat of its own. One that is only guessed may be all the wood of a bush: it swings
    // less, and near by alone.
    float gives = r.y * BRANCH * min(f.guessed ? 0.11 : TWIG, 2 * LIMB_GIVES[f.classes.x]);
    gives *= f.guessed ? a.detail : shown(a, gives);
    if (f.twig.w > 0 && gives > 0) {
        uint twig = windHash(f.seeds.y ^ a.seed);
        float long = (f.guessed ? 1 : LIMB_USUAL) * f.twig.w * scale;
        j.twig = float4(rotate(rotation, f.twig.xyz) * scale, 1 / (long * long));
        j.twig_axis = normalize(across + float3(share(twig, 12), share(twig, 16), share(twig, 20)) - 0.5);
        j.swing = gives * held * beatIn(w, instances, f.classes.x, twig).w;
    }
    if (r.z > 0 && f.seeds.x != 0 && a.detail > 0) {
        // The leaves of a twig wake together, only now and then, and shiver one a little after the other, as a puff passes along
        // it: each at a beat of its own, they would glitter.
        uint leaf = windHash(f.seeds.x ^ a.seed);
        uint puff = f.twig.w > 0 || f.bough.w > 0 ? windHash(f.seeds.y ^ f.seeds.z ^ a.seed) : leaf;
        float awake = smoothstep(-0.2, 0.9, sin(2 * PI * frac((5 + floor(12 * share(puff, 0))) * w.drift.z + share(puff, 4))));
        j.leaf = rotate(rotation, f.leaf) * scale;
        j.leaf_axis = normalize(across + 1.6 * (float3(share(leaf, 16), share(leaf, 20), share(leaf, 2)) - 0.5));
        j.shiver = a.detail * r.z * FLUTTER * awake * sin(2 * PI * frac((140 + floor(120 * share(puff, 8))) * w.drift.z + share(puff, 12) + 0.35 * share(leaf, 12) + dot(f.leaf, float3(0.9, 1.3, 0.7))));
    }
    return j;
}

/// What the wind adds to a vertex at `position` of an instance turned by `rotation` and scaled.
float3 windOffset(Wind w, StructuredBuffer<Instance> instances, WindAt a, float4 r, float4 rotation, float scale, float3 position, Feet f) {
    return windOffsetAt(w, a, r, windJoint(w, instances, a, r, rotation, scale, f), rotate(rotation, position) * scale);
}

/// The bend's part of `windOffset`, `h` metres above the base of what answers it by `bends`: all of it for far voxels.
float3 windBend(WindAt a, float bends, float h) {
    float bend = given(bends * a.s * bendAt(h), h);
    return float3(a.lean.x * bend, -dropAt(bend * length(a.lean), h), a.lean.y * bend);
}

/// A smooth field over a crown, some 4 m from crest to trough at `m` in metres, that swings by six beats and does not travel.
float3 standingWave(float3 m, float3 one, float3 other) {
    float3 at = float3(dot(m, float3(0.55, 0.40, -0.35)), dot(m, float3(-0.50, 0.30, 0.65)), dot(m, float3(0.25, 0.60, 0.30)));
    return tamed(sin(at) * one + cos(at) * other);
}

/// The share of its swing that what hangs at `foot`, metres from the crown's base, has just now, by the crown's own six beats.
float puffAt(float3 foot, float3 sway, float3 turned) {
    float puff = smoothstep(-0.9, 0.9, standingWave(PUFFS * foot, turned, sway).x);
    return lerp(LULL, 1, puff * sqrt(puff));
}

/// `windOffset` at `m`, metres from the instance's base along the world's axes.
float3 windOffsetAt(Wind w, WindAt a, float4 r, WindJoint j, float3 m) {
    float h = max(m.y, 0.0);
    float3 o = windBend(a, r.x, h);
    float strength = a.s * a.bob * smoothstep(0.0, 0.65, h);
    float3 across = float3(w.field.z, 0, -w.field.x);
    float3 along = float3(w.field.x, 0, w.field.z);
    float3 tip = m;
    if (j.shiver != 0) {
        float3 arm = m - j.leaf;
        tip += hinge(arm, j.leaf_axis * (j.shiver * strength * min(a.bob, 0.8) / max(length(arm), 0.13)));
    }
    // Limbs bend, the more the further out: by the square of the distance from their foot, up to their length.
    if (j.swing != 0) {
        float3 arm = tip - j.twig.xyz;
        float far = length(arm);
        tip += hinge(arm, j.twig_axis * (j.swing * strength * min(far * j.twig.w, 1 / max(far, 1e-3))));
    }
    if (j.heave != 0) {
        float3 arm = tip - j.bough.xyz;
        float far = length(arm);
        float3 spin = cross(arm, along) * (LIMB_STREAM / max(far, 1e-3)) + across * (0.50 * j.waves.x) + along * (0.50 * j.waves.y) + float3(0, 0.45 * j.waves.z, 0);
        tip += hinge(arm, spin * (j.heave * strength * min(far * j.bough.w, 1 / max(far, 1e-3))));
    }
    if (j.limb <= 0) return o + (tip - m);
    // The crown's own shapes: along the wind, up and down, and about the trunk. Each is a smooth field over the crown, of which a
    // bough takes what its foot has, so that it stays on its limb, and the crown's far sides move apart. They stand, a sine and a
    // cosine that wander each by itself: a phase that grows over the crown would run through it as a wave.
    float3 foot = j.bough.w > 0 ? j.bough.xyz : m;
    float reach = length(foot.xz);
    float3 arm = foot - float3(0, max(0.0, foot.y - 0.35 * reach), 0);
    float3 wave = standingWave(foot, j.sway, j.turned);
    float3 spin = cross(arm, along) * (LIMB_STREAM / max(length(arm), 1e-3)) + across * (0.50 * wave.x) + float3(foot.z, 0, -foot.x) * (0.50 * wave.y / max(reach, 1.0)) + float3(0, 0.45 * wave.z, 0);
    // Two of the three may add up: 0.73 keeps them within BRANCH_MOST.
    spin *= 0.73 * j.limb * strength * saturate(reach / BRANCH_REACH) / max(length(arm), 3.5);
    float3 moved = cross(spin, arm);
    return o + (tip - m) + moved + 0.5 * cross(spin, moved);
}

/// Voxels do not know their bough or twig. In their place pieces of a crown, so many metres wide, go each as one, for a field that
/// changed from voxel to voxel would draw their grid apart into streaks. Where two meet they mingle.
static const float FAR_PIECE = 1.2;
/// How a piece goes as a bough and as a twig: how much finer a `standingWave` than the limbs' it takes, the share of BRANCH it
/// goes and how far it streams. Set by the leaves of the same trees drawn near by.
static const float3 FAR_BOUGH = float3(2.2, 0.23, 0.23);
static const float3 FAR_TWIG = float3(5, 0.17, 0);

/// What a far `piece` goes as FAR_BOUGH or FAR_TWIG, `like`, at beats of `kind`, where the wind moves branches by `gives` metres.
float3 farStir(Wind w, StructuredBuffer<Instance> instances, WindAt a, float gives, float3 like, uint kind, float3 piece) {
    float far = gives * like.y;
    far *= shown(a, far);
    if (far <= 0) return 0;
    uint seed = windHash(a.seed + kind);
    float3 wave = standingWave(piece * like.x, beatIn(w, instances, kind, seed).xyz, beatIn(w, instances, kind, windHash(seed)).xyz);
    return far * (wave + float3(w.field.x, 0, w.field.z) * (like.z / like.y));
}

/// `windOffset` of a far voxel `m` metres from its instance's base, along the world's axes, in `piece` of the crown.
float3 farOffset(Wind w, StructuredBuffer<Instance> instances, WindAt a, float4 r, float3 m, float3 piece) {
    // The trunk stands.
    float strength = a.s * a.bob * smoothstep(0.0, 0.65, m.y) * saturate(length(m.xz) / 2);
    float gives = r.y * BRANCH;
    WindJoint j = windJoint(w, instances, a, r, float4(0, 0, 0, 1), 1, (Feet)0);
    float held = puffAt(piece, j.sway, j.turned);
    j.limb *= held;
    return windOffsetAt(w, a, r, j, m)
        + strength * held * (farStir(w, instances, a, gives, FAR_BOUGH, 2, piece) + farStir(w, instances, a, gives, FAR_TWIG, 1, piece));
}

/// `voxelCentre` of instance `i`, `inst`, in the wind `w`: moved as the leaves it stands for are.
float3 voxelIn(Wind w, StructuredBuffer<Instance> instances, uint i, FarLevel l, Instance inst, uint position) {
    float3 p = voxelCentre(l, inst, position);
    if (w.field.y <= 0 || !any(l.wind > 0)) return p;
    WindAt a = windStood(w, instances, i, l.wind.x);
    uint own = windHash(position ^ a.seed);
    float3 piece = floor(float3(position & 1023, (position >> 10) & 1023, position >> 20) * (l.origin.w / FAR_PIECE) + 0.5 * float3(share(own, 0), share(own, 10), share(own, 20))) * FAR_PIECE;
    return p + farOffset(w, instances, a, float4(l.wind.xzw, 0), p - inst.position, piece);
}

/// The most `windOffset` moves any point of an instance at most `top` metres up its mesh's axes, for its sphere, of a
/// mesh whose materials' responses `BakedMesh.wind` bounds.
float windReach(float s, float4 mw, float top) {
    float most = s * (mw.x + mw.y) * LEAN_MOST;
    float peak = clamp(top, 0, 2 * GUST_HEIGHT);
    // What is limp goes no further than `given` lets it.
    float ends = LEAN_MOST * given(s * (mw.x + mw.y) * bendAt(max(top, 0)), max(top, 0));
    return min(most * bendAt(max(top, 0)), ends) + min(dropAt(most * bendAt(peak), peak), 0.5 * ends * ends) + s * BOB_MOST * (mw.z * BRANCH_MOST + mw.w * FLUTTER);
}

/// How often a second the fastest point goes the way it can be moved, at a response of 1: its bend's `bendAt`, its boughs'
/// and its leaves' BRANCH. Half of them go a fifth as fast or less. Not worked out from the beats, whose peaks seldom meet,
/// but measured up to 20 m/s; the wind's self-test fails where a point goes faster (shaders/windprobe.slang).
static const float3 FASTEST = float3(2.8, 15, 2.2);

/// Metres a second that `windOffset` moves nothing faster than at height `h`, at strength `s`.
float windSpeed(float s, float4 r, float h) {
    return s * (FASTEST.x * r.x * bendAt(h) + (FASTEST.y * r.y + FASTEST.z * r.z) * BRANCH);
}

/// A cluster's sphere under the wind: centre `c` in its mesh's axes times the instance's scale, radius `r`, its centre
/// `world` in world space. Moved by the bend at its centre at the middle of its mesh's bend responses (`mw`), and grown
/// by how far a point's bend can differ from that across the sphere and the responses' range (the bend grows with
/// height; its drop peaks at twice GUST_HEIGHT), and by the branches and leaves.
float4 windSphere(WindAt a, float4 mw, float3 c, float r, float3 world) {
    float l = length(a.lean);
    float h = max(c.y, 0);
    float3 moved = windBend(a, mw.x, h);
    float b_lo = a.s * bendAt(max(c.y - r, 0)) * l;
    float b_hi = a.s * bendAt(max(c.y + r, 0)) * l;
    float peak = clamp(2 * GUST_HEIGHT, max(c.y - r, 0), max(c.y + r, 0));
    float most = mw.x + mw.y;
    // Where the highest point goes, and no other further.
    float ends = l * given(most * a.s * bendAt(max(c.y + r, 0)), max(c.y + r, 0));
    float spread = min(most * (b_hi - b_lo) + mw.y * b_hi, ends) + min(most * most * dropAt(a.s * bendAt(peak) * l, peak), 0.5 * ends * ends);
    // A mesh of grass and wood in one: `a` is the wind of but one of them.
    if (mw.x - mw.y <= LIMP && most > LIMP) spread += 2 * LEAN_MOST * given(most * a.s * bendAt(max(c.y + r, 0)), max(c.y + r, 0));
    return float4(world + moved, r + spread + a.s * a.bob * (mw.z * BRANCH_MOST + mw.w * FLUTTER));
}

/// How much more error may show `d` metres away. Same as `lod.relaxed`.
float relaxed(View view, float d) {
    return 1 + min(d * view.ray_z.w, 3.0);
}

/// `error` (mesh units) projected to pixels at the nearest point of `sphere` (mesh space) on `inst`, less for what is
/// far by `View.ray_z.w`. Same arithmetic order as `lod.pixels` in src/render/lod.zig.
float pixels(View view, Instance inst, float4 sphere, float error) {
    float3 centre = inst.position + rotate(inst.rotation, sphere.xyz) * inst.scale;
    float d = max(length(centre - view.eye.xyz) - sphere.w * inst.scale, view.near);
    return error * inst.scale * view.proj_px / (d * relaxed(view, d));
}

/// A full-screen triangle from vertex indices 0, 1 and 2.
float4 fullScreen(uint vid) {
    return float4(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0, 0, 1);
}

/// Perspective-correct barycentric coordinates at one pixel, and how they change one pixel right and one down.
struct Barycentrics {
    float3 at;
    float3 dx;
    float3 dy;
};

/// `c0`, `c1`, `c2` are the triangle's corners in clip space, `ndc` the pixel centre in normalised device
/// coordinates, `size` the surface in pixels.
Barycentrics barycentrics(float4 c0, float4 c1, float4 c2, float2 ndc, float2 size) {
    float3 inv_w = 1 / float3(c0.w, c1.w, c2.w);
    float2 p0 = c0.xy * inv_w.x;
    float2 p1 = c1.xy * inv_w.y;
    float2 p2 = c2.xy * inv_w.z;
    float2 a = p2 - p1;
    float2 b = p0 - p1;
    float inv_det = 1 / (a.x * b.y - a.y * b.x);
    // Each corner's weight divided by its w is linear in screen space; these are its slopes per NDC unit.
    float3 ddx = float3(p1.y - p2.y, p2.y - p0.y, p0.y - p1.y) * inv_det * inv_w;
    float3 ddy = float3(p2.x - p1.x, p0.x - p2.x, p1.x - p0.x) * inv_det * inv_w;
    float ddx_sum = ddx.x + ddx.y + ddx.z;
    float ddy_sum = ddy.x + ddy.y + ddy.z;
    float2 d = ndc - p0;
    float interp_inv_w = inv_w.x + d.x * ddx_sum + d.y * ddy_sum;
    float interp_w = 1 / interp_inv_w;
    float3 w_at = float3(inv_w.x, 0, 0) + d.x * ddx + d.y * ddy;
    Barycentrics o;
    o.at = interp_w * w_at;
    // One pixel is 2 / size NDC units, and NDC y runs up while pixels run down.
    float2 pixel = float2(2, -2) / size;
    ddx *= pixel.x;
    ddy *= pixel.y;
    ddx_sum *= pixel.x;
    ddy_sum *= pixel.y;
    o.dx = (w_at + ddx) / (interp_inv_w + ddx_sum) - o.at;
    o.dy = (w_at + ddy) / (interp_inv_w + ddy_sum) - o.at;
    return o;
}

/// From the eye through normalised device coordinates `ndc`, as long as makes near over depth times it the place seen there.
float3 viewWay(View view, float2 ndc) {
    float wide = wideOf(view.view_proj);
    float3 way = view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz;
    return lensRay(wide, view.view_proj[3].xyz, way);
}

/// The unit view ray through the pixel whose centre is at `pixel` (SV_Position.xy).
float3 viewRay(View view, float2 pixel) {
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    return normalize(viewWay(view, ndc));
}

/// What one ground layer grows (src/render/grass.zig), the same index as its ground layer.
struct GrassLayer {
    float4 colour; // rgb the blades' colour, linear; a their mean height, metres
    float4 far; // rgb the ground layer's mean colour, which blades turn to where grass ends; a blades a square metre near, 0 for none
    float4 flowers; // x is an optional flower density plane; y selects rosettes, z marks non-growing ground, w a sward of several species
};

/// Grass, for shaders/grassgen.slang, grass.slang and contact.slang; mirrored by `grass.Params`.
struct Grass {
    GrassLayer layers[8];
    float4 sun; // xyz towards the sun; w 1 when a layer is mixed
    uint4 first; // where each level's blades start in the blade buffer, then where the last level's end
    uint layer_count; // ground layers
    uint batch; // blades a drawn instance
    float tile; // metres a side of a tile, one workgroup of generation
    float near; // metres within which every layer grows its full density, and blades keep their width
    float density; // the most blades a square metre any layer grows: what a tile's candidates are counted at
    float radius; // where grass ends, metres from the eye, scaled by the projection
    float lod1; // where blades turn from the first level to the second, and the second to the third, likewise
    float lod2;
    float4 wind; // xz the wind's direction, for the variants with WIND
};

/// The top byte stores displacement along the wind relative to height.
static const float GRASS_SWAY = 0.9;

/// What a blade is. Plain ones alone make the simple sward; the last four are the species of a mixed one.
static const uint BLADE_LEAF = 1;
static const uint BLADE_FLOWER = 2;
static const uint BLADE_ROSETTE = 3;
static const uint BLADE_LONG = 4; // broad, arching out of its tussock: most of the sward
static const uint BLADE_STALK = 5; // stiff, in seed
static const uint BLADE_TURF = 6; // short, pale and soft, in patches
static const uint BLADE_FINE = 7; // thin, falling any way

/// A blade's last word: height in 2 mm (10 bits), facing (6), shelter (2), layer (3), variant (3) and wind lean (8).
float bladeHeight(uint w) { return float(w & 1023) * 0.002; }
float bladeAngle(uint w) { return float((w >> 10) & 63) * (2 * PI / 64); }
uint bladeVariant(uint w) { return (w >> 21) & 7; }

float bladeBend(uint4 b) {
    uint variant = bladeVariant(b.w);
    float h = hash01(b.xz, 12);
    if (variant == BLADE_LONG) return 0.56 + 0.40 * h;
    if (variant == BLADE_STALK) return 0.06 + 0.20 * h;
    if (variant == BLADE_TURF) return 0.40 + 0.45 * h;
    if (variant == BLADE_FINE) return 0.34 + 0.56 * h;
    // Exclude the time-dependent lean and distance-dependent height from the seed.
    if (variant == BLADE_ROSETTE) return 0.62 + 0.28 * hash01(uint2(b.x, (b.w >> 10) & 63), 44);
    float bend = 0.21 + 0.57 * h;
    if (variant == BLADE_LEAF) bend += 0.22;
    if (variant == BLADE_FLOWER) bend *= 0.4;
    return bend;
}

float3 bladeTip(float2 rest, float2 push) {
    float2 v = rest + push;
    float len = length(v);
    float bend = min(len, 0.9);
    float2 tip = v * (bend / max(len, 1e-6));
    return float3(tip.x, 1 - 0.5 * bend, tip.y);
}

/// How far a blade gives way, by its kind, itself and its shelter.
float grassFlex(uint4 b) {
    uint kind = bladeVariant(b.w);
    float flex = kind == BLADE_ROSETTE ? 0.12 : (kind == BLADE_FLOWER || kind == BLADE_STALK ? 0.62 : 1.0);
    flex *= 0.7 + 0.6 * hash01(b.xz, 37);
    return flex * (1 - 0.24 * float((b.w >> 16) & 3));
}

uint grassSway(Wind w, uint4 b) {
    float3 root = asfloat(b.xyz);
    float strength = w.field.y;
    if (strength <= 0) return 0;
    float flutter = valueNoise((root.xz - w.drift.xy * 0.5) / 0.625, 2048);
    float flex = grassFlex(b);
    float pressure = grassPress(w, root.xz, 2 * flutter - 1);
    return uint(saturate(strength * flex * pressure / GRASS_SWAY) * 255 + 0.5);
}

/// Of the grass's radius, the last share over which blades shrink to nothing.
static const float GRASS_SHRINK = 0.25;
static const float GRASS_THIN = 0.7;

/// Of the blades `d` metres from the eye, the share kept past the second level's end, each the wider for those
/// left out, so the far level draws fewer triangles for the same cover; fewer still in a mixed sward, which is drawn farther.
float grassKept(Grass g, float d) {
    return lerp(1, GRASS_THIN, smoothstep(g.lod2, 2 * g.lod2, d)) * lerp(1, 0.4, g.sun.w * smoothstep(2.5 * g.lod2, 6 * g.lod2, d));
}

/// How far a blade `d` metres from the eye has turned to the ground's look, 0 to 1: the ground layer's colour, the
/// ground's normal and its light (no contact shadow), over the outer part, so blades look like the ground before
/// they shrink and show it, and stay blades until then.
float grassBlend(Grass g, float d) {
    return smoothstep(0.6 * g.radius, 0.97 * g.radius, d);
}

/// The indirect light's clipmap (src/render/gi.zig): GI_LEVELS levels of GI_DIM cells, level L's 2^L metres a side,
/// each cell a float4 of the light it scatters (rgb) and its extinction per metre (a). A cell's place in its level's
/// storage is its world cell coordinates modulo GI_DIM, so a level that moves keeps the cells it still holds.
static const uint GI_LEVELS = 6;
static const int3 GI_DIM = int3(64, 32, 64);
static const uint GI_CELLS = 64 * 32 * 64;
/// Texels of the gathered light (src/render/gi.zig), and its column where with light indoors the reflections beside it start.
#ifdef WIDE_LIGHT
static const int2 GI_SIZE = int2(5120, 1440);
#else
static const int2 GI_SIZE = int2(1920, 640);
#endif
static const int GI_GLOSS = GI_SIZE.x / 2;
/// Of a new frame's light, the share blended into the history: about 16 frames'.
static const float HISTORY_BLEND = 1.0 / 16;
/// The alpha past which one ray no longer tells what a surface mirrors, and it takes the average of many.
static const float GLOSS_SPREAD = 0.012;
/// Of a new frame's reflection, the share blended into the history at least.
static const float GLOSS_BLEND = 1.0 / 10;
/// Texels a surface blurs what it mirrors by, from which its reflection is blended with those about it as much as ever.
static const float GLOSS_WIDEST = 7.65;

/// How wide a smooth surface blurs what it mirrors, as a share of GLOSS_WIDEST: half its rays land within that. `alpha` is its roughness squared, times the cosine it is seen at, `reach` how far off it finds what it mirrors,
/// `dist` how far it is from the eye, `bend` how much it turns in a metre, `texel` how far one is from the next, in radians.
float glossBlur(float alpha, float reach, float dist, float bend, float texel) {
    float turn = 2 * bend * dist * texel; // of the way it looks, from one texel to the next
    float blur = 2 * alpha / (texel * (1 + dist / max(reach, 1e-6)) + turn);
    // On a thin pipe one ray does not tell what a texel mirrors, and it would sparkle (`giGloss` in shaders/sky.slang).
    return lerp(min(blur / GLOSS_WIDEST, 1), 1, smoothstep(0.04, 0.12, turn));
}

/// How much of the blending with the texels about it and with the past a reflection gets that is `blur` wide (`glossBlur`): 0
/// for a mirror, so that it stays sharp, and else what blends it over a third of its own blur. The square of that width is
/// 2 s + 4.5 s^2, as the blended one is the next frame's past (shaders/glosstest.slang).
float glossShare(float blur) {
    float third = blur * GLOSS_WIDEST / 3;
    return min((sqrt(4 + 18 * third * third) - 2) / 9, 1);
}

/// Of the past, and of each texel next to one along an axis against its own, what share `s` (`glossShare`) takes.
float glossPast(float s) {
    float h = s * (1 / GLOSS_BLEND - 1);
    return h / (1 + h);
}

float glossBeside(float s) {
    return s / (4 - 2 * s);
}

/// Light with a share kept in its signs, in sevenths, rounded up or down by `chance`; and that share.
float3 withShare(float3 light, float share, float chance) {
    uint level = uint(7 * share + chance);
    return asfloat(asuint(light) | uint3(level & 1, level >> 1 & 1, level >> 2) << 31);
}

float shareIn(float3 light) {
    return dot(float3(asuint(light) >> 31), float3(1, 2, 4)) / 7;
}

/// Of what stands close by, how much it darkens the light of a surface, 0 to 1, from the means over places on it: `y` of their
/// light, `left` of the share they have left open (`unfolded` in shaders/gi.slang), of its square and of its product with the
/// light. Under a dark thing the light goes with that share; next to a wall as bright as itself it does not change.
float foldShare(float3 left, float y) {
    // The line through light over share, and with too little spread to tell, the one on which nothing comes back.
    float most = y / max(left.x, 0.2);
    float slope = clamp((left.z - left.x * y + 0.001 * most) / (left.y - left.x * left.x + 0.001), 0, most);
    return slope / max(y + slope * (1 - left.x), 1e-6);
}

/// Skin shines twice (Graham et al. 2013): its own rough surface, and from this share of it, the more the smoother it is, the
/// film of oil or water on that, whose shine is 0.3 as wide.
float filmShare(float roughness) { return clamp(1.15 - 2.1 * roughness, 0.15, 0.6); }

/// Of the light about a crown, what leaves deep in it get.
static const float DEEP_LEAF = 0.19;
/// Where below the reflections the lookouts' light lies (shaders/lookouts.slang), 2 by 2 texels each, a tile's second ones below its first.
static const int2 GI_LOOKS = int2(1024, GI_SIZE.y);

/// The indirect light's passes' and the shading's: mirrored by `shared.Gi`.
/// Of the tone pass (shaders/tone.slang) and the exposure meter (shaders/meter.slang).
struct Tone {
    float exposure; // `Environment.exposureScale()` times `light_unit`
    uint curve; // `ToneCurve` in src/render/environment.zig: 0 AgX, 1 ACES fitted, 2 and 3 AgX with contrast, 4 the eye's cones, 5 none
    float follow; // `Environment.follow_scene`, or 0 with the renderer's meter off
    float rate; // of the meter's new reading, the share taken this frame
    float most; // `Environment.follow_most`
    float regain; // `Taa.worn` in src/render/taa.zig; 0 without its history, or with a shutter, which softens what moves
    uint _pad0, _pad1;
};

/// What the lens's passes and the tone pass's variant with LENS get: mirrored by `shared.Lens`.
struct Lens {
    // An output pixel's view ray is ray_z + x ray_x + y ray_y, x and y from -1 to 1 with y up.
    float4 ray_x; // w: spray on the lens
    float4 ray_y; // w: seconds
    float4 ray_z;
    float4 sun; // xyz: unit vector towards it, w: what its disc's luminance is in the scene
    float4 sun_glare; // rgb: its light spread by the glare, times the angle's square; w: the share seen through cloud outside the frame
    float4 sun_at; // xy: its centre in the frame, 0 to 1 with y down; zw: its disc's radius there
    float4 mix_r; // the grade's, rgb; w its saturation
    float4 mix_g; // w: the radius of the lens's drops out of focus, of the picture's height
    float4 mix_b; // w: how unlike those are
    float4 slope;
    float4 offset;
    float4 power;
    float4 white; // rgb: the white balance; w: how much the camera sharpens
    float sun_rate; // of the sun's visibility, the share taken this frame
    float glare;
    // The radius of a point's disc is blur * (reversed depth - sharp) pixels of half the scene's size, positive nearer
    // than the sharp distance, at most blur_most either way.
    float blur;
    float sharp;
    float blur_most;
    float softness; // pixels, at the centre and in the corners
    float corner_softness;
    float vignette;
    float grain;
    float grain_cell; // pixels
    uint frame;
    float blur_follow; // the share of itself a blurred frame keeps through the anti-aliasing
    float4 eyes; // `Environment.eyes`: what is kept of bright and of dark regions' distance from the middle, the share of dim light's colour taken out, and the share of this frame's regions taken; all 0 without
    float4 bend; // x: the share by which the corners are drawn smaller, y: the square of the width over the height; z: the share of a frame's motion the shutter sees, w: half the longest smear, in the scene's pixels
};

/// Where the glass bends this point's light from (-1 to 1, y up): the corners stay, the middle is drawn larger. `Lens.bend`.
float2 unbent(float4 bend, float2 ndc) {
    return ndc * (1 + bend.x * ((ndc.x * ndc.x * bend.y + ndc.y * ndc.y) / (1 + bend.y) - 1));
}

struct Gi {
    float4x4 last_view_proj; // last jittered projection from eye-relative coordinates
    float4 last_eye; // xyz; w 1 where leaves too lose light to what stands close by
    int4 origin[GI_LEVELS]; // xyz each level's cell (0, 0, 0) in its world cells, as last built; w 1 once built
    int4 old_origin; // level `level`'s before this frame's build; w 0 when it is built whole
    float4 planes[6]; // the frame's view, as `View.planes`: the build lights by the sun's cascades only what it sees
    float4 furnace; // the self-test's: rgb a uniform radiance standing for the sky, with no sun; a 1 for every cell's light that too, 2 for albedos as they are, 0 off
    float2 size; // gathered texels in use
    float2 scene; // the scene's pixels
    uint factor; // scene pixels per gathered texel along each axis
    uint frame; // steps each pixel's cone rotation
    uint level; // built this frame
    uint history; // 1 when the gathered history is the last frame's, 2 when that is but the last picture is no light (`--show`)
    uint cones; // per side gathered
    uint bounce; // 1 to add the light gathered at a cell to what it scatters
    uint ground; // 1 with a terrain, which `cs_inject` reads
    uint on; // 1 when shading reads the gathered light, 2 when reflections stand beside it too, 3 when rays found it, which see every leaf
    uint screen_bounce;
    float inverse_world;
    float2 jitter; // current scene sample offset in pixels
    int4 probe_origin; // xyz first probe in cells two of the finest wide, w 1 for the shading and the fog, 2 for the fog alone, 0 for none
    float4 cell; // x metres a side of the finest level's cells, y 1 / x, z how far off rays find the light out of doors, 0 indoors
    uint tile; // least pixels along each side of a lookout's tile
    uint turns; // frames in which a lookout looks each of its ways once
    uint lines; // each pixel looks along for folds
    uint gloss_factor; // scene pixels per texel of the reflections along each axis
    int2 at; // the pixel of a gathered texel's square it is gathered for, and the last frame's
    int2 last_at;
    uint leaf_folds; // 1 where leaves too lose light to what stands close by
    uint moved; // instances that have moved since the last frame
};

/// How much of the light `dist` from the eye rays found, where they find any: out of doors none past their reach.
float raysFind(Gi g, float dist) {
    return g.cell.z == 0 ? 1 : 1 - smoothstep(0.7, 1, dist / g.cell.z);
}

/// Pixels of the scene along each side of a lookout's tile (shaders/lookouts.slang), and how many tiles there are; mirrored
/// by src/render/lookouts.zig.
uint lookTile(Gi g) {
    return uint(max(float(g.tile), max(ceil(g.scene.x / 160), ceil(g.scene.y / 90))));
}

uint2 lookGrid(Gi g) {
    return uint2(ceil(g.scene / float(lookTile(g))));
}

/// A frame around unit `n`.
void basis(float3 n, out float3 t, out float3 b) {
    t = normalize(cross(abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), n));
    b = cross(n, t);
}

float luminance(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

/// A unit vector folded into two numbers, and back.
float2 packUnit(float3 n) {
    n /= abs(n.x) + abs(n.y) + abs(n.z);
    return n.z >= 0 ? n.xy : (1 - abs(n.yx)) * float2(n.x < 0 ? -1 : 1, n.y < 0 ? -1 : 1);
}

float3 unpackUnit(float2 e) {
    float3 n = float3(e, 1 - abs(e.x) - abs(e.y));
    if (n.z < 0) n.xy = (1 - abs(n.yx)) * float2(n.x < 0 ? -1 : 1, n.y < 0 ? -1 : 1);
    return normalize(n);
}

/// The light about a lookout: on a face turned as it stands, on one turned right away, and on those turned along the two other
/// axes of its `basis` and against each; then how it grows as a face leans towards either. After Valve's ambient cube
/// (McTaggart 2004), which can neither go below nothing nor give a face a share of a window behind it, as a few spherical
/// harmonics do: beside a dim wall that share is more than all the rest. The slopes are what bumps in a surface show by.
struct Sides {
    float3 on[6];
    float3 slope[2];
};

/// The axes of the sides of a lookout that stands facing unit `own`.
float3x3 sideAxes(float3 own) {
    float3 t, b;
    basis(own, t, b);
    return float3x3(own, t, b);
}

/// The irradiance on a face turned to unit `n`.
float3 sidesOn(Sides s, float3x3 axes, float3 n) {
    float3 c = mul(axes, n);
    // Not by a computed index: that has the array kept in memory, a millisecond a frame on Apple's chips.
    float3 e = c.x * c.x * (c.x < 0 ? s.on[1] : s.on[0]) + c.y * c.y * (c.y < 0 ? s.on[3] : s.on[2]) + c.z * c.z * (c.z < 0 ? s.on[5] : s.on[4]);
    // Far from the lookout's own way the slopes take off more than there is.
    return max(e + max(c.x, 0) * (c.y * s.slope[0] + c.z * s.slope[1]), 0.25 * e);
}

/// value noise on a lattice of `period` cells, 0 to 1, smooth.
float hashCell(int2 c, uint period, uint salt) {
    uint2 p = cellOf(c, period);
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0;
}

float valueNoise(float2 p, uint period, uint salt) {
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * (3 - 2 * f);
    int2 c = int2(i);
    float a = hashCell(c, period, salt);
    float b = hashCell(c + int2(1, 0), period, salt);
    float d = hashCell(c + int2(0, 1), period, salt);
    float e = hashCell(c + int2(1, 1), period, salt);
    return lerp(lerp(a, b, f.x), lerp(d, e, f.x), f.y);
}

/// The light a meadow's tussocks and the hollows between them keep, about 1 on average: the blades and the ground that
/// takes over from them agree on it. A simple sward is far more even: photographs of such meadows vary by a tenth over one to two metres.
float tussock(float2 p, bool mixed) {
    return 1 + (mixed ? 1.08 : 0.45) * (-0.5 + smoothstep(0.22, 0.78, 0.65 * valueNoise(p * 0.8, 4096, 47) + 0.35 * valueNoise(p * 1.9, 4096, 48)));
}

/// The light a mixed sward keeps `d` metres away: deep and open near, it closes into a lit surface far off.
float swardDepth(float d) {
    return lerp(0.80, 1, smoothstep(80, 260, d));
}

/// 0 where the flowers of a valley are orange, 1 where they are cream and stand taller.
float flowerValley(float2 p) {
    return smoothstep(0.25, 0.75, 0.5 + 0.5 * sin(dot(p, float2(0.00042, -0.00042))));
}

/// Whether the flower rooted at `p` is a tan seed plume, which grow in stands in the cream valleys of a simple sward.
bool seedPlume(float2 p) {
    return flowerValley(p) > 0.5 && hash01(asuint(p), 14) > 0.35 && valueNoise(p * 0.23, 4096, 49) > 0.78;
}

// Wind-blown soil breaks up the border of a non-growing material.
// Terrain and grass generation must agree on the same world-space edge.
float bareCover(float2 p, float weight) {
    return smoothstep(0.14, 0.46, weight + 0.16 * (valueNoise(p * 2, 1024, 136) - 0.5));
}

/// Mirrored by `panes.Row` in src/render/panes.zig.
struct Pane {
    float4 corner; // w sheets of glass
    float4 across; // w the most its dirt covers
    float4 up; // w the share of light the wires of an insect screen over it stop, seen straight on
    float4 map; // where the corner lies on the dirt map, and how far across and up reach
};

/// Of light that comes at cosine `slant` on `sheets` of glass, one behind the other, the share they mirror: both faces of
/// each (Schlick 1994), with what goes to and fro between them.
float paneMirrors(float sheets, float slant) {
    float f = 0.042 + 0.958 * pow(1 - slant, 5);
    float faces = 2 * sheets;
    return faces * f / (1 + (faces - 1) * f);
}

/// The share of it that gets past the wires of an insect screen that stop `share` of light straight on: aslant they close up.
float screenPasses(float share, float slant) {
    return pow(1 - share, 1 / max(slant, 0.12));
}

/// Towards `eye`.
float3 facing(Pane p, float3 eye) {
    float3 n = normalize(cross(p.across.xyz, p.up.xyz));
    return dot(eye - p.corner.xyz, n) < 0 ? -n : n;
}

/// A corner of the two triangles that cover a pane, for a pass that finds what it mirrors.
struct MirrorOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    nointerpolation uint pane : PANE;

    __init(View view, StructuredBuffer<Pane> panes, uint vid) {
        static const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
        pane = vid / 6;
        Pane p = panes[pane];
        world = p.corner.xyz + corners[vid % 6].x * p.across.xyz + corners[vid % 6].y * p.up.xyz;
        position = projectRelative(view, world - view.eye.xyz);
    }
};

/// The share of light per steradian that air sends at cosine `c` from the way it went, `g` leaning it forward (Henyey and
/// Greenstein 1941).
float hgPhase(float g, float c) {
    return (1 - g * g) / (4 * PI * pow(1 + g * g - 2 * g * c, 1.5));
}
