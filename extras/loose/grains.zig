const std = @import("std");
const bagel = @import("bagel");
const math = @import("math");
const Air = @import("air.zig").Air;
const gpu = bagel.gpu;

pub const Kind = struct {
    count: u32,
    colour: [3]f32,
    density: f32,
    forward: f32 = 0,
    glint: f32 = 0,
    bounce: f32 = 0.1,
    friction: f32 = 0.6,
    many: f32 = 1,
    apart: [2]f32 = .{ 0, 0 },
    flies: f32 = 6,
    lies: f32 = 10,
    adrift: bool = false,
};

pub const Source = struct {
    kind: u32 = 0,
    count: u32,
    at: math.Vec3,
    along: math.Vec3 = @splat(0),
    round: f32 = 0,
    moved: math.Vec3 = @splat(0),
    velocity: math.Vec3 = @splat(0),
    scatter: f32 = 0,
    size: [2]f32,
    uneven: f32 = 0.6,
};

pub const Solid = struct {
    at: math.Vec3,
    half: math.Vec3 = @splat(0),
    radius: f32 = 0,
    turn: math.Quat = .{ 0, 0, 0, 1 },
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
    count: u32 = 0,
    ground: f32 = std.math.floatMax(f32),
};

pub const Grains = struct {
    flight: Flight = .{},
    detail: f32 = 1,
    air: Air,
    lasts: f32 = 0,
    sources: [max_sources]SourceRow = undefined,
    source_count: u32 = 0,
    solids: [max_solids]SolidRow = undefined,
    solid_count: u32 = 0,
    until: f32 = 0,
    fed: bool = false,
    thrown: u32 = 0,
    before: ?bagel.View.Row = null,
    seen: ?struct { depth: gpu.Texture, size: [2]u32 } = null,

    uniform: gpu.Buffer,
    view: gpu.Buffer,
    before_view: gpu.Buffer,
    source_rows: gpu.Buffer,
    solid_rows: gpu.Buffer,
    grains: gpu.Buffer,
    births: gpu.Buffer,
    landings: gpu.Buffer,
    tally: gpu.Buffer,
    large: gpu.Buffer,
    large_tiles: gpu.Buffer,

    born: gpu.ComputePipeline,
    empty: gpu.ComputePipeline,
    fly: gpu.ComputePipeline,
    clear: gpu.ComputePipeline,
    draw_pipelines: [2]gpu.ComputePipeline,
    front: gpu.ComputePipeline,
    large_pipeline: gpu.ComputePipeline,
    veil: gpu.Buffer,
    veil_pipeline: gpu.ComputePipeline,
    veil_group: gpu.BindGroup,
    lay: gpu.RenderPipeline,
    born_group: gpu.BindGroup,
    empty_group: gpu.BindGroup,
    fly_group: ?gpu.BindGroup = null,
    canvas: ?Canvas = null,

    const Canvas = struct {
        size: [2]u32,
        tiles: [2]u32,
        sums: gpu.Buffer,
        reached: gpu.Buffer,
        clear: gpu.BindGroup,
        picture: gpu.Texture,
        lay: bagel.PictureGroups = .{},
        depth: ?gpu.Texture = null,
        draw: [2]gpu.BindGroup = undefined,
        front: gpu.BindGroup = undefined,
        large: gpu.BindGroup = undefined,

        fn deinit(c: Canvas, d: *gpu.Device) void {
            d.destroyTexture(c.picture);
            for ([_]gpu.Buffer{ c.sums, c.reached }) |b| d.destroyBuffer(b);
        }
    };

    pub fn init(d: *gpu.Device, kinds: []const Kind) !Grains {
        const sky_bindings = &bagel.light_bindings;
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
        const view_desc: gpu.BufferDesc = .{ .size = @sizeOf(bagel.View.Row), .usage = .{ .uniform = true, .copy_dst = true } };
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
            p.* = try bagel.flow.compute(d, @embedFile("shaders/graindraw" ++ suffix), &draw_bindings, sky_bindings);
        }
        var air: Air = try .init(d, sky_bindings);
        for (kinds) |k| if (k.apart[0] > 0) {
            air.row.colour = k.colour ++ .{k.forward};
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
            .air = air,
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
        self.air.deinit(d);
    }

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

    pub fn setSolids(self: *Grains, solids: []const Solid) void {
        self.solid_count = @min(solids.len, max_solids);
        for (solids[0..self.solid_count], self.solids[0..self.solid_count]) |s, *row| row.* = .of(s);
    }

    pub fn sweep(self: *Grains) void {
        self.flight.fresh |= 1;
        self.air.row.fresh = 1;
    }

    pub fn restart(self: *Grains) void {
        self.sweep();
        self.forget();
        self.flight.time = 0;
        self.until = 0;
        self.thrown = 0;
    }

    pub fn keepUp(self: *Grains) void {
        self.until = self.flight.time + self.lasts;
    }

    pub fn about(self: *const Grains) bool {
        return self.fed or self.flight.time < self.until;
    }

    pub fn forget(self: *Grains) void {
        self.before = null;
        self.seen = null;
    }

    pub fn move(self: *Grains, s: *const bagel.Stage, depth: gpu.Texture, ground: f32) !void {
        const d = s.device;
        const frame = s.frame;
        const view = s.unjittered;
        const f = &self.flight;
        f.seconds = @min(s.seconds, 0.05);
        f.time += f.seconds;
        f.open = s.environment.lens.open(s.seconds);
        const weather = s.environment.weather;
        const speed = weather.wind_speed;
        f.wind = .{ speed * @cos(weather.wind_direction), 0, speed * @sin(weather.wind_direction), 0.15 + 0.12 * speed };
        f.sources = self.source_count;
        f.solids = self.solid_count;
        f.stamp +%= 1;
        f.ground = ground;
        const seen = self.seen;
        f.known = @intFromBool(self.before != null and seen != null and std.meta.eql(seen.?.depth, depth));
        if (seen) |last| f.scene = .{ @floatFromInt(last.size[0]), @floatFromInt(last.size[1]) };
        const out = d.size();
        f.tiles = .{ (out[0] + tile - 1) / tile, (out[1] + tile - 1) / tile };
        if (self.canvas == null or !std.meta.eql(self.canvas.?.size, out)) f.fresh |= 2;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(f));
        if (self.source_count > 0) d.writeBuffer(self.source_rows, 0, std.mem.sliceAsBytes(self.sources[0..self.source_count]));
        if (self.solid_count > 0) d.writeBuffer(self.solid_rows, 0, std.mem.sliceAsBytes(self.solids[0..self.solid_count]));
        if (self.before) |*b| d.writeBuffer(self.before_view, 0, std.mem.asBytes(b));
        self.air.place(d, view.lod.eye, view.ray[2], f.seconds, f.wind[0..3].*, f.scene, f.known != 0, f.solids);
        const depth_new = seen == null or !std.meta.eql(seen.?.depth, depth);
        if (self.fly_group == null or depth_new)
            self.fly_group = try d.createBindGroup(self.fly, &.{ .{ .buffer = self.uniform }, .{ .buffer = self.before_view }, .{ .texture = depth }, .{ .buffer = self.solid_rows }, .{ .buffer = self.tally }, .{ .buffer = self.grains }, .{ .buffer = self.landings }, .{ .buffer = self.air.uniform }, .{ .texture = self.air.air }, .{ .sampler = self.air.sampler }, .{ .buffer = self.air.handed } });
        run(frame, self.born, self.born_group, groups(f.born + max_births, 64));
        run(frame, self.empty, self.empty_group, 1);
        run(frame, self.fly, self.fly_group.?, groups(f.total, 64));
        for ([_][]const u8{ "grains born", "grains born", "grains fly" }) |name| s.passes.label(name);
        try self.air.blow(s, self.before_view, depth, depth_new, self.solid_rows);
        self.source_count = 0;
        f.born = 0;
        self.seen = .{ .depth = depth, .size = s.size };
    }

    pub fn draw(self: *Grains, s: *const bagel.Stage, depth: gpu.Texture, light: bagel.Lighting, steady: *bagel.Steady) !void {
        const d = s.device;
        const frame = s.frame;
        const picture = steady.colour;
        const out = d.size();
        const f = &self.flight;
        const now = s.unjittered.row(out);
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
            const own = [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = self.view }, .{ .buffer = self.before_view }, .{ .texture = depth }, .{ .buffer = self.grains }, .{ .buffer = c.sums }, .{ .buffer = c.reached }, .{ .buffer = self.tally }, .{ .buffer = self.large }, .{ .buffer = self.large_tiles }, .{ .buffer = self.air.uniform }, .{ .texture = self.air.lit }, .{ .texture = self.air.frost }, .{ .sampler = self.air.sampler }, .{ .buffer = self.veil } };
            for (&c.draw, self.draw_pipelines) |*g, p| g.* = try d.createBindGroup(p, &(own ++ light.resources()));
            const large = [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = self.view }, .{ .texture = depth }, .{ .buffer = self.large }, .{ .buffer = self.large_tiles }, .{ .buffer = self.tally }, .{ .buffer = c.sums }, .{ .buffer = c.reached } };
            c.front = try d.createBindGroup(self.front, large[0..7]);
            c.large = try d.createBindGroup(self.large_pipeline, &large);
            c.depth = depth;
            c.lay = .{};
        }
        try self.air.light(s, light, self.view);
        run(frame, self.clear, c.clear, f.tiles[0] * f.tiles[1]);
        run(frame, self.veil_pipeline, self.veil_group, veil_side * veil_side / 256);
        const k = @intFromBool(s.weather);
        run(frame, self.draw_pipelines[k], c.draw[k], groups(f.total, 64));
        for ([_]gpu.ComputePipeline{ self.front, self.large_pipeline }, [_]gpu.BindGroup{ c.front, c.large }) |pipeline, group| {
            var pass = frame.beginComputePass();
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.dispatchIndirect(self.tally, 3 * 4);
            pass.end();
        }
        const lay_group = try c.lay.get(d, self.lay, picture, &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = self.view }, .{ .texture = depth }, .{ .buffer = c.sums }, .{ .buffer = c.reached }, .{ .buffer = self.veil }, .{ .buffer = self.air.uniform }, .{ .texture = self.air.lit }, .{ .texture = self.air.frost }, .{ .sampler = self.air.sampler }, .{ .texture = picture } } ++ light.resources()));
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = c.picture } });
        pass.setPipeline(self.lay);
        pass.setBindGroup(lay_group);
        pass.draw(3, 1);
        pass.end();
        for ([_][]const u8{ "grains clear", "grains clear", "grains draw", "grains large", "grains large", "grains lay" }) |name| s.passes.label(name);
        self.before = now;
        f.fresh = 0;
        steady.colour = c.picture;
    }
};

