//! Loose matter: up to a million grains of snow, dust, sand, gravel or spray in the air and lying about, each its own
//! size, weight and drag, moved and drawn on the GPU alone. A game names its kinds and throws them from sources
//! (`throwGrains`); a shader bears more by laying them in `births`. They fly by the air's drag on them, are carried by
//! the wind, bounce, slide and come to rest on the solids the game names and on what the last frame's depth shows
//! (shaders/grainfly.slang), and what lands is listed in `landings` for whoever takes it up. They are drawn over the
//! finished picture, before the lens, by adding up what each hides and sends of light (shaders/graindraw.slang).
//! Without grains about, a frame costs what it did.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const Flow = @import("flow.zig").Flow;
const Environment = @import("environment.zig").Environment;

pub const Kind = struct {
    /// The most there are of it at a time; the oldest make room. How many of the fine ones are thrown follows the quality.
    count: u32,
    /// The share of light it sends on, linear.
    colour: [3]f32,
    /// Kilograms a cubic metre: 917 for ice, 200 to 400 for a clod of snow, 2600 for sand.
    density: f32,
    /// The share of the sun's light that passes on forwards, as through ice, drops and thin dust: they flare against it.
    forward: f32 = 0,
    /// How strongly its faces flash in the sun, about 1 for ice crystals.
    glint: f32 = 0,
    bounce: f32 = 0.1,
    /// Of its slide against the way it is pressed: loose snow stays on slopes up to 0.7.
    friction: f32 = 0.6,
    /// How many grains each stands for, that drift apart as a puff of dust or fine powder: metres round it at birth, and as
    /// many more for each root of a second.
    many: f32 = 1,
    apart: [2]f32 = .{ 0, 0 },
    /// Seconds it is in the air at most, and lies before it is gone; 0 and it goes as it comes to rest.
    flies: f32 = 6,
    lies: f32 = 10,
    /// Where there is no air and nothing has weight, as in orbit: it goes straight on.
    adrift: bool = false,
};

/// Grains thrown this frame.
pub const Source = struct {
    /// Into the kinds `drawGrains` was given.
    kind: u32 = 0,
    count: u32,
    at: math.Vec3,
    /// From `at` to either end of the edge they come off.
    along: math.Vec3 = @splat(0),
    /// Metres round about it.
    round: f32 = 0,
    /// The way it has gone since the last frame, all along which they come off.
    moved: math.Vec3 = @splat(0),
    /// Metres a second, and as much again any way at random.
    velocity: math.Vec3 = @splat(0),
    scatter: f32 = 0,
    /// Radii in metres, the smallest far the most.
    size: [2]f32,
    /// 0 for an even flow, 1 for one torn into clots and fingers.
    uneven: f32 = 0.6,
};

/// A box, its edges rounded by `radius`, that grains meet; a ball where `half` is nothing.
pub const Solid = struct {
    at: math.Vec3,
    half: math.Vec3 = @splat(0),
    radius: f32 = 0,
    turn: math.Quat = .{ 0, 0, 0, 1 },
    /// Metres and radians a second, over the way it came since the last frame.
    velocity: math.Vec3 = @splat(0),
    spin: math.Vec3 = @splat(0),
};

pub const max_kinds = 16;
pub const max_sources = 64;
pub const max_solids = 64;
const max_births = 65536;
pub const max_landings = 65536;
const max_large = 8192;
const max_large_tiles = 16384;
const tile = 16;
const words = 5;
const veil_side = 2048;

