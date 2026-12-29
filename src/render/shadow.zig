//! The sun's shadows: four square cascades around the camera in the sun's plane, as wide as `Settings.reach` says, each a
//! layer of one depth array, and the terrain's shadow heights in a fifth. A sixth holds what the camera sees of shadows
//! finer than those (`Settings.contact`). Shading reads them in shaders/shadow.slang.
//!
//! Casters are the geometry stream's, picked by the camera's own selection (shaders/select.slang) from an eye
//! `sun_distance` up the sun, so its error is in shadow texels, `error_texels` of them, and drawn depth only, the
//! alpha-tested lists keeping their alpha test. Voxel splats are drawn 2 to 4 texels wide. A cascade keeps only
//! casters whose sphere, swept `sweep_metres` down the sun, reaches the camera's view, a little widened, and
//! skips those wholly inside the finer cascade's square, whose receivers never read it.
//!
//! A cascade is redrawn only when its centre, snapped to a fifteenth of its radius, the sun, the world, or the
//! camera's view past the widened region moves, at most one a frame; the first frame draws all four. What has been
//! moved (`shared.moves`) is left out of that: it is drawn over a copy of the rest whenever it goes on. The
//! terrain is not drawn into the cascades: its heights are swept into the fifth layer when the sun moves
//! (shaders/terrainshadow.slang). Under wind the finest is drawn every frame and the others in turn, each once its casters
//! may have gone half a texel; `Params.winds` tells what each was drawn in. A caster's depth has its lowest bit set if it
//! gives way to the wind, which rays leave to these.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const baked = @import("baked");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const Terrain = @import("terrain.zig").Terrain;
const Environment = @import("environment.zig").Environment;
const wind = @import("wind.zig");

/// Mirrored by shaders/shadow.slang's CASCADES.
pub const cascade_count = 4;
/// Texels a side of every layer.
pub const resolution = 2048;
/// Metres either side of the eye that the finest cascade and the widest reach before they grow by a snap step.
pub const Reach = struct {
    near: f32 = 12,
    far: f32 = 1000,

    /// Cascade `k`'s: from `near` to `far` in equal ratios.
    pub fn radius(r: Reach, k: usize) f32 {
        return r.near * std.math.pow(f32, r.far / r.near, @as(f32, @floatFromInt(k)) / (cascade_count - 1));
    }
};
/// A cascade's centre moves in steps of this share of its radius.
/// 64 texels of a square that is a step wider than its radius: whole ones, so an edge keeps its steps as the square moves on.
const snap = 1.0 / 15.0;
const error_texels = 4;
/// The width the voxel selection takes for a pixel: it picks voxels of one to two, so splats of 2 to 4 texels.
const voxel_texels = 2;
/// Metres from each square's centre to the eye casters are selected from.
const sun_distance = 1e5;
/// How high above what it shades a caster is kept for, metres.
const sweep_metres = 60;
/// The region casters are kept for is the camera's view with its tangents this share wider, from a snap step
/// behind the eye, so a kept cascade outlasts small turns and steps. The near ones, whose few casters cost little, outlast
/// the frames in which the others have their turns.
const turn_margin = [cascade_count]f32{ 0.4, 0.4, 0.1, 0.1 };
/// Texels shading keeps from a cascade's edge: shaders/shadow.slang's EDGE.
const edge_texels = 7;
/// Pairs each of a cascade's four lists keeps.
const pair_capacity = 1 << 18;
/// Below this sine of its elevation the sun casts no shadow: it barely lights anything, and depth along it grows
/// without end.
const lowest_sun = 0.02;
/// Without a terrain, casters are kept between these heights, metres; with one, `below` under its lowest ground
/// to `above` over its highest.
const no_ground = .{ -100, 1000 };
const below = 2;
const above = 40;

pub const Settings = struct {
    enabled: bool = true,
    /// Spend a tighter error budget on the two closest shadow cascades.
    fine_casters: bool = false,
    /// Halve both and shadows are twice as fine and reach half as far; less for `near` alone and only those by the eye are.
    reach: Reach = .{},
    /// Keeps each cascade until what it was drawn for moves, drawing at most one a frame, and what moves apart from the
    /// rest; off, all of all four every frame.
    cache: bool = true,
    /// Shadows of a hand's breadth and less, near the eye, from the depth buffer: a board's lip, blades of grass
    /// (shaders/nearshadow.slang). Off, they are left out, as nothing coarser shows them.
    contact: bool = false,
    /// What a gap, a fold or a foot on the floor leaves of the light about them, from the depth buffer (shaders/folds.slang):
    /// with light indoors (`gi.Settings.rooms`), which is found from cells too wide for it.
    folds: bool = true,
    /// Edges that blur with the way to what casts them, as the sun's width has it: sharp under a chair, soft under a tree.
    /// Off, all blur alike.
    soft: bool = false,
    /// With `soft`: how many times as wide as the sun the light is, for a lamp that stands in for it.
    wide: f32 = 1,
    /// Texels that casters may go in the wind before their cascade is drawn again. Half a texel is
    /// every frame or two in a breeze; two, 25 mm by the eye, are lost in the soft edge of a crown's shadow, and
    /// past half a texel none is drawn more than every second frame for it. `App.setQuality` sets it.
    behind: f32 = 0.5,
};

/// What is drawn in place of the picture (`Renderer.show`), to find the part a fault comes from. All but the first two are without
/// print, lens and tone curve, and from `colour` on without the air: `direct` and `indirect` and the air add up to `plain`.
/// Water, glass and smoke draw over them as ever.
pub const Show = enum(u32) {
    picture,
    /// The picture with the sun's light tinted by the cascade that shadows it: red, green, blue, yellow from the finest, white past them.
    cascades,
    plain,
    /// The materials' own colours, unlit.
    colour,
    /// In the world, each axis from -1 to 1 as 0 to 1 of a display value.
    normals,
    roughness,
    /// log2(1 + metres) / 16 as a display value.
    depth,
    /// The light on it all as if of one matt grey that sends back half.
    clay,
    /// What the sun and the lamps light, and what all else does.
    direct,
    indirect,
};