fn run(frame: *gpu.Frame, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, count: u32) void {
    var pass = frame.beginComputePass();
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.dispatch(count);
    pass.end();
}

const fine = 0.005;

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

fn vec4(v: math.Vec3, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}

fn dragOn(radius: f32, density: f32, rush: f32) f32 {
    const across = 2 * radius;
    const reynolds = @max(rush * across / 1.33e-5, 1e-3);
    const drag = if (reynolds < 1000) 24 / reynolds * (1 + 0.15 * std.math.pow(f32, reynolds, 0.687)) else 0.44;
    return 0.75 * 1.29 / density * drag / across * @max(rush, 1e-3 * 1.33e-5 / across);
}

test "grains fall as fast as they do in still air" {
    for ([_][3]f32{ .{ 25e-6, 917, 0.066 }, .{ 100e-6, 1000, 0.72 }, .{ 1e-3, 1000, 6.5 }, .{ 0.02, 300, 16.6 } }) |c| {
        var v: f32 = 0;
        for (0..600) |_| v = (v + 9.81 / 60.0) / (1 + dragOn(c[0], c[1], v) / 60.0);
        try std.testing.expectApproxEqRel(c[2], v, 0.12);
    }
}

test "shaders repeat these constants" {
    try bagel.expectConstants("grain.slang", @embedFile("grain.slang"), .{ .{ "GRAIN_KINDS", max_kinds }, .{ "MAX_BIRTHS", max_births }, .{ "MAX_LANDINGS", max_landings }, .{ "MAX_LARGE", max_large }, .{ "MAX_LARGE_TILES", max_large_tiles }, .{ "GRAIN_TILE", tile }, .{ "GRAIN_WORDS", words }, .{ "VEIL_SIDE", veil_side } });
}

test "the shaders read the structs as they are written" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const born = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/grainborn/" ++ format), .{});
        defer born.deinit();
        try bagel.expectLayout(Flight, born.value, "flight");
        try bagel.expectLayout(SourceRow, born.value, "sources");
        try bagel.expectLayout(Grain, born.value, "grains");
        const fly = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/grainfly/" ++ format), .{});
        defer fly.deinit();
        try bagel.expectLayout(SolidRow, fly.value, "solids");
        try bagel.expectLayout(Landing, fly.value, "landings");
    }
}