/// Mirror shaders/grain.slang.
pub const Grain = extern struct { at: [3]f32, form: u32, flight: [2]u32, seed: u32, mass: f32 };
pub const Landing = extern struct { at: [3]f32, mass: f32, velocity: [3]f32, kind: u32 };
const LargeGrain = extern struct { lanes: [8][4]f32 };
const KindRow = extern struct { colour: [4]f32 = @splat(0), look: [4]f32 = @splat(0), touch: [4]f32 = @splat(0), first: u32 = 0, count: u32 = 0, many: f32 = 1, adrift: u32 = 0 };
pub const SourceRow = extern struct { at: [4]f32, along: [4]f32, moved: [4]f32, velocity: [4]f32, size: [2]f32, kind: u32, first: u32, count: u32, seed: u32, pad: [2]u32 = @splat(0) };
pub const SolidRow = extern struct {
    at: [4]f32,
    half: [4]f32,
    turn: [4]f32,
    velocity: [4]f32,
    spin: [4]f32,

    pub fn of(s: Solid) SolidRow {
        return .{ .at = vec4(s.at, s.radius), .half = vec4(s.half, 0), .turn = s.turn, .velocity = vec4(s.velocity, 0), .spin = vec4(s.spin, 0) };
    }
};
pub const Flight = extern struct {
    kinds: [max_kinds]KindRow = @splat(.{}),
    wind: [4]f32 = @splat(0),
    scene: [2]f32 = @splat(1),
    tiles: [2]u32 = @splat(1),
    seconds: f32 = 0,
    time: f32 = 0,
    open: f32 = 0,
    total: u32 = 0,
    sources: u32 = 0,
    born: u32 = 0,
    solids: u32 = 0,
    known: u32 = 0,
    fresh: u32 = 1,
    stamp: u32 = 1,
    /// 1 to count those about into the seventh word of the tally.
    count: u32 = 0,
    /// How high the loose ground is under the eye, or as high as can be where none was laid.
    ground: f32 = std.math.floatMax(f32),
};