/// Mirrors `ShadowParams` in shaders/sky.slang.
pub const Params = extern struct {
    proj: [cascade_count][4][4]f32 = @splat(@splat(@splat(0))),
    /// Metres per texel, metres of depth, 1 / texels a side, unused.
    cascade: [cascade_count][4]f32 = @splat(@splat(0)),
    /// The terrain's layer: world x and z of its corner, metres per texel, texels a side.
    ground: [4]f32 = @splat(0),
    /// The height at depth 0, depth per metre, metres added to a receiver's height, unused.
    ground_depth: [4]f32 = @splat(0),
    screen: [2]f32 = .{ 1, 1 },
    count: u32 = 0,
    terrain: u32 = 0,
    show: Show = .picture,
    /// From `Taa`: turns the filter's disc anew each frame, so its taps resolve over time; 0 without it.
    frame: u32 = 0,
    /// Pixels of the scene, along each side, to a texel of the near shadows' layer; 0 without them.
    near: u32 = 0,
    soft: f32 = 0,
    /// 1 when that layer holds what hides the sun close by, 2 when rays found it (gi.zig), and what hides the light about.
    contact: u32 = 0,
    folds: u32 = 0,
    /// How much of the light about is the game's baked one (bakedlight.zig).
    baked: f32 = 0,
    /// 1 when a thick cloud near by (plume.zig) shades by its map, and the rows to that.
    veiled: u32 = 0,
    /// What each cascade's casters stood in when it was drawn.
    winds: [cascade_count]shared.Wind = @splat(.{}),
    veil: [3][4]f32 = @splat(@splat(0)),
    glow: [4]f32 = @splat(0),
};

/// Mirrors `Sweep` in shaders/terrainshadow.slang.
pub const Sweep = extern struct {
    origin: [2]f32,
    texel: f32,
    n: u32,
    dir: [2]f32,
    fall: f32,
    lines: u32,
    base: f32,
    per_metre: f32,
    _pad: [2]u32 = @splat(0),
};

/// What every pipeline that shades binds after the sky's own: `Params`, the depth array and its compare sampler.
pub const bindings = [_]gpu.Binding{ .uniform, .texture, .sampler };

/// The shadows as shading reads them; the sky's, so they come with its resources.
pub const Maps = struct {
    params: gpu.Buffer,
    /// `depth32_float`: a layer per cascade, then the terrain's, then the near shadows'.
    depth: gpu.Texture,
    compare: gpu.Sampler,

    pub fn init(d: *gpu.Device) !Maps {
        const m: Maps = .{
            .params = try d.createBuffer(.{ .size = @sizeOf(Params), .usage = .{ .uniform = true, .copy_dst = true } }),
            .depth = try d.createTexture(.{ .width = resolution, .height = resolution, .dimension = .@"2d_array", .layers = cascade_count + 2, .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } }),
            .compare = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge, .compare = .greater_equal }),
        };
        d.writeBuffer(m.params, 0, std.mem.asBytes(&Params{}));
        return m;
    }

    pub fn resources(m: *const Maps) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = m.params }, .{ .texture = m.depth }, .{ .sampler = m.compare } };
    }
};

/// One cascade's square in the sun's plane.
pub const Square = struct {
    /// Orthographic: x and y -1 to 1 across the square, z 0 to 1 across its depth, 1 nearest the sun.
    view_proj: math.Mat4,
    /// Along `x` and `y`, the plane's axes; metres.
    centre: [2]f32,
    /// Half width, metres.
    radius: f32,
    texel: f32,
    /// Metres of depth.
    depth: f32,
    x: math.Vec3,
    y: math.Vec3,
};

/// Cascade `k`'s square for the sun towards unit `l` around `eye`, its depth spanning casters from height `low` to
/// `high` over the whole square. The centre snaps to steps of `snap` times the radius, and the square is a step wider
/// than the radius, so the eye's surroundings stay inside it.
pub fn square(l: math.Vec3, eye: math.Vec3, k: usize, reach: Reach, low: f32, high: f32) Square {
    const x = math.normalize(math.cross(if (@abs(l[0]) + @abs(l[2]) > 1e-6) .{ 0, 1, 0 } else .{ 0, 0, 1 }, l));
    const y = math.cross(l, x);
    const step = reach.radius(k) * snap;
    const centre: [2]f32 = .{ @round(math.dot(eye, x) / step) * step, @round(math.dot(eye, y) / step) * step };
    const r = reach.radius(k) + step;
    // Distance along l from the plane through the origin, of the square's corners at the lowest and highest heights.
    var near: f32 = -std.math.inf(f32);
    var far: f32 = std.math.inf(f32);
    for ([_]f32{ -1, 1 }) |sa| for ([_]f32{ -1, 1 }) |sb| {
        const plane = (centre[0] + sa * r) * x[1] + (centre[1] + sb * r) * y[1];
        far = @min(far, (low - plane) / l[1]);
        near = @max(near, (high - plane) / l[1]);
    };
    const depth = near - far;
    const rows = [3][4]f32{
        .{ x[0] / r, x[1] / r, x[2] / r, -centre[0] / r },
        .{ y[0] / r, y[1] / r, y[2] / r, -centre[1] / r },
        .{ l[0] / depth, l[1] / depth, l[2] / depth, -far / depth },
    };
    var m: math.Mat4 = undefined;
    for (&m, 0..) |*column, j| column.* = .{ rows[0][j], rows[1][j], rows[2][j], if (j == 3) 1 else 0 };
    return .{ .view_proj = m, .centre = centre, .radius = r, .texel = 2 * r / resolution, .depth = depth, .x = x, .y = y };
}

/// The planes, as `math.frustumPlanes` gives them, of the region casters are kept for: `view`'s frustum with its
/// tangents `margin` wider, its apex `back` metres behind the eye.
fn region(view: render.View, back: f32, margin: f32) [6]math.Vec4 {
    // No planes bound what a wide lens sees.
    if (view.wide() != 0) return render.everywhere;
    const f = view.ray[2];
    const apex = view.lod.eye - f * splat(back);
    const c = corners(view, 1 + margin);
    var planes: [6]math.Vec4 = undefined;
    for (planes[0..4], 0..) |*p, i| {
        const n = math.normalize(math.cross(c[i], c[(i + 1) % 4]));
        const inward = if (math.dot(n, f) < 0) -n else n;
        p.* = .{ inward[0], inward[1], inward[2], -math.dot(inward, apex) };
    }
    planes[4] = .{ f[0], f[1], f[2], -math.dot(f, apex) };
    planes[5] = .{ 0, 0, 0, 1 };
    return planes;
}

/// `view`'s corner rays, in order around, with tangents `widen` times its own.
fn corners(view: render.View, widen: f32) [4]math.Vec3 {
    const a = view.ray[0] * splat(widen);
    const b = view.ray[1] * splat(widen);
    const f = view.ray[2];
    return .{ f + a + b, f - a + b, f - a - b, f + a - b };
}

/// The wind the casters stand in: none where nothing answers it, so that their cascades are kept.
fn blowing(r: *const render.Renderer) shared.Wind {
    if (wind.on(r.wind_now)) for (r.wind.items) |mesh| for (mesh) |response| if (response.moves()) return r.wind_now;
    return .{};
}

