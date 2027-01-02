const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const baked = @import("baked");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const view_layer = @import("view.zig");
const Terrain = @import("terrain.zig").Terrain;
const Environment = @import("environment.zig").Environment;
const wind = @import("wind.zig");

pub const cascade_count = 4;
pub const resolution = 2048;
pub const Reach = struct {
    near: f32 = 12,
    far: f32 = 1000,

    pub fn radius(r: Reach, k: usize) f32 {
        return r.near * std.math.pow(f32, r.far / r.near, @as(f32, @floatFromInt(k)) / (cascade_count - 1));
    }
};
const snap = 1.0 / 15.0;
const error_texels = 4;
const voxel_texels = 2;
const sun_distance = 1e5;
const sweep_metres = 60;
const turn_margin = [cascade_count]f32{ 0.4, 0.4, 0.1, 0.1 };
const edge_texels = 7;
const pair_capacity = 1 << 18;
const lowest_sun = 0.02;
const no_ground = .{ -100, 1000 };
const below = 2;
const above = 40;

pub const Veil = struct { rows: [3][4]f32, glow: [4]f32 };

pub const Settings = struct {
    enabled: bool = true,
    fine_casters: bool = false,
    reach: Reach = .{},
    cache: bool = true,
    contact: bool = false,
    folds: bool = true,
    soft: bool = false,
    wide: f32 = 1,
    behind: f32 = 0.5,
};

pub const Show = enum(u32) {
    picture,
    cascades,
    plain,
    colour,
    normals,
    roughness,
    depth,
    clay,
    direct,
    indirect,
};

pub const Params = extern struct {
    proj: [cascade_count][4][4]f32 = @splat(@splat(@splat(0))),
    cascade: [cascade_count][4]f32 = @splat(@splat(0)),
    ground: [4]f32 = @splat(0),
    ground_depth: [4]f32 = @splat(0),
    screen: [2]f32 = .{ 1, 1 },
    count: u32 = 0,
    terrain: u32 = 0,
    show: Show = .picture,
    frame: u32 = 0,
    near: u32 = 0,
    soft: f32 = 0,
    contact: u32 = 0,
    folds: u32 = 0,
    baked: f32 = 0,
    veiled: u32 = 0,
    winds: [cascade_count]shared.Wind = @splat(.{}),
    veil: [3][4]f32 = @splat(@splat(0)),
    glow: [4]f32 = @splat(0),
};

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

pub const bindings = [_]gpu.Binding{ .uniform, .texture, .sampler };