pub const Grains = struct {
    flight: Flight = .{},
    /// `Loose.grains` in pack.zig.
    detail: f32 = 1,
    /// The air they fly in.
    flow: Flow,
    /// Seconds each kind may be about.
    lasts: f32 = 0,
    sources: [max_sources]SourceRow = undefined,
    source_count: u32 = 0,
    solids: [max_solids]SolidRow = undefined,
    solid_count: u32 = 0,
    /// Of `flight.time`, till when there may be grains about.
    until: f32 = 0,
    /// Set by whoever bears grains on the GPU, for as long as it may.
    fed: bool = false,
    thrown: u32 = 0,
    /// The last frame's view, for its depth and the way things went.
    before: ?shared.View = null,
    /// The depth it left, which goes with the targets.
    seen: ?struct { depth: gpu.Texture, size: [2]u32 } = null,

    uniform: gpu.Buffer,
    view: gpu.Buffer,
    before_view: gpu.Buffer,
    source_rows: gpu.Buffer,
    solid_rows: gpu.Buffer,
    grains: gpu.Buffer,
    /// What shaders ask to be born the next frame, counted in the tally's first word, and what has landed in this one,
    /// counted in its second (shaders/grain.slang).
    births: gpu.Buffer,
    landings: gpu.Buffer,
    tally: gpu.Buffer,
    large: gpu.Buffer,
    large_tiles: gpu.Buffer,

    born: gpu.ComputePipeline,
    empty: gpu.ComputePipeline,
    fly: gpu.ComputePipeline,
    clear: gpu.ComputePipeline,
    /// Without and with weather.
    draw_pipelines: [2]gpu.ComputePipeline,
    front: gpu.ComputePipeline,
    large_pipeline: gpu.ComputePipeline,
    /// How thick they lie before the sun, a texel of a square across its way.
    veil: gpu.Buffer,
    veil_pipeline: gpu.ComputePipeline,
    veil_group: gpu.BindGroup,
    lay: gpu.RenderPipeline,
    born_group: gpu.BindGroup,
    empty_group: gpu.BindGroup,
    fly_group: ?gpu.BindGroup = null,
    canvas: ?Canvas = null,

    /// For one size of the surface.
    const Canvas = struct {
        size: [2]u32,
        tiles: [2]u32,
        sums: gpu.Buffer,
        reached: gpu.Buffer,
        clear: gpu.BindGroup,
        picture: gpu.Texture,
        lay: @import("lens.zig").Lens.Groups = .{},
        /// For one depth of the scene.
        depth: ?gpu.Texture = null,
        draw: [2]gpu.BindGroup = undefined,
        front: gpu.BindGroup = undefined,
        large: gpu.BindGroup = undefined,

        fn deinit(c: Canvas, d: *gpu.Device) void {
            d.destroyTexture(c.picture);
            for ([_]gpu.Buffer{ c.sums, c.reached }) |b| d.destroyBuffer(b);
        }
    };

    pub fn init(d: *gpu.Device, kinds: []const Kind, sky_bindings: []const gpu.Binding) !Grains {
        if (kinds.len == 0 or kinds.len > max_kinds) return error.GrainKinds;
        var flight: Flight = .{};
        var lasts: f32 = 0;
        for (kinds, flight.kinds[0..kinds.len]) |k, *row| {
            row.* = .{
                .colour = k.colour ++ .{k.density},
                .look = .{ k.forward, k.glint, k.flies, k.lies },
                .touch = .{ k.bounce, k.friction, k.apart[0], k.apart[1] },
                .many = k.many,
                .adrift = @intFromBool(k.adrift),
                .first = flight.total,
                .count = k.count,
            };
            flight.total += k.count;
            lasts = @max(lasts, k.flies + k.lies);
        }
        const storage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true, .copy_src = true };
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Flight), .usage = .{ .uniform = true, .copy_dst = true } });
        const view_desc: gpu.BufferDesc = .{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } };
        const source_rows = try d.createBuffer(.{ .size = max_sources * @sizeOf(SourceRow), .usage = storage });
        const grains = try d.createBuffer(.{ .size = @as(u64, @max(1, flight.total)) * @sizeOf(Grain), .usage = storage });
        const births = try d.createBuffer(.{ .size = max_births * @sizeOf(Grain), .usage = storage });
        const tally = try d.createBuffer(.{ .size = 4 * (8 + max_kinds), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
        const born = try compute(d, @embedFile("shaders/grainborn"), 64, &.{ .uniform, .storage, .storage, .storage, .storage });
        const empty = try compute(d, @embedFile("shaders/grainempty"), 64, &.{ .uniform, .storage });
        const draw_bindings = [_]gpu.Binding{ .uniform, .uniform, .uniform, .texture, .storage, .storage, .storage, .storage, .storage, .storage, .uniform, .texture, .texture, .sampler, .storage };
        const large_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .storage, .storage, .storage, .storage, .storage };
        var draw_pipelines: [2]gpu.ComputePipeline = undefined;
        inline for (&draw_pipelines, .{ "", "_weather" }) |*p, suffix| {
            p.* = try @import("flow.zig").compute(d, @embedFile("shaders/graindraw" ++ suffix), &draw_bindings, sky_bindings);
        }
        var flow: Flow = try .init(d, sky_bindings);
        // shortcut: what hangs has one colour, that of the first kind that drifts apart; give each cell its own once two do at once.
        for (kinds) |k| if (k.apart[0] > 0) {
            flow.row.colour = k.colour ++ .{k.forward};
            break;
        };
        const veil = try d.createBuffer(.{ .size = veil_side * veil_side * 4, .usage = .{ .storage = true } });
        const veil_pipeline = try compute(d, @embedFile("shaders/veilclear"), 256, &.{.storage});
        var lay_bindings: [32]gpu.Binding = undefined;
        const own = [_]gpu.Binding{ .uniform, .uniform, .texture, .storage, .storage, .storage, .uniform, .texture, .texture, .sampler, .texture };
        @memcpy(lay_bindings[0..own.len], &own);
        @memcpy(lay_bindings[own.len..][0..sky_bindings.len], sky_bindings);
        return .{
            .flight = flight,
            .flow = flow,
            .veil = veil,
            .veil_pipeline = veil_pipeline,
            .veil_group = try d.createBindGroup(veil_pipeline, &.{.{ .buffer = veil }}),
            .lasts = lasts,
            .uniform = uniform,
            .view = try d.createBuffer(view_desc),
            .before_view = try d.createBuffer(view_desc),
            .source_rows = source_rows,
            .solid_rows = try d.createBuffer(.{ .size = max_solids * @sizeOf(SolidRow), .usage = storage }),
            .grains = grains,
            .births = births,
            .landings = try d.createBuffer(.{ .size = max_births * @sizeOf(Landing), .usage = storage }),
            .tally = tally,
            .large = try d.createBuffer(.{ .size = max_large * @sizeOf(LargeGrain), .usage = storage }),
            .large_tiles = try d.createBuffer(.{ .size = max_large_tiles * 8, .usage = storage }),
            .born = born,
            .empty = empty,
            .fly = try compute(d, @embedFile("shaders/grainfly"), 64, &.{ .uniform, .uniform, .texture, .storage, .storage, .storage, .storage, .uniform, .texture, .sampler, .storage }),
            .clear = try compute(d, @embedFile("shaders/grainclear"), 256, &.{ .uniform, .storage, .storage }),
            .draw_pipelines = draw_pipelines,
            .front = try compute(d, @embedFile("shaders/grainlarge_front"), 256, large_bindings[0 .. large_bindings.len - 1]),
            .large_pipeline = try compute(d, @embedFile("shaders/grainlarge"), 256, &large_bindings),
            .lay = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grainlay")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = lay_bindings[0 .. own.len + sky_bindings.len] }),
            .born_group = try d.createBindGroup(born, &.{ .{ .buffer = uniform }, .{ .buffer = source_rows }, .{ .buffer = births }, .{ .buffer = tally }, .{ .buffer = grains } }),
            .empty_group = try d.createBindGroup(empty, &.{ .{ .buffer = uniform }, .{ .buffer = tally } }),
        };
    }

    fn compute(d: *gpu.Device, code: []const u8, size: u32, bindings: []const gpu.Binding) !gpu.ComputePipeline {
        return d.createComputePipeline(.{ .module = try d.createShaderModule(code), .entry = "cs_main", .workgroup_size = size, .bindings = bindings });
    }

    pub fn deinit(self: *Grains, d: *gpu.Device) void {
        if (self.canvas) |c| c.deinit(d);
        for ([_]gpu.Buffer{ self.uniform, self.view, self.before_view, self.source_rows, self.solid_rows, self.grains, self.births, self.landings, self.tally, self.large, self.large_tiles, self.veil }) |b| d.destroyBuffer(b);
        self.flow.deinit(d);
    }

    /// Past `max_sources` a frame the rest are left out.
    pub fn throw(self: *Grains, s: Source) void {
        if (s.count == 0 or self.source_count == max_sources) return;
        const count: u32 = if (s.size[1] < fine) @intFromFloat(@ceil(@as(f32, @floatFromInt(s.count)) * self.detail)) else s.count;
        self.sources[self.source_count] = .{
            .at = vec4(s.at, s.round),
            .along = vec4(s.along, s.uneven),
            .moved = vec4(s.moved, s.scatter),
            .velocity = vec4(s.velocity, 0),
            .size = sized(s.size, self.detail),
            .kind = s.kind,
            .first = self.flight.born,
            .count = count,
            .seed = self.thrown,
        };
        self.source_count += 1;
        self.flight.born += count;
        self.thrown +%= 1;
        self.until = self.flight.time + self.lasts;
    }

    /// In place of any before; past `max_solids` the rest are left out.
    pub fn setSolids(self: *Grains, solids: []const Solid) void {
        self.solid_count = @min(solids.len, max_solids);
        for (solids[0..self.solid_count], self.solids[0..self.solid_count]) |s, *row| row.* = .of(s);
    }

    /// Away with all there are and what hangs in the air, from the next frame on.
    pub fn sweep(self: *Grains) void {
        self.flight.fresh |= 1;
        self.flow.row.fresh = 1;
    }

    /// As if none had ever been about.
    pub fn restart(self: *Grains) void {
        self.sweep();
        self.forget();
        self.flight.time = 0;
        self.until = 0;
        self.thrown = 0;
    }

    /// Another part of the renderer may bear some this frame.
    pub fn keepUp(self: *Grains) void {
        self.until = self.flight.time + self.lasts;
    }

    pub fn about(self: *const Grains) bool {
        return self.fed or self.flight.time < self.until;
    }

    /// The last frame's view and depth, when they are not kept up.
    pub fn forget(self: *Grains) void {
        self.before = null;
        self.seen = null;
    }

    /// Bears and moves them, at a frame's start, against the depth the last one left. `label` names passes.
    pub fn move(self: *Grains, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, view: render.View, e: Environment, shutter_open: f32) !void {
        const f = &self.flight;
        f.seconds = @min(r.frame_seconds, 0.05);
        f.time += f.seconds;
        f.open = shutter_open;
        const speed = e.weather.wind_speed;
        f.wind = .{ speed * @cos(e.weather.wind_direction), 0, speed * @sin(e.weather.wind_direction), 0.15 + 0.12 * speed };
        f.sources = self.source_count;
        f.solids = self.solid_count;
        f.stamp +%= 1;
        f.ground = if (r.pack) |*p| p.height(view.lod.eye[0], view.lod.eye[2]) else std.math.floatMax(f32);
        const seen = self.seen;
        const depth = if (r.targets) |t| t.depth else return;
        f.known = @intFromBool(self.before != null and seen != null and std.meta.eql(seen.?.depth, depth));
        if (seen) |s| f.scene = .{ @floatFromInt(s.size[0]), @floatFromInt(s.size[1]) };
        const out = d.size();
        f.tiles = .{ (out[0] + tile - 1) / tile, (out[1] + tile - 1) / tile };
        if (self.canvas == null or !std.meta.eql(self.canvas.?.size, out)) f.fresh |= 2;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(f));
        if (self.source_count > 0) d.writeBuffer(self.source_rows, 0, std.mem.sliceAsBytes(self.sources[0..self.source_count]));
        if (self.solid_count > 0) d.writeBuffer(self.solid_rows, 0, std.mem.sliceAsBytes(self.solids[0..self.solid_count]));
        if (self.before) |*b| d.writeBuffer(self.before_view, 0, std.mem.asBytes(b));
        self.flow.place(d, view.lod.eye, view.ray[2], f.seconds, f.wind[0..3].*, f.scene, f.known != 0, f.solids);
        const depth_new = seen == null or !std.meta.eql(seen.?.depth, depth);
        if (self.fly_group == null or depth_new)
            self.fly_group = try d.createBindGroup(self.fly, &.{ .{ .buffer = self.uniform }, .{ .buffer = self.before_view }, .{ .texture = depth }, .{ .buffer = self.solid_rows }, .{ .buffer = self.tally }, .{ .buffer = self.grains }, .{ .buffer = self.landings }, .{ .buffer = self.flow.uniform }, .{ .texture = self.flow.air }, .{ .sampler = self.flow.sampler }, .{ .buffer = self.flow.handed } });
        run(frame, self.born, self.born_group, groups(f.born + max_births, 64));
        run(frame, self.empty, self.empty_group, 1);
        run(frame, self.fly, self.fly_group.?, groups(f.total, 64));
        for ([_][]const u8{ "grains born", "grains born", "grains fly" }) |name| r.label(name);
        try self.flow.blow(d, frame, r, self.before_view, depth, depth_new, self.solid_rows);
        self.source_count = 0;
        f.born = 0;
    }

    /// Lays them over `picture`, the frame's at the surface's size, before what `scene` shows, `size` pixels
    /// of it, or `cloud` where a thick one hides that. What it returns is good until the next frame.
    pub fn draw(self: *Grains, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, view: render.View, picture: gpu.Texture, scene: gpu.Texture, cloud: ?gpu.Texture, size: [2]u32, weather: bool) !gpu.Texture {
        const depth = cloud orelse scene;
        const out = d.size();
        const f = &self.flight;
        const now = viewOf(view, out);
        d.writeBuffer(self.view, 0, std.mem.asBytes(&now));
        if (self.before == null) d.writeBuffer(self.before_view, 0, std.mem.asBytes(&now));
        if (self.canvas == null or !std.meta.eql(self.canvas.?.size, out)) {
            if (self.canvas) |c| c.deinit(d);
            self.canvas = null;
            const count = f.tiles[0] * f.tiles[1];
            const sums = try d.createBuffer(.{ .size = @as(u64, count) * tile * tile * words * 4, .usage = .{ .storage = true } });
            const reached = try d.createBuffer(.{ .size = @as(u64, count) * 4, .usage = .{ .storage = true } });
            self.canvas = .{
                .size = out,
                .tiles = f.tiles,
                .sums = sums,
                .reached = reached,
                .clear = try d.createBindGroup(self.clear, &.{ .{ .buffer = self.uniform }, .{ .buffer = sums }, .{ .buffer = reached } }),
                .picture = try d.createTexture(.{ .width = out[0], .height = out[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }),
            };
        }
        const c = &self.canvas.?;
        if (c.depth == null or !std.meta.eql(c.depth.?, depth)) {
            const own = [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = self.view }, .{ .buffer = self.before_view }, .{ .texture = depth }, .{ .buffer = self.grains }, .{ .buffer = c.sums }, .{ .buffer = c.reached }, .{ .buffer = self.tally }, .{ .buffer = self.large }, .{ .buffer = self.large_tiles }, .{ .buffer = self.flow.uniform }, .{ .texture = self.flow.lit }, .{ .texture = self.flow.frost }, .{ .sampler = self.flow.sampler }, .{ .buffer = self.veil } };
            for (&c.draw, self.draw_pipelines) |*g, p| g.* = try d.createBindGroup(p, &(own ++ r.sky.resources()));
            const large = [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = self.view }, .{ .texture = depth }, .{ .buffer = self.large }, .{ .buffer = self.large_tiles }, .{ .buffer = self.tally }, .{ .buffer = c.sums }, .{ .buffer = c.reached } };
            c.front = try d.createBindGroup(self.front, large[0..7]);
            c.large = try d.createBindGroup(self.large_pipeline, &large);
            c.depth = depth;
            c.lay = .{};
        }
        try self.flow.light(d, frame, r, self.view, weather);
        run(frame, self.clear, c.clear, f.tiles[0] * f.tiles[1]);
        run(frame, self.veil_pipeline, self.veil_group, veil_side * veil_side / 256);
        const k = @intFromBool(weather);
        run(frame, self.draw_pipelines[k], c.draw[k], groups(f.total, 64));
        for ([_]gpu.ComputePipeline{ self.front, self.large_pipeline }, [_]gpu.BindGroup{ c.front, c.large }) |pipeline, group| {
            var pass = frame.beginComputePass();
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.dispatchIndirect(self.tally, 3 * 4);
            pass.end();
        }
        const lay_group = try c.lay.get(d, self.lay, picture, &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = self.view }, .{ .texture = depth }, .{ .buffer = c.sums }, .{ .buffer = c.reached }, .{ .buffer = self.veil }, .{ .buffer = self.flow.uniform }, .{ .texture = self.flow.lit }, .{ .texture = self.flow.frost }, .{ .sampler = self.flow.sampler }, .{ .texture = picture } } ++ r.sky.resources()));
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = c.picture } });
        pass.setPipeline(self.lay);
        pass.setBindGroup(lay_group);
        pass.draw(3, 1);
        pass.end();
        for ([_][]const u8{ "grains clear", "grains clear", "grains draw", "grains large", "grains large", "grains lay" }) |name| r.label(name);
        self.keep(view, out, scene, size);
        f.fresh = 0;
        return c.picture;
    }

    fn keep(self: *Grains, view: render.View, out: [2]u32, depth: gpu.Texture, size: [2]u32) void {
        self.before = viewOf(view, out);
        self.seen = .{ .depth = depth, .size = size };
    }
};