/// Whether all `view` sees lies inside `planes`, a `region`.
fn holds(planes: [6]math.Vec4, view: render.View) bool {
    if (view.wide() != 0) return std.meta.eql(planes, render.everywhere);
    for (planes[0..5]) |p| if (math.dot(math.xyz(p), view.lod.eye) + p[3] < 0) return false;
    for (planes[0..4]) |p| for (corners(view, 1)) |c| if (math.dot(math.xyz(p), c) < 0) return false;
    return true;
}

/// What a cascade's last draw found, from its `shared.Counts`.
pub const Stats = struct {
    instances: u32 = 0,
    pairs: u32 = 0,
    triangles: u64 = 0,
    far_instances: u32 = 0,
    splats: u64 = 0,
    overflow: bool = false,

    pub fn of(counts: shared.Counts) Stats {
        var s: Stats = .{ .instances = counts.instances };
        for (counts.lists[0..render.list_count]) |a| {
            s.pairs += a.draw.instance_count;
            s.triangles += a.triangles;
            s.overflow = s.overflow or a.pairs > pair_capacity;
        }
        for (counts.far[0..shared.far_slots]) |a| {
            s.far_instances += a.draw.instance_count;
            s.splats += @as(u64, a.draw.instance_count) * (a.draw.index_count / 3);
        }
        return s;
    }
};