pub const Maps = struct {
    params: gpu.Buffer,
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

pub const Square = struct {
    view_proj: math.Mat4,
    centre: [2]f32,
    radius: f32,
    texel: f32,
    depth: f32,
    x: math.Vec3,
    y: math.Vec3,
};

pub fn square(l: math.Vec3, eye: math.Vec3, k: usize, reach: Reach, low: f32, high: f32) Square {
    const x = math.normalize(math.cross(if (@abs(l[0]) + @abs(l[2]) > 1e-6) .{ 0, 1, 0 } else .{ 0, 0, 1 }, l));
    const y = math.cross(l, x);
    const step = reach.radius(k) * snap;
    const centre: [2]f32 = .{ @round(math.dot(eye, x) / step) * step, @round(math.dot(eye, y) / step) * step };
    const r = reach.radius(k) + step;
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

fn region(view: view_layer.View, back: f32, margin: f32) [6]math.Vec4 {
    if (view.wide() != 0) return view_layer.everywhere;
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

fn corners(view: view_layer.View, widen: f32) [4]math.Vec3 {
    const a = view.ray[0] * splat(widen);
    const b = view.ray[1] * splat(widen);
    const f = view.ray[2];
    return .{ f + a + b, f - a + b, f - a - b, f + a - b };
}

fn blowing(r: *const render.Renderer) shared.Wind {
    if (wind.on(r.wind_now)) for (r.wind.items) |mesh| for (mesh) |response| if (response.moves()) return r.wind_now;
    return .{};
}

fn holds(planes: [6]math.Vec4, view: view_layer.View) bool {
    if (view.wide() != 0) return std.meta.eql(planes, view_layer.everywhere);
    for (planes[0..5]) |p| if (math.dot(math.xyz(p), view.lod.eye) + p[3] < 0) return false;
    for (planes[0..4]) |p| for (corners(view, 1)) |c| if (math.dot(math.xyz(p), c) < 0) return false;
    return true;
}

pub const Stats = struct {
    instances: u32 = 0,
    pairs: u32 = 0,
    triangles: u64 = 0,
    far_instances: u32 = 0,
    splats: u64 = 0,
    overflow: bool = false,

    pub fn of(counts: shared.Counts) Stats {
        var s: Stats = .{ .instances = counts.instances };
        for (counts.lists[0..shared.list_count]) |a| {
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

pub const Cascades = struct {
    fine_casters: bool = false,
    reach: Reach = .{},
    lists: [shared.list_count]gpu.RenderPipeline,
    windy_lists: ?[shared.list_count]gpu.RenderPipeline = null,
    voxels: [2]gpu.RenderPipeline,
    sweep: gpu.ComputePipeline,
    layer: gpu.RenderPipeline,
    contact: gpu.RenderPipeline,
    by_rays: bool = false,
    folds: ?struct { look: gpu.RenderPipeline, both: gpu.RenderPipeline, seen: ?struct { depth: gpu.Texture, found: gpu.Texture, look: gpu.BindGroup, both: gpu.BindGroup } = null } = null,
    sweep_buffer: gpu.Buffer,
    views: [cascade_count]gpu.Buffer,
    occlusions: [2 * cascade_count]gpu.Buffer,
    counts: [2 * cascade_count]gpu.Buffer,
    still: gpu.RenderPipeline,
    copies: [cascade_count]?struct { depth: gpu.Texture, group: gpu.BindGroup } = @splat(null),
    stream: ?Groups = null,
    ground: ?struct { uniform: gpu.Buffer, sweep: gpu.BindGroup, layer: gpu.BindGroup } = null,
    seen: ?struct { depth: gpu.Texture, group: gpu.BindGroup } = null,
    drawn: [cascade_count]?Drawn = @splat(null),
    swept: ?math.Vec3 = null,
    next: usize = 0,
    redrawn: u32 = 0,
    redraws: u64 = 0,
    sweeps: u64 = 0,

    const Groups = struct {
        instances: gpu.Buffer,
        select: [2 * cascade_count][2]gpu.BindGroup,
        far: [2 * cascade_count]gpu.BindGroup,
        lists: [cascade_count][shared.list_count]gpu.BindGroup,
        voxels: [cascade_count][2]gpu.BindGroup,
    };

    const Drawn = struct {
        square: Square,
        sun: math.Vec3,
        wind: shared.Wind = .{},
        region: [6]math.Vec4,
        turn: u64,
        finer: f32 = 0,
        dirty: bool = false,
        now: bool = false,
        apart: bool = false,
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

    fn casters(d: *gpu.Device, module: gpu.ShaderModule) ![shared.list_count]gpu.RenderPipeline {
        var lists: [shared.list_count]gpu.RenderPipeline = undefined;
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

    pub fn invalidate(c: *Cascades) void {
        for (&c.drawn) |*x| if (x.*) |*dr| {
            dr.dirty = true;
        };
    }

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
                if (there and !shown) dr.now = true;
            }
            shown = shown or far < s.radius - edge_texels * s.texel;
        };
    }

    fn choose(kept: *const [cascade_count]?Drawn, next: *usize, stale: [cascade_count]bool) [cascade_count]bool {
        var pick: [cascade_count]bool = @splat(false);
        for (0..cascade_count) |k| if (kept[k].?.now) {
            var j = k;
            while (waits(kept, stale, j)) j += 1;
            for (pick[k .. j + 1]) |*p| p.* = true;
        };
        for (0..cascade_count) |i| {
            const k = (next.* + i) % cascade_count;
            if (!stale[k] or pick[k] or waits(kept, stale, k)) continue;
            pick[k] = true;
            next.* = k + 1;
            break;
        }
        return pick;
    }

    fn sway(pick: [cascade_count]bool, swung: [cascade_count]f32) [cascade_count]bool {
        var all = pick;
        if (swung[0] > 1) all[0] = true;
        const last = 1 + std.mem.indexOfMax(f32, swung[1..]);
        if (swung[last] > 1 and std.mem.indexOfScalar(bool, &pick, true) == null) all[last] = true;
        return all;
    }

    fn lag(texels: f32, texel: f32, went: f32, since: f32) f32 {
        return since / @max(texels * texel, if (texels > 0.5) 1.5 * went else 0);
    }

    fn waits(kept: *const [cascade_count]?Drawn, stale: [cascade_count]bool, k: usize) bool {
        return k + 1 < cascade_count and stale[k + 1] and kept[k + 1].?.finer > 0 and kept[k + 1].?.turn < kept[k].?.turn;
    }

    pub fn draw(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, view: view_layer.View, e: Environment) !void {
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
        if (r.veil) |veil| if (lit) {
            p.veiled = 1;
            p.veil = veil.rows;
            p.glow = veil.glow;
        };
        p.contact = @intFromBool(lit and r.shadows.contact);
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

    fn drawCascades(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, view: view_layer.View, l: math.Vec3, p: *Params) !void {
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

    fn drawOne(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, view: view_layer.View, l: math.Vec3, k: usize, s: Square) !void {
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
        c.drawn[k] = .{ .square = s, .sun = l, .wind = blows, .region = planes, .finer = finer, .turn = c.redraws, .apart = split, .way = std.math.inf(f32) };
        c.redrawn += 1;
        c.redraws += 1;
    }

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
            compute.dispatch(shared.retest_threads / 64);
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

    fn build(c: *Cascades, r: *render.Renderer) !void {
        const d = r.device;
        const st = r.stream.?;
        const draws = try d.createBuffer(.{ .size = shared.list_count * pair_capacity * @sizeOf(shared.Pair), .usage = .{ .storage = true } });
        const far_list = try d.createBuffer(.{ .size = (shared.far_header + @as(u64, st.instance_count)) * 4, .usage = .{ .storage = true } });
        var g: Groups = .{ .instances = st.instances, .select = undefined, .far = undefined, .lists = undefined, .voxels = undefined };
        for (0..2 * cascade_count) |i| {
            const k = i % cascade_count;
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

    fn drawTerrain(c: *Cascades, r: *render.Renderer, frame: *gpu.Frame, t: *const Terrain, l: math.Vec3, p: *Params) !void {
        const d = r.device;
        const across = @sqrt(l[0] * l[0] + l[2] * l[2]);
        if (across < 1e-4) return;
        const u = t.selection.uniform;
        const texel = (t.selection.end - u.origin) / resolution;
        const fall = l[1] / across;
        const base = u.low - 1;
        const per_metre = 1 / (u.high + 1 - base);
        p.terrain = 1;
        p.ground = .{ u.origin, u.origin, texel, resolution };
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
        try std.testing.expect(@abs(at[0]) <= 0.5 * snap / (1 + snap) + 1e-5 and @abs(at[1]) <= 0.5 * snap / (1 + snap) + 1e-5);
        try std.testing.expect(at[2] > 0 and at[2] < 1);
        const up = math.mulVec(s.view_proj, .{ eye[0] + l[0], eye[1] + l[1], eye[2] + l[2], 1 });
        try std.testing.expect(up[2] > at[2]);
        for ([_]f32{ -1, 1 }) |a| for ([_]f32{ -1, 1 }) |b| for ([_]f32{ 0, 200 }) |h| {
            const q = s.x * splat(s.centre[0] + a * s.radius) + s.y * splat(s.centre[1] + b * s.radius);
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
    const cases = [_]struct { from: f32 = 1, to: ?f32, touches: Each, now: Each }{
        .{ .to = 1.1, .touches = .{ true, false, false, false }, .now = .{ true, false, false, false } },
        .{ .from = 30, .to = 30.2, .touches = .{ false, true, false, false }, .now = .{ false, true, false, false } },
        .{ .from = 12.5, .to = 12.9, .touches = .{ true, true, false, false }, .now = .{ true, true, false, false } },
        .{ .from = 11, .to = 11.2, .touches = .{ true, true, false, false }, .now = .{ true, false, false, false } },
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
            try std.testing.expectEqual(touches and !apart, x.?.dirty);
            try std.testing.expectEqual(now and !apart, x.?.now);
            try std.testing.expectEqual(touches and apart, x.?.way > 0);
        }
    };
    var next: usize = 0;
    var kept = fresh;
    kept[0].?.now = true;
    for (&kept) |*x| x.*.?.finer = 0;
    for ([_]usize{ 1, 2, 3, 1 }) |k| {
        var want: Each = .{ true, false, false, false };
        want[k] = true;
        try std.testing.expectEqual(want, Cascades.choose(&kept, &next, @splat(true)));
    }
    kept[1].?.finer = 1;
    next = 2;
    try std.testing.expectEqual(Each{ true, true, true, false }, Cascades.choose(&kept, &next, @splat(true)));
}

test "a region holds the view it was made from, a small turn, and not a large one" {
    const size: [2]u32 = .{ 1920, 1080 };
    const eye: math.Vec3 = .{ 5, 2, 7 };
    const v = view_layer.View.init(size, eye, eye + math.Vec3{ 0, 0, -1 }, std.math.pi / 3.0, 0.1);
    const planes = region(v, 1, 0.1);
    try std.testing.expect(holds(planes, v));
    const turn = struct {
        fn by(angle: f32) math.Vec3 {
            return .{ @sin(angle), 0, -@cos(angle) };
        }
    }.by;
    try std.testing.expect(holds(planes, view_layer.View.init(size, eye, eye + turn(0.02), std.math.pi / 3.0, 0.1)));
    try std.testing.expect(!holds(planes, view_layer.View.init(size, eye, eye + turn(0.3), std.math.pi / 3.0, 0.1)));
    try std.testing.expect(!holds(planes, view_layer.View.init(size, eye + math.Vec3{ 0, 0, 2 }, eye + math.Vec3{ 0, 0, 1 }, std.math.pi / 3.0, 0.1)));
}

test "in the wind the finest cascade is drawn every frame, or every second, and none of the others is forgotten" {
    for ([_]f32{ 0.5, 2 }, [_]u32{ 240, 120 }) |behind, finest| {
        var drawn: [cascade_count]u32 = @splat(0);
        var since: [cascade_count]f32 = @splat(0);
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
    try std.testing.expectEqual([_]bool{ true, false, true, false }, Cascades.sway(.{ false, false, true, false }, .{ 2, 2, 0, 2 }));
    try std.testing.expectEqual(@as([cascade_count]bool, @splat(false)), Cascades.sway(@splat(false), @splat(1)));
}

test "a head that leans turns the picture and its rays alike" {
    const level = view_layer.View.init(.{ 1000, 1000 }, @splat(0), .{ 0, 0, -1 }, std.math.pi / 2.0, 0.1);
    const leant = view_layer.View.tilted(.{ 1000, 1000 }, @splat(0), .{ 0, 0, -1 }, .{ -1, 0, 0 }, std.math.pi / 2.0, 0.1);
    try std.testing.expectApproxEqAbs(0, math.length(leant.ray[1] + level.ray[0]), 1e-6);
    const at = math.mulVec(leant.view_proj, .{ -0.5, 0, -1, 1 });
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), at[1] / at[3], 1e-6);
}

test "shaders repeat these constants" {
    try shared.expectMirrored("shadow.slang", .{ .{ "CASCADES", cascade_count }, .{ "EDGE", edge_texels } });
}

test "layouts match slangc's reflection" {
    try shared.expectLayouts("resolve", .{.{ Params, "shadow" }});
    try shared.expectLayouts("terrainshadow", .{.{ Sweep, "sweep" }});
}