fn run(frame: *gpu.Frame, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, count: u32) void {
    var pass = frame.beginComputePass();
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.dispatch(count);
    pass.end();
}

/// Metres of radius under which grains are fewer and wider at a lower quality.
const fine = 0.005;

/// Radii that cover as much when there are `detail` times as many.
pub fn sized(size: [2]f32, detail: f32) [2]f32 {
    if (size[1] >= fine) return size;
    const wider = 1 / @sqrt(detail);
    return .{ size[0] * wider, size[1] * wider };
}

test sized {
    try std.testing.expectEqual([2]f32{ 0.002, 0.004 }, sized(.{ 0.001, 0.002 }, 0.25));
    try std.testing.expectEqual([2]f32{ 0.001, 0.02 }, sized(.{ 0.001, 0.02 }, 0.25));
}

fn groups(threads: u32, size: u32) u32 {
    return (threads + size - 1) / size;
}

/// `view` over the whole surface, without the anti-aliasing's shift.
pub fn viewOf(view: render.View, out: [2]u32) shared.View {
    var v = std.mem.zeroes(shared.View);
    v.view_proj = @bitCast(view.unjittered);
    v.eye = vec4(view.lod.eye, 0);
    v.ray_x = vec4(view.ray[0], 0);
    v.ray_y = vec4(view.ray[1], 0);
    v.ray_z = vec4(view.ray[2], 0);
    v.size = .{ @floatFromInt(out[0]), @floatFromInt(out[1]) };
    v.proj_px = view.lod.proj_px;
    v.near = view.lod.near;
    return v;
}