/// The passes that draw the shadows, between the camera's visibility passes and the resolve.
pub const Cascades = struct {
    fine_casters: bool = false,
    reach: Reach = .{},
    lists: [render.list_count]gpu.RenderPipeline,
    /// Under wind, made with the first frame that has it; on the same groups.
    windy_lists: ?[render.list_count]gpu.RenderPipeline = null,
    voxels: [2]gpu.RenderPipeline,
    sweep: gpu.ComputePipeline,
    layer: gpu.RenderPipeline,
    contact: gpu.RenderPipeline,
    /// Rays find this frame's near shadows instead, once their scene stands (gi.zig).
    by_rays: bool = false,
    /// The light in folds, made when first asked for: its passes and what the first leaves.
    folds: ?struct { look: gpu.RenderPipeline, both: gpu.RenderPipeline, seen: ?struct { depth: gpu.Texture, found: gpu.Texture, look: gpu.BindGroup, both: gpu.BindGroup } = null } = null,
    sweep_buffer: gpu.Buffer,
    views: [cascade_count]gpu.Buffer,
    /// Of each selection: a cascade's casters, all or those that stand still, then from `cascade_count` on each one's that move.
    occlusions: [2 * cascade_count]gpu.Buffer,
    /// A `shared.Counts` per selection, as its last draw left it, readable with `Frame.readBuffer`.
    counts: [2 * cascade_count]gpu.Buffer,
    still: gpu.RenderPipeline,
    /// Each cascade without what moves, from when something in it first does.
    copies: [cascade_count]?struct { depth: gpu.Texture, group: gpu.BindGroup } = @splat(null),
    /// Built for the renderer's stream, whose instances buffer it is: the four lists every cascade draws in turn,
    /// the far list and each cascade's bind groups.
    stream: ?Groups = null,
    /// Built for the renderer's terrain, whose uniform buffer it is: the swept heights and the passes' groups.
    ground: ?struct { uniform: gpu.Buffer, sweep: gpu.BindGroup, layer: gpu.BindGroup } = null,
    /// Built for the depth buffer the near shadows are read from.
    seen: ?struct { depth: gpu.Texture, group: gpu.BindGroup } = null,
    drawn: [cascade_count]?Drawn = @splat(null),
    /// The sun the terrain's layer was swept for.
    swept: ?math.Vec3 = null,
    /// Where the round of stale cascades goes on from.
    next: usize = 0,
    /// Cascades the last frame redrew; cascades redrawn and terrain shadows swept in all.
    redrawn: u32 = 0,
    redraws: u64 = 0,
    sweeps: u64 = 0,

    const Groups = struct {
        instances: gpu.Buffer,
        select: [2 * cascade_count][2]gpu.BindGroup,
        far: [2 * cascade_count]gpu.BindGroup,
        lists: [cascade_count][render.list_count]gpu.BindGroup,
        voxels: [cascade_count][2]gpu.BindGroup,
    };

    const Drawn = struct {
        square: Square,
        sun: math.Vec3,
        wind: shared.Wind = .{},
        region: [6]math.Vec4,
        /// How many had been drawn before it.
        turn: u64,
        /// Half the width, metres, of the square about its centre whose casters it left to the finer cascade, which must then
        /// keep its sun until this one is redrawn; 0 if it left out none.
        finer: f32 = 0,
        /// What stands still in it has changed since.
        dirty: bool = false,
        /// It shows something at two places, or at the wrong one, until it is drawn again: that cannot wait for its turn.
        now: bool = false,
        /// What moves was left out, and drawn over a copy.
        apart: bool = false,
        /// The farthest that anything may have gone since it was drawn over it, metres.
        way: f32 = 0,
    };

    pub fn init(d: *gpu.Device) !Cascades {
        const visibility = try d.createShaderModule(@embedFile("shaders/visibility"));
        const voxel = try d.createShaderModule(@embedFile("shaders/voxel"));
        const terrain_shadow = try d.createShaderModule(@embedFile("shaders/terrainshadow"));
        const depth: gpu.DepthState = .{ .compare = .greater, .write = true };
        var c: Cascades = .{
            .lists = try casters(d, visibility),
            .voxels = undefined,
            .sweep = try d.createComputePipeline(.{ .module = terrain_shadow, .entry = "cs_sweep", .workgroup_size = 64, .bindings = &.{ .uniform, .storage, .uniform, .texture } }),
            .layer = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/shadowlayer")),
                .vertex_entry = "vs_layer",
                .fragment_entry = "fs_layer",
                .color_format = null,
                .depth = .{ .compare = .always, .write = true },
                .cull_mode = .none,
                .bindings = &.{ .uniform, .storage },
            }),
            .contact = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/nearshadow")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = null,
                .depth = .{ .compare = .always, .write = true },
                .cull_mode = .none,
                .bindings = &.{ .uniform, .texture, .uniform },
            }),
            .sweep_buffer = try d.createBuffer(.{ .size = @sizeOf(Sweep), .usage = .{ .uniform = true, .copy_dst = true } }),
            .views = undefined,
            .occlusions = undefined,
            .counts = undefined,
            .still = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/shadowstill")),
                .vertex_entry = "vs_still",
                .fragment_entry = "fs_still",
                .color_format = null,
                .depth = .{ .compare = .always, .write = true },
                .cull_mode = .none,
                .bindings = &.{.texture},
            }),
        };
        for (&c.voxels, [_][:0]const u8{ "vs_shadow", "vs_main" }, [_][:0]const u8{ "fs_shadow", "fs_shadow_band" }) |*p, vs_entry, entry| p.* = try d.createRenderPipeline(.{
            .module = voxel,
            .vertex_entry = vs_entry,
            .fragment_entry = entry,
            .color_format = null,
            .depth = depth,
            .cull_mode = .none,
            .bindings = &.{ .uniform, .storage, .storage, .storage },
        });
        for (&c.views) |*v| v.* = try d.createBuffer(.{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } });
        for (&c.occlusions, &c.counts) |*o, *n| {
            o.* = try d.createBuffer(.{ .size = @sizeOf(shared.Occlusion), .usage = .{ .uniform = true, .copy_dst = true } });
            n.* = try d.createBuffer(.{ .size = @sizeOf(shared.Counts), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
            d.writeBuffer(n.*, 0, std.mem.asBytes(&std.mem.zeroes(shared.Counts)));
        }
        return c;
    }

    /// The pipelines of the four lists, with shaders/visibility.slang as built into `module`.
    fn casters(d: *gpu.Device, module: gpu.ShaderModule) ![render.list_count]gpu.RenderPipeline {
        var lists: [render.list_count]gpu.RenderPipeline = undefined;
        for (&lists, 0..) |*p, i| {
            const alpha_tested = i & 2 != 0;
            p.* = try d.createRenderPipeline(.{
                .module = module,
                .vertex_entry = if (alpha_tested) "vs_alpha" else "vs_shadow",
                .fragment_entry = if (alpha_tested) "fs_shadow_alpha" else "fs_shadow",
                .color_format = null,
                .depth = .{ .compare = .greater, .write = true },
                .cull_mode = if (i & 1 != 0) .none else .back,
                .bindings = if (alpha_tested) &render.Renderer.visibility_alpha_bindings else render.Renderer.visibility_alpha_bindings[0 .. render.Renderer.visibility_opaque_bindings + 1],
            });
        }
        return lists;
    }

    /// Marks every cascade stale, as the world's instances have changed.
    pub fn invalidate(c: *Cascades) void {
        for (&c.drawn) |*x| if (x.*) |*dr| {
            dr.dirty = true;
        };
    }

    /// Notes that a caster went from sphere `spheres[0]` to `spheres[1]`, no point of it by more than `way` metres; one of
    /// radius 0 is not there. `apart` if it was marked `shared.moves` before.
    pub fn moved(c: *Cascades, spheres: [2]math.Vec4, way: f32, apart: bool) void {
        touch(&c.drawn, spheres, way, apart);
    }

    fn touch(kept: *[cascade_count]?Drawn, spheres: [2]math.Vec4, way: f32, apart: bool) void {
        const there = spheres[0][3] > 0 and spheres[1][3] > 0;
        var shown = false;
        for (kept) |*x| if (x.*) |*dr| {
            const s = dr.square;
            var near: f32 = std.math.inf(f32);
            var far: f32 = 0;
            for (spheres) |b| if (b[3] > 0) {
                const off = @max(@abs(math.dot(s.x, math.xyz(b)) - s.centre[0]), @abs(math.dot(s.y, math.xyz(b)) - s.centre[1]));
                near = @min(near, off - b[3]);
                far = @max(far, off + b[3]);
            };
            if (near > s.radius or far < dr.finer) continue;
            if (dr.apart and apart) {
                dr.way = if (there) dr.way + way else std.math.inf(f32);
            } else {
                dr.dirty = true;
                // The finest that holds it is the one that shows it.
                if (there and !shown) dr.now = true;
            }
            shown = shown or far < s.radius - edge_texels * s.texel;
        };
    }

    /// Which of the `stale` cascades to draw this frame, all of them drawn before; the round goes on from `next`.
    fn choose(kept: *const [cascade_count]?Drawn, next: *usize, stale: [cascade_count]bool) [cascade_count]bool {
        var pick: [cascade_count]bool = @splat(false);
        for (0..cascade_count) |k| if (kept[k].?.now) {
            var j = k;
            while (waits(kept, stale, j)) j += 1;
            for (pick[k .. j + 1]) |*p| p.* = true;
        };
        for (0..cascade_count) |i| {
            // In turn; a ringed cascade goes before the finer one its skipped casters rely on, but once: in a long turn of
            // the view all are stale every frame.
            const k = (next.* + i) % cascade_count;
            if (!stale[k] or pick[k] or waits(kept, stale, k)) continue;
            pick[k] = true;
            next.* = k + 1;
            break;
        }
        return pick;
    }

    /// `pick` and what the wind alone has put out, by `swung`, `lag` of each: the finest at once, for near the eye a shadow that goes
    /// by steps shows, and the one of the others that is furthest behind where the turn went to none.
    fn sway(pick: [cascade_count]bool, swung: [cascade_count]f32) [cascade_count]bool {
        var all = pick;
        if (swung[0] > 1) all[0] = true;
        const last = 1 + std.mem.indexOfMax(f32, swung[1..]);
        if (swung[last] > 1 and std.mem.indexOfScalar(bool, &pick, true) == null) all[last] = true;
        return all;
    }

    /// How far casters went in the wind since their cascade was drawn, `since` metres, against how far they may: `Settings.behind` of
    /// its texels. Where that is more than half of one, every second frame is enough: `went` metres are one frame's way.
    fn lag(texels: f32, texel: f32, went: f32, since: f32) f32 {
        return since / @max(texels * texel, if (texels > 0.5) 1.5 * went else 0);
    }

    /// Whether the next coarser cascade, stale too, must be drawn no later than `k`.
    fn waits(kept: *const [cascade_count]?Drawn, stale: [cascade_count]bool, k: usize) bool {
        return k + 1 < cascade_count and stale[k + 1] and kept[k + 1].?.finer > 0 and kept[k + 1].?.turn < kept[k].?.turn;
    }

    /// Draws what is stale for `view` and `e`, and writes what shading reads.
    pub fn draw(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, view: render.View, e: Environment) !void {
        const d = r.device;
        const l = e.sunDirection();
        const size = r.targets.?.size;
        var p: Params = .{ .screen = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) }, .show = r.show, .soft = if (r.shadows.soft) r.shadows.wide else 0, .frame = r.taa.noise()[1] };
        c.redrawn = 0;
        const lit = r.shadows.enabled and l[1] > lowest_sun;
        if (lit) {
            if (r.terrain) |*t| try c.drawTerrain(r, frame, t, l, &p);
            if (r.stream.?.instance_count > 0) try c.drawCascades(r, frame, view, l, &p);
        }
        if (r.plume) |*cloud| if (lit and cloud.about()) {
            p.veiled = 1;
            p.veil = cloud.row.veil;
            p.glow = cloud.row.glow;
        };
        p.contact = @intFromBool(lit and r.shadows.contact);
        // Rays find what stands close by themselves.
        const traced = if (r.clipmap.rooms) |x| x.rays != null and r.gi.enabled and r.gi.rays > 0 else false;
        c.by_rays = traced and p.contact != 0;
        if (c.by_rays) {
            p.contact = 2;
            p.soft = 1;
            p.near = 2 * (std.math.divCeil(u32, @max(size[0], size[1]), 2 * resolution) catch unreachable);
        }
        p.baked = r.clipmap.share;
        p.folds = @intFromBool(r.shadows.folds and r.gi.enabled and r.gi.rooms and !traced);
        if (!c.by_rays and p.contact + p.folds > 0) try c.drawNear(r, frame, size, &p);
        d.writeBuffer(r.sky.shadows.params, 0, std.mem.asBytes(&p));
    }

    fn drawCascades(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, view: render.View, l: math.Vec3, p: *Params) !void {
        const st = r.stream.?;
        const blows = blowing(r);
        if (wind.on(blows) and c.windy_lists == null) c.windy_lists = try casters(r.device, try r.device.createShaderModule(@embedFile("shaders/visibility_wind")));
        if (c.stream == null or !std.meta.eql(c.stream.?.instances, st.instances)) try c.build(r);
        const low: f32, const high: f32 = if (r.terrain) |*t| .{ t.selection.uniform.low - below, t.selection.uniform.high + above } else no_ground;
        var squares: [cascade_count]Square = undefined;
        var stale: [cascade_count]bool = undefined;
        var swung: [cascade_count]f32 = @splat(0);
        var first = !r.shadows.cache or c.fine_casters != r.shadows.fine_casters or !std.meta.eql(c.reach, r.shadows.reach);
        c.fine_casters = r.shadows.fine_casters;
        c.reach = r.shadows.reach;
        for (&squares, &stale, &swung, c.drawn, 0..) |*s, *stale_k, *swung_k, drawn, k| {
            s.* = square(l, view.lod.eye, k, c.reach, low, high);
            const dr = drawn orelse {
                first = true;
                stale_k.* = true;
                continue;
            };
            stale_k.* = dr.dirty or !std.meta.eql(dr.sun, l) or !std.meta.eql(dr.square.centre, s.centre) or !holds(dr.region, view);
            if (!stale_k.*) swung_k.* = lag(r.shadows.behind, s.texel, r.wind_went, wind.way(dr.wind, blows));
        }
        const pick: [cascade_count]bool = if (first) @splat(true) else sway(choose(&c.drawn, &c.next, stale), swung);
        for (pick, squares, 0..) |picked, s, k| if (picked) try c.drawOne(r, frame, view, l, k, s);
        for (&c.drawn, 0..) |*x, k| {
            const dr = &x.*.?;
            // Less than half a texel does not show.
            if (!dr.apart or dr.way <= dr.square.texel / 2) continue;
            c.drawCasters(r, frame, cascade_count + k, r.sky.shadows.depth, @intCast(k), c.copies[k].?.group);
            dr.way = 0;
        }
        p.count = cascade_count;
        for (c.drawn, &p.proj, &p.cascade, &p.winds) |dr, *proj, *cascade, *w| {
            const s = dr.?.square;
            w.* = wind.told(dr.?.wind, r.wind_now, r.taa.last_wind);
            proj.* = @bitCast(s.view_proj);
            cascade.* = .{ s.texel, s.depth, 1.0 / @as(f32, resolution), 0 };
        }
    }

    fn drawOne(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, view: render.View, l: math.Vec3, k: usize, s: Square) !void {
        const d = r.device;
        const st = r.stream.?;
        const blows = blowing(r);
        const eye = s.x * splat(s.centre[0]) + s.y * splat(s.centre[1]) + l * splat(sun_distance);
        d.writeBuffer(c.views[k], 0, std.mem.asBytes(&shared.View{
            .view_proj = @bitCast(s.view_proj),
            .planes = @bitCast(math.frustumPlanes(s.view_proj)),
            .eye = vec4(eye),
            .ray_x = .{ s.x[0], s.x[1], s.x[2], 1.0 / math.length(s.x) },
            .ray_y = .{ s.y[0], s.y[1], s.y[2], 1.0 / math.length(s.y) },
            .ray_z = vec4(-l),
            .size = .{ resolution, resolution },
            // Sizes in units of a splat's width: the clusters picked stay those of `error_texels` texels.
            .proj_px = sun_distance / s.texel / voxel_texels,
            .threshold_px = (if (k < 2 and c.fine_casters) @as(f32, 1.5) else error_texels) / voxel_texels,
            .near = 0.1,
            .instance_total = r.activeCount(),
            .capacity = pair_capacity,
            .stride = pair_capacity,
            .band = r.far.band,
            .switch_px = r.far.switch_px / voxel_texels,
            .far_positions = st.far_positions,
            .walk_threads = r.walkThreads(),
            .wind = blows,
        }));
        const back = c.reach.radius(k) * snap;
        const planes = region(view, back, turn_margin[k]);
        // The finer cascade's square, less its edge, less how far its centre may yet move while this one's stays,
        // less this one's filter: casters wholly inside it cast only on what the finer one shades.
        var finer: f32 = 0;
        if (k > 0) if (c.drawn[k - 1]) |f| if (std.meta.eql(f.sun, l)) {
            const half = f.square.radius - edge_texels * f.square.texel - (c.reach.radius(k - 1) * snap + back) / 2 - edge_texels * s.texel;
            const apart = @max(@abs(f.square.centre[0] - s.centre[0]), @abs(f.square.centre[1] - s.centre[1]));
            if (half > 0 and apart + half <= f.square.radius - edge_texels * f.square.texel) finer = half;
        };
        const split = r.moving and r.shadows.cache;
        for ([_]usize{ k, cascade_count + k }) |i| d.writeBuffer(c.occlusions[i], 0, std.mem.asBytes(&shared.Occlusion{
            .view_proj = @bitCast(s.view_proj),
            .size = .{ resolution, resolution },
            .scale = .{ 1, 1 },
            .near = 0.1,
            .valid = 1,
            // Whatever the camera's culling, so its frames with and without it shade alike.
            .flags = .{ .instances = false, .clusters = false, .skip_moving = split and i == k, .skip_still = i != k },
            .levels = 1,
            .level = @splat(@splat(0)),
            .region = @bitCast(planes),
            .sweep = .{ l[0], l[1], l[2], sweep_metres / @max(l[1], 0.05) },
            .finer = .{ finer / s.radius, 1 / s.radius, 0, 0 },
        }));
        if (split and c.copies[k] == null) {
            const depth = try d.createTexture(.{ .width = resolution, .height = resolution, .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } });
            c.copies[k] = .{ .depth = depth, .group = try d.createBindGroup(c.still, &.{.{ .texture = depth }}) };
        }
        if (split) c.drawCasters(r, frame, k, c.copies[k].?.depth, 0, null) else c.drawCasters(r, frame, k, r.sky.shadows.depth, @intCast(k), null);
        // What moves is still to be drawn over it.
        c.drawn[k] = .{ .square = s, .sun = l, .wind = blows, .region = planes, .finer = finer, .turn = c.redraws, .apart = split, .way = std.math.inf(f32) };
        c.redrawn += 1;
        c.redraws += 1;
    }

    /// Draws selection `i` into a layer of `depth`: over `copy` if there is one.
    fn drawCasters(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, i: usize, depth: gpu.Texture, layer: u32, copy: ?gpu.BindGroup) void {
        const d = r.device;
        const st = r.stream.?;
        const groups = c.stream.?;
        const k = i % cascade_count;
        const windy = wind.on(blowing(r));
        const select = if (windy) r.wind_pipelines.?.select else r.select_pipelines;
        var args: shared.Counts = .{ .lists = @splat(.{ .draw = .{ .index_count = baked.max_triangles * 3, .instance_count = 0 } }), .far = undefined };
        for (&args.far, 0..) |*a, slot| a.* = .{ .draw = .{
            .index_count = 3 * st.far_records[slot % shared.far_slots / 2],
            .instance_count = 0,
            .first_index = st.far_first[slot],
        } };
        d.writeBuffer(c.counts[i], 0, std.mem.asBytes(&args));

        const label = labels[k];
        var compute = frame.beginComputePass();
        r.label(label[0]);
        compute.setPipeline(select[0]);
        compute.setBindGroup(groups.select[i][0]);
        compute.dispatch(std.math.divCeil(u32, r.activeCount(), 64) catch unreachable);
        compute.end();
        compute = frame.beginComputePass();
        r.label(label[0]);
        compute.setPipeline(select[1]);
        compute.setBindGroup(groups.select[i][1]);
        compute.dispatch(r.walkThreads() / 64);
        compute.end();
        if (st.far_level_count > 0) {
            compute = frame.beginComputePass();
            r.label(label[0]);
            compute.setPipeline(r.far_pipeline);
            compute.setBindGroup(groups.far[i]);
            compute.dispatch(render.retest_threads / 64);
            compute.end();
        }
        var pass = frame.beginRenderPass(.{ .color = null, .depth = .{ .texture = depth, .layer = layer } });
        r.label(label[1]);
        if (copy) |g| {
            pass.setPipeline(c.still);
            pass.setBindGroup(g);
            pass.draw(3, 1);
        }
        pass.setIndexBuffer(r.cluster_indices);
        for (if (windy) c.windy_lists.? else c.lists, groups.lists[k], 0..) |pipeline, group, list| {
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.drawIndexedIndirect(c.counts[i], list * @sizeOf(shared.ClusterArgs));
        }
        if (st.far_level_count > 0) {
            pass.setIndexBuffer(st.splat_indices);
            for (c.voxels, groups.voxels[k], 0..) |pipeline, group, band| {
                pass.setPipeline(pipeline);
                pass.setBindGroup(group);
                for (0..st.far_level_count) |level|
                    pass.drawIndexedIndirect(c.counts[i], @offsetOf(shared.Counts, "far") + (2 * level + band) * @sizeOf(shared.FarArgs));
            }
        }
        pass.end();
    }

    const labels = blk: {
        var l: [cascade_count][2][]const u8 = undefined;
        for (&l, 0..) |*x, k| x.* = .{ std.fmt.comptimePrint("shadow select {d}", .{k}), std.fmt.comptimePrint("shadow draw {d}", .{k}) };
        break :blk l;
    };

    /// The pair lists and the far list every cascade draws in turn, and each cascade's bind groups, for the
    /// renderer's stream; the cascades are drawn afresh.
    fn build(c: *Cascades, r: *render.Renderer) !void {
        const d = r.device;
        const st = r.stream.?;
        // shortcut: buffers of an older stream stay with the device, as the renderer's own do.
        const draws = try d.createBuffer(.{ .size = render.list_count * pair_capacity * @sizeOf(shared.Pair), .usage = .{ .storage = true } });
        const far_list = try d.createBuffer(.{ .size = (shared.far_header + @as(u64, st.instance_count)) * 4, .usage = .{ .storage = true } });
        var g: Groups = .{ .instances = st.instances, .select = undefined, .far = undefined, .lists = undefined, .voxels = undefined };
        for (0..2 * cascade_count) |i| {
            const k = i % cascade_count;
            // Selection's retest buffer is the camera's, which the resolve does not read.
            const all = [_]gpu.Resource{
                .{ .buffer = c.views[k] },  .{ .buffer = c.occlusions[i] }, .{ .buffer = st.instances }, .{ .buffer = st.instance_meshes }, .{ .buffer = st.meshes },
                .{ .buffer = c.counts[i] }, .{ .buffer = r.pyramid.? },     .{ .buffer = st.retest },    .{ .buffer = st.selectables },     .{ .buffer = draws },
            };
            g.select[i] = .{ try d.createBindGroup(r.select_pipelines[0], all[0..8]), try d.createBindGroup(r.select_pipelines[1], &all) };
            g.far[i] = try d.createBindGroup(r.far_pipeline, &.{ .{ .buffer = c.views[k] }, .{ .buffer = r.list_buffers[0] }, .{ .buffer = c.counts[i] }, .{ .buffer = st.retest }, .{ .buffer = far_list } });
        }
        for (0..cascade_count) |k| {
            for (&g.voxels[k], c.voxels) |*group, pipeline| group.* = try d.createBindGroup(pipeline, &.{ .{ .buffer = c.views[k] }, .{ .buffer = st.instances }, .{ .buffer = far_list }, .{ .buffer = st.voxels } });
            for (&g.lists[k], c.lists, 0..) |*group, pipeline, i| {
                const resources = [_]gpu.Resource{
                    .{ .buffer = c.views[k] },       .{ .buffer = r.list_buffers[i] }, .{ .buffer = st.instances },     .{ .buffer = st.clusters },
                    .{ .buffer = draws },            .{ .buffer = st.indices },        .{ .buffer = st.vertices },      .{ .buffer = st.materials },
                    .{ .texture = st.arrays[0][0] }, .{ .texture = st.arrays[0][1] },  .{ .texture = st.arrays[0][2] }, .{ .texture = st.arrays[0][3] },
                    .{ .sampler = r.sampler },
                };
                group.* = try d.createBindGroup(pipeline, if (i & 2 != 0) &resources else resources[0 .. render.Renderer.visibility_opaque_bindings + 1]);
            }
        }
        c.stream = g;
        c.drawn = @splat(null);
    }

    fn drawNear(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, size: [2]u32, p: *Params) !void {
        const d = r.device;
        const depth = r.targets.?.depth;
        var pipeline = c.contact;
        var group: gpu.BindGroup = undefined;
        if (p.folds != 0) {
            if (c.folds == null) c.folds = .{
                .look = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/folds")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba8_unorm, .cull_mode = .none, .bindings = &.{ .uniform, .texture, .uniform } }),
                .both = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/nearshadow_folds")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = null, .depth = .{ .compare = .always, .write = true }, .cull_mode = .none, .bindings = &.{ .uniform, .texture, .texture, .uniform } }),
            };
            const f = &c.folds.?;
            if (f.seen == null or !std.meta.eql(f.seen.?.depth, depth)) {
                if (f.seen) |old| d.destroyTexture(old.found);
                const found = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba8_unorm, .usage = .{ .render_target = true, .sampled = true } });
                f.seen = .{
                    .depth = depth,
                    .found = found,
                    .look = try d.createBindGroup(f.look, &.{ .{ .buffer = r.view_buffer }, .{ .texture = depth }, .{ .buffer = r.sky.gi.uniform } }),
                    .both = try d.createBindGroup(f.both, &.{ .{ .buffer = r.view_buffer }, .{ .texture = depth }, .{ .texture = found }, .{ .buffer = r.sky.uniform } }),
                };
            }
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = f.seen.?.found } });
            r.label("folds");
            pass.setPipeline(f.look);
            pass.setBindGroup(f.seen.?.look);
            pass.draw(3, 1);
            pass.end();
            pipeline = f.both;
            group = f.seen.?.both;
        } else {
            if (c.seen == null or !std.meta.eql(c.seen.?.depth, depth))
                c.seen = .{ .depth = depth, .group = try d.createBindGroup(c.contact, &.{ .{ .buffer = r.view_buffer }, .{ .texture = depth }, .{ .buffer = r.sky.uniform } }) };
            group = c.seen.?.group;
        }
        p.near = std.math.divCeil(u32, @max(size[0], size[1]), resolution) catch unreachable;
        var pass = frame.beginRenderPass(.{ .color = null, .depth = .{ .texture = r.sky.shadows.depth, .layer = cascade_count + 1 } });
        r.label("near shadows");
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.draw(6, 1);
        pass.end();
    }

    /// The terrain's layer, swept again when the sun moves.
    fn drawTerrain(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, t: *const Terrain, l: math.Vec3, p: *Params) !void {
        const d = r.device;
        const across = @sqrt(l[0] * l[0] + l[2] * l[2]);
        // Straight overhead, the sun casts no terrain shadow.
        if (across < 1e-4) return;
        const u = t.selection.uniform;
        const texel = (t.selection.end - u.origin) / resolution;
        const fall = l[1] / across;
        const base = u.low - 1;
        const per_metre = 1 / (u.high + 1 - base);
        p.terrain = 1;
        p.ground = .{ u.origin, u.origin, texel, resolution };
        // A texel's fall of the sun's rays: the heights hold at texel centres, and lookups blend a texel either side.
        p.ground_depth = .{ base, per_metre, texel * fall, 0 };
        if (c.ground == null or !std.meta.eql(c.ground.?.uniform, t.uniform_buffer)) {
            const heights = try d.createBuffer(.{ .size = @as(u64, resolution) * resolution * 4, .usage = .{ .storage = true } });
            c.ground = .{
                .uniform = t.uniform_buffer,
                .sweep = try d.createBindGroup(c.sweep, &.{ .{ .buffer = c.sweep_buffer }, .{ .buffer = heights }, .{ .buffer = t.uniform_buffer }, .{ .texture = t.heights } }),
                .layer = try d.createBindGroup(c.layer, &.{ .{ .buffer = c.sweep_buffer }, .{ .buffer = heights } }),
            };
            c.swept = null;
        }
        if (c.swept != null and std.meta.eql(c.swept.?, l)) return;
        const dir: [2]f32 = .{ -l[0] / across, -l[2] / across };
        const slope = @min(@abs(dir[0]), @abs(dir[1])) / @max(@abs(dir[0]), @abs(dir[1]));
        const lines: u32 = resolution + @as(u32, @intFromFloat(@ceil(resolution * slope))) + 1;
        d.writeBuffer(c.sweep_buffer, 0, std.mem.asBytes(&Sweep{ .origin = .{ u.origin, u.origin }, .texel = texel, .n = resolution, .dir = dir, .fall = fall, .lines = lines, .base = base, .per_metre = per_metre }));
        var compute = frame.beginComputePass();
        r.label("terrain shadow");
        compute.setPipeline(c.sweep);
        compute.setBindGroup(c.ground.?.sweep);
        compute.dispatch(std.math.divCeil(u32, lines, 64) catch unreachable);
        compute.end();
        var pass = frame.beginRenderPass(.{ .color = null, .depth = .{ .texture = r.sky.shadows.depth, .layer = cascade_count } });
        r.label("terrain shadow");
        pass.setPipeline(c.layer);
        pass.setBindGroup(c.ground.?.layer);
        pass.draw(3, 1);
        pass.end();
        c.swept = l;
        c.sweeps += 1;
    }
};

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}