fn vec4(v: math.Vec3, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}

/// `dragOn` in shaders/grain.slang.
fn dragOn(radius: f32, density: f32, rush: f32) f32 {
    const across = 2 * radius;
    const reynolds = @max(rush * across / 1.33e-5, 1e-3);
    const drag = if (reynolds < 1000) 24 / reynolds * (1 + 0.15 * std.math.pow(f32, reynolds, 0.687)) else 0.44;
    return 0.75 * 1.29 / density * drag / across * @max(rush, 1e-3 * 1.33e-5 / across);
}

test "grains fall as fast as they do in still air" {
    // Radius in metres, density, metres a second: a fine ice crystal, a drizzle drop, a rain drop and a clod of snow.
    for ([_][3]f32{ .{ 25e-6, 917, 0.066 }, .{ 100e-6, 1000, 0.72 }, .{ 1e-3, 1000, 6.5 }, .{ 0.02, 300, 16.6 } }) |c| {
        var v: f32 = 0;
        for (0..600) |_| v = (v + 9.81 / 60.0) / (1 + dragOn(c[0], c[1], v) / 60.0);
        try std.testing.expectApproxEqRel(c[2], v, 0.12);
    }
}

test "shaders repeat these constants" {
    try shared.expectMirrored("grain.slang", .{ .{ "GRAIN_KINDS", max_kinds }, .{ "MAX_BIRTHS", max_births }, .{ "MAX_LANDINGS", max_landings }, .{ "MAX_LARGE", max_large }, .{ "MAX_LARGE_TILES", max_large_tiles }, .{ "GRAIN_TILE", tile }, .{ "GRAIN_WORDS", words }, .{ "VEIL_SIDE", veil_side } });
}