test "a cascade's square holds the eye near its centre and the heights it spans in its depth" {
    const l = math.normalize(.{ 0.3, 0.8, -0.2 });
    for (0..cascade_count) |k| {
        const eye: math.Vec3 = .{ 10, 50, -20 };
        const s = square(l, eye, k, if (k == 0) .{ .near = 3, .far = 250 } else .{}, 0, 200);
        const at = math.mulVec(s.view_proj, .{ eye[0], eye[1], eye[2], 1 });
        try std.testing.expectApproxEqRel(@as(f32, 64), (s.radius - s.radius / (1 + snap)) / s.texel, 1e-4);
        // Within half a snap step of the centre, of a square a step wider than the radius.
        try std.testing.expect(@abs(at[0]) <= 0.5 * snap / (1 + snap) + 1e-5 and @abs(at[1]) <= 0.5 * snap / (1 + snap) + 1e-5);
        try std.testing.expect(at[2] > 0 and at[2] < 1);
        // Nearer the sun is greater depth; every corner's lowest and highest points fall within 0 to 1.
        const up = math.mulVec(s.view_proj, .{ eye[0] + l[0], eye[1] + l[1], eye[2] + l[2], 1 });
        try std.testing.expect(up[2] > at[2]);
        for ([_]f32{ -1, 1 }) |a| for ([_]f32{ -1, 1 }) |b| for ([_]f32{ 0, 200 }) |h| {
            const q = s.x * splat(s.centre[0] + a * s.radius) + s.y * splat(s.centre[1] + b * s.radius);
            // The point of the corner's line along l at height h.
            const t = (h - q[1]) / l[1];
            const z = math.mulVec(s.view_proj, .{ q[0] + l[0] * t, h, q[2] + l[2] * t, 1 })[2];
            try std.testing.expect(z >= -1e-4 and z <= 1 + 1e-4);
        };
    }
    try std.testing.expectApproxEqRel(@as(f32, 1000), (Reach{}).radius(cascade_count - 1), 1e-4);
    try std.testing.expectApproxEqRel(@as(f32, 52.4), (Reach{}).radius(1), 1e-2);
}

test "what moves touches the cascades that draw it, and what stands still in them only as it first moves" {
    const Kept = [cascade_count]?Cascades.Drawn;
    const Each = [cascade_count]bool;
    const l = math.normalize(.{ 0.3, 0.8, 0.2 });
    var fresh: Kept = undefined;
    for (&fresh, 0..) |*x, k| x.* = .{
        .square = square(l, @splat(0), k, .{}, -10, 50),
        .sun = l,
        .region = undefined,
        .finer = if (k > 0) fresh[k - 1].?.square.radius * 0.8 else 0,
        .turn = cascade_count - k,
    };
    // Spheres of 0.2 m along the squares' x axis, metres from their centre; at null it is not there.
    const cases = [_]struct { from: f32 = 1, to: ?f32, touches: Each, now: Each }{
        // By the eye: only the finest draws it.
        .{ .to = 1.1, .touches = .{ true, false, false, false }, .now = .{ true, false, false, false } },
        // Out of its reach: the next.
        .{ .from = 30, .to = 30.2, .touches = .{ false, true, false, false }, .now = .{ false, true, false, false } },
        // Across its edge: both.
        .{ .from = 12.5, .to = 12.9, .touches = .{ true, true, false, false }, .now = .{ true, true, false, false } },
        // By its edge, but inside: the next draws it too, which can wait.
        .{ .from = 11, .to = 11.2, .touches = .{ true, true, false, false }, .now = .{ true, false, false, false } },
        // Taken away, which can wait too.
        .{ .to = null, .touches = .{ true, false, false, false }, .now = @splat(false) },
    };
    const x_axis = fresh[0].?.square.x;
    for (cases) |case| for ([_]bool{ false, true }) |apart| {
        var kept = fresh;
        for (&kept) |*x| x.*.?.apart = apart;
        const from = x_axis * splat(case.from);
        const to = x_axis * splat(case.to orelse 0);
        Cascades.touch(&kept, .{ .{ from[0], from[1], from[2], 0.2 }, .{ to[0], to[1], to[2], if (case.to == null) 0 else 0.2 } }, 0.1, apart);
        for (kept, case.touches, case.now) |x, touches, now| {
            // Drawn apart, what stands still stays as it is.
            try std.testing.expectEqual(touches and !apart, x.?.dirty);
            try std.testing.expectEqual(now and !apart, x.?.now);
            try std.testing.expectEqual(touches and apart, x.?.way > 0);
        }
    };
    // While all are stale the others still have their turns, one a frame.
    var next: usize = 0;
    var kept = fresh;
    kept[0].?.now = true;
    for (&kept) |*x| x.*.?.finer = 0;
    for ([_]usize{ 1, 2, 3, 1 }) |k| {
        var want: Each = .{ true, false, false, false };
        want[k] = true;
        try std.testing.expectEqual(want, Cascades.choose(&kept, &next, @splat(true)));
    }
    // One that left casters to it goes along if it is the older.
    kept[1].?.finer = 1;
    next = 2;
    try std.testing.expectEqual(Each{ true, true, true, false }, Cascades.choose(&kept, &next, @splat(true)));
}

test "a region holds the view it was made from, a small turn, and not a large one" {
    const size: [2]u32 = .{ 1920, 1080 };
    const eye: math.Vec3 = .{ 5, 2, 7 };
    const v = render.View.init(size, eye, eye + math.Vec3{ 0, 0, -1 }, std.math.pi / 3.0, 0.1);
    const planes = region(v, 1, 0.1);
    try std.testing.expect(holds(planes, v));
    const turn = struct {
        fn by(angle: f32) math.Vec3 {
            return .{ @sin(angle), 0, -@cos(angle) };
        }
    }.by;
    try std.testing.expect(holds(planes, render.View.init(size, eye, eye + turn(0.02), std.math.pi / 3.0, 0.1)));
    try std.testing.expect(!holds(planes, render.View.init(size, eye, eye + turn(0.3), std.math.pi / 3.0, 0.1)));
    // Backing away further than the apex, or stepping aside, leaves it.
    try std.testing.expect(!holds(planes, render.View.init(size, eye + math.Vec3{ 0, 0, 2 }, eye + math.Vec3{ 0, 0, 1 }, std.math.pi / 3.0, 0.1)));
}

test "in the wind the finest cascade is drawn every frame, or every second, and none of the others is forgotten" {
    for ([_]f32{ 0.5, 2 }, [_]u32{ 240, 120 }) |behind, finest| {
        var drawn: [cascade_count]u32 = @splat(0);
        var since: [cascade_count]f32 = @splat(0);
        // A gale at 60 frames a second: 3.3 cm a frame.
        for (0..240) |_| {
            var swung: [cascade_count]f32 = undefined;
            for (&swung, &since, [_]f32{ 0.012, 0.051, 0.224, 0.977 }) |*x, *s, texel| {
                s.* += 0.033;
                x.* = Cascades.lag(behind, texel, 0.033, s.*);
            }
            for (Cascades.sway(@splat(false), swung), &since, &drawn) |picked, *s, *n| if (picked) {
                s.* = 0;
                n.* += 1;
            };
        }
        try std.testing.expectEqual(finest, drawn[0]);
        for (drawn[1..]) |n| try std.testing.expect(n >= 2);
    }
    // One that is drawn for another reason takes the others' turn, and what has not gone far enough is kept.
    try std.testing.expectEqual([_]bool{ true, false, true, false }, Cascades.sway(.{ false, false, true, false }, .{ 2, 2, 0, 2 }));
    try std.testing.expectEqual(@as([cascade_count]bool, @splat(false)), Cascades.sway(@splat(false), @splat(1)));
}

test "a head that leans turns the picture and its rays alike" {
    const level = render.View.init(.{ 1000, 1000 }, @splat(0), .{ 0, 0, -1 }, std.math.pi / 2.0, 0.1);
    // A quarter turn to the left: what was to the left is now up.
    const leant = render.View.tilted(.{ 1000, 1000 }, @splat(0), .{ 0, 0, -1 }, .{ -1, 0, 0 }, std.math.pi / 2.0, 0.1);
    try std.testing.expectApproxEqAbs(0, math.length(leant.ray[1] + level.ray[0]), 1e-6);
    const at = math.mulVec(leant.view_proj, .{ -0.5, 0, -1, 1 });
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), at[1] / at[3], 1e-6);
}

test "shaders repeat these constants" {
    try shared.expectMirrored("shadow.slang", .{ .{ "CASCADES", cascade_count }, .{ "EDGE", edge_texels } });
}
