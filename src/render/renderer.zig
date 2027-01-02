const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const MeshId = @import("mesh.zig").MeshId;
const View = @import("view.zig").View;
const Environment = @import("environment.zig").Environment;
const Stage = @import("stage.zig").Stage;
const pictures = @import("pictures.zig");
const Solids = @import("solids.zig").Solids;
const lighting = @import("lighting.zig");
const Lighting = lighting.Lighting;
const Sky = @import("sky.zig").Sky;
const terrain = @import("terrain.zig");
const Terrain = terrain.Terrain;
const canopy_layer = @import("canopy.zig");
const Canopy = canopy_layer.Canopy;
const Grass = @import("grass.zig").Grass;
const streamed = @import("streamed.zig");
const shadow = @import("shadow.zig");
const gi = @import("gi.zig");
const Meter = @import("meter.zig").Meter;
const world = @import("../world/world.zig");
const Smoothing = @import("smoothing.zig").Smoothing;
const lens_layer = @import("lens.zig");
const Lens = lens_layer.Lens;
const Screen = @import("screen.zig").Screen;
const Between = @import("between.zig").Between;
const wind = @import("wind.zig");
const water = @import("water.zig");
const extras_layer = @import("extras.zig");
const falls = @import("falls.zig");
const Skin = @import("skin.zig").Skin;
const live = @import("live.zig");
const sea_layer = @import("sea.zig");
const world_format = @import("world_format");

pub const Instance = shared.Instance;

pub const Renderer = struct {
    device: *gpu.Device,
    view_buffer: gpu.Buffer,
    passes: @import("passes.zig").Passes = .{},
    before_sky: usize = 0,
    extras: extras_layer.Extras = .{},
    renewed: u32 = 0,
    targets: ?Targets = null,
    wind_now: shared.Wind = .{},
    sky: Sky,
    solids: Solids,
    shadows: shadow.Cascades,
    bounce: gi.Clipmap,
    terrain: ?Terrain = null,
    canopy: ?Canopy = null,
    canopy_start: f32 = 0,
    grass: ?Grass = null,
    water: ?water.Water = null,
    live_detail: live.Detail = .{},
    falls: ?falls.Falls = null,
    cascade: ?@import("cascade.zig").Cascade = null,
    surf: ?@import("surf.zig").Surf = null,
    plunge: ?@import("plunge.zig").Plunge = null,
    skin: ?Skin = null,
    meter: Meter,
    smoothing: Smoothing,
    lens: ?Lens = null,
    screen: Screen,
    between: Between = .{},
    lens_on: bool = true,
    grade_on: bool = true,
    show: shared.Show = .picture,
    frame_seconds: f32 = 1.0 / 60.0,
    quality: extras_layer.Quality = .auto,

    pub const Targets = struct {
        water: ?water.Water.Target,
        falls: ?falls.Falls.Groups,
        skin: ?Skin.Target,
    };

    pub fn init(d: *gpu.Device) !Renderer {
        const view_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } });
        return .{
            .device = d,
            .view_buffer = view_buffer,
            .sky = try .init(d),
            .solids = try .init(d, view_buffer),
            .shadows = try .init(d),
            .bounce = try .init(d),
            .skin = if (@import("build_options").spreads) try .init(d) else null,
            .meter = try .init(d),
            .smoothing = try .init(d),
            .screen = try .init(d),
        };
    }

    pub fn deinit(self: *Renderer, allocator: std.mem.Allocator) void {
        self.smoothing.deinit(self.device);
        self.between.deinit(self.device);
        self.solids.deinit(allocator);
        if (self.terrain) |*t| t.deinit(allocator);
        if (self.bounce.rooms) |*x| if (x.rays) |*rays| rays.deinit(allocator);
        if (self.canopy) |*c| c.deinit(allocator);
        if (self.water) |*w| w.deinit(allocator);
        extras_layer.deinit(&self.extras, self.device, allocator);
        if (self.falls) |*f| f.deinit(allocator);
        if (self.cascade) |*c| c.deinit(self.device);
        if (self.surf) |*s| s.deinit(self.device);
        if (self.plunge) |*p| p.deinit(self.device);
        if (self.grass) |*g| g.deinit(allocator);
    }

    pub fn lights(self: *const Renderer) Lighting {
        return .{ .sky = &self.sky, .shadows = &self.shadows.maps, .bounced = &self.bounce.light };
    }

    pub fn drawWorld(self: *Renderer, allocator: std.mem.Allocator, w: *const world.World, world_kinds: []const streamed.Kind, layers: []const terrain.Layer) !void {
        self.terrain = try .init(self.device, allocator, w.index, w.ground, layers, self.solids.texture_size, lighting.bindings, self.lights().resources());
        self.grass = try Grass.init(self.device, allocator, &self.terrain.?, layers, self.view_buffer, lighting.bindings, self.lights().resources());
        self.solids.streamed = try .init(allocator, w, world_kinds);
        var leaves: canopy_layer.Leaves = .{};
        for (world_kinds, w.index.kind_totals) |k, n| if (k.mesh) |m| leaves.add(self.solids.baked.items[m], n);
        self.terrain.?.selection.uniform.leaf = leaves.mean();
        self.solids.stale = true;
    }

    pub fn drawCanopy(self: *Renderer, allocator: std.mem.Allocator, shape: []const u8, look: []const u8, handover: f32) !void {
        const t = if (self.terrain) |*t| t else return error.NoWorldDrawn;
        self.canopy = try .init(self.device, allocator, t, self.view_buffer, shape, look, lighting.bindings, self.lights().resources());
        if (self.grass) |*g| {
            const shelter = try allocator.alloc(u8, @as(usize, g.texels) * g.texels);
            allocator.free(g.shelter);
            g.shelter = shelter;
            for (shelter, 0..) |*v, i| v.* = world_format.canopyCover(shape, g.texels, i);
        }
        self.solids.far.handover = handover;
        self.canopy_start = handover;
        self.bounce.groups = null;
        if (self.water != null) if (self.solids.targets) |targets| try self.buildTargets(targets.size);
    }

    pub fn drawWater(self: *Renderer, allocator: std.mem.Allocator, lines: []const world_format.StreamLine, ground: world_format.Ground, medium: water.Medium, sea: ?sea_layer.Settings) !void {
        var new: water.Water = try .init(self.device, allocator, lines, ground, &self.terrain.?, medium, if (sea) |s| try .init(self.device, allocator, ground, s, lighting.bindings) else null, self.live_detail, lighting.bindings);
        if (self.water) |*w| {
            new.on = w.on;
            new.ripples = w.ripples;
            new.live.on = w.live.on;
            new.live.setPosts(w.live.posts[0..w.live.post_count]);
            w.live.deinit(self.device);
            w.deinit(allocator);
        }
        self.water = new;
        self.stirWater();
        if (self.solids.targets) |t| try self.buildTargets(t.size);
    }

    pub fn setSea(self: *Renderer, allocator: std.mem.Allocator, ground: world_format.Ground, sea: ?sea_layer.Settings) !void {
        if (self.water) |*w| if (w.sea) |*s| return s.set(self.device, allocator, sea);
        if (sea == null) return;
        const lines: []const world_format.StreamLine, const medium: water.Medium = if (self.water) |w| .{ w.lines, w.medium } else .{ &.{}, .{ .absorption = @splat(0), .scattering = @splat(0) } };
        try self.drawWater(allocator, lines, ground, medium, sea);
    }

    pub fn drawFalls(self: *Renderer, allocator: std.mem.Allocator, strands: []const falls.Strand, sheets: []const falls.Sheet) !void {
        if (self.falls) |*f| {
            try f.set(self.device, allocator, strands, sheets);
        } else {
            if (strands.len + sheets.len == 0) return;
            self.falls = try .init(self.device, allocator, strands, sheets, lighting.bindings);
            if (self.solids.targets) |t| try self.buildTargets(t.size);
        }
        self.stirWater();
    }

    pub fn setMarks(self: *Renderer, squares: gpu.Texture) !void {
        const t = if (self.terrain) |*t| t else return error.NoWorldDrawn;
        try t.setMarks(self.device, squares, lighting.bindings, self.lights().resources());
    }

    fn stirWater(self: *Renderer) void {
        const w = if (self.water) |*w| w else return;
        const f = if (self.falls) |*f| f else return w.live.setPours(&.{});
        var pours: [falls.max_strands]live.Pour = undefined;
        for (pours[0..f.strands.len], f.strands) |*p, s| p.* = s.foot();
        w.live.setPours(pours[0..f.strands.len]);
    }

    pub fn applyWorld(self: *Renderer, changes: []const world.Change) void {
        if (self.solids.streamed == null) return;
        self.solids.apply(changes);
        if (changes.len > 0) {
            self.shadows.invalidate();
            self.bounce.invalidate();
        }
    }

    pub fn addInstances(self: *Renderer, allocator: std.mem.Allocator, mesh: MeshId, instances: []const Instance) !void {
        try self.solids.addInstances(allocator, self.lights(), mesh, instances);
    }

    pub fn stirInstance(self: *Renderer, index: usize) void {
        const m = self.solids.stir(index);
        self.shadows.moved(m.spheres, m.way, m.apart);
    }

    pub fn moveInstance(self: *Renderer, index: usize, to: Instance) void {
        const m = self.solids.move(index, to) orelse return;
        self.shadows.moved(m.spheres, m.way, m.apart);
        self.bounce.moved(m.spheres, m.voxels);
    }

    pub fn render(self: *Renderer, allocator: std.mem.Allocator, frame: *gpu.Frame, straight: View, wanted: Environment) !void {
        if (!@import("build_options").wide_lens and wanted.lens.wide != 0) return error.WideLensLeftOut;
        const environment = self.shown(wanted);
        const unjittered = straight.through(wanted.lens.wide);
        self.passes.count = 0;
        var stage: Stage = .{
            .device = self.device,
            .frame = frame,
            .allocator = allocator,
            .passes = &self.passes,
            .environment = &environment,
            .uniform = self.view_buffer,
            .view = unjittered,
            .unjittered = unjittered,
            .size = self.device.size(),
            .seconds = self.frame_seconds,
            .show = self.show,
        };
        self.smoothing.shake(&stage);
        try self.prepare(&stage);
        const solids = &self.solids;
        const light = self.lights();
        const ground: ?*const Terrain = if (self.terrain) |*t| t else null;
        var veil: ?shadow.Veil = null;
        var given = self.give(&stage, &veil);
        try extras_layer.each(&self.extras, .simulate, .{&given});
        const wet = try self.moveWater(&stage);
        if (solids.bender) |*b| b.draw(stage.device, frame);

        self.before_sky = self.passes.count;
        self.sky.update(frame, environment, unjittered, stage.salt);
        stage.weather = self.sky.weather;
        given.weather = self.sky.weather;
        const seen = try self.find(&stage, &given);
        try self.shadows.draw(&stage, solids, light, ground, veil, self.bounce.weigh(&stage, self.sky.clouds));
        try self.bounce.draw(&stage, solids, light, ground, if (self.canopy) |c| c.horizons else null, self.hides());
        if (self.drawnGrass()) |g| {
            self.passes.label("grass light");
            g.lightBlades(frame, stage.weather);
        }
        given.rooms = if (self.bounce.settings.enabled and self.bounce.settings.rooms) if (self.bounce.rooms) |*x| &x.near else null else null;
        self.bounce.glazing.mirrored = false;
        try extras_layer.each(&self.extras, .shadow, .{&given});

        var scene = try self.colour(&stage, &given, seen);
        try extras_layer.each(&self.extras, .colour, .{&given});
        std.debug.assert(std.meta.eql(given.colour, scene.colour) and std.meta.eql(given.depth, scene.depth));
        if (wet.any) try self.layWater(&stage, wet, seen, &scene);
        scene.flow = self.flow(&stage, wet);
        given.colour = scene.colour;
        given.depth = scene.depth;
        try extras_layer.each(&self.extras, .seeThrough, .{&given});
        scene.colour = given.colour;
        scene.depth = given.depth;

        const bright = try self.meter.measure(&stage, scene);
        const lens = try Lens.ready(&self.lens, &stage);
        if (lens) |l| try l.focus(&stage, &scene, bright, &self.bounce.light);
        self.smoothing.wants_motion = environment.lens.shutter > 0 or self.between.wanted();
        var steady = try self.smoothing.draw(&stage, solids, scene, bright, if (self.drawnGrass()) |g| g.blades else null, if (self.sky.planet) |p| p.motion else @splat(@splat(0)));
        if (lens) |l| try l.smear(&stage, &steady);
        given.colour = steady.colour;
        given.depth = seen.depth;
        try extras_layer.each(&self.extras, .afterSmoothing, .{&given});
        steady.colour = given.colour;
        if (given.covered) scene.colour = steady.colour;
        if (lens) |l| try l.spread(&stage, scene, steady);
        const to = try self.between.target(stage.device, frame, self.smoothing.told());
        try self.screen.draw(&stage, steady, bright, lens, to);
        if (to != null) try self.between.draw(&stage, self.smoothing.told().?, if (environment.lens.distortion != 0) lens.?.uniform else null);
    }

    fn shown(self: *const Renderer, wanted: Environment) Environment {
        var e = wanted;
        if (!self.lens_on) e.lens = .{};
        if (!self.grade_on) e.grade = .{ .white = e.grade.white };
        if (@backingInt(self.show) >= @backingInt(shared.Show.plain)) {
            e.lens = .{ .wide = e.lens.wide, .distortion = e.lens.distortion };
            e.grade = .{};
            e.tone_curve = .plain;
            e.follow_scene = 0;
            if (@backingInt(self.show) >= @backingInt(shared.Show.colour) and @backingInt(self.show) <= @backingInt(shared.Show.depth)) e.exposure = @log2(shared.light_unit * (1.0 / 1.2)) + e.exposure_compensation;
        }
        return e;
    }

    fn prepare(self: *Renderer, s: *Stage) !void {
        const d = self.device;
        const solids = &self.solids;
        const light = self.lights();
        if (solids.stale) {
            try solids.build(s.allocator, light);
            if (self.targets) |*t| if (self.skin) |skin| {
                t.skin = try skin.target(t.skin.?.light, solids);
            };
        }
        var live_detail = self.live_detail;
        if (self.water) |w| if (w.sea) |sea| if (sea.settings.parcels > 0) {
            live_detail.flecks *= 4;
            live_detail.throws = true;
        };
        if (self.water) |*w| if (!std.meta.eql(w.live.detail, live_detail)) {
            const t = &self.terrain.?;
            var new: live.Live = try .init(d, w.ground, .{ .uniform = t.uniform_buffer, .heights = t.heights }, w.vertices, if (w.sea) |sea| sea.shore_map else null, live_detail);
            new.on = w.live.on;
            new.setPosts(w.live.posts[0..w.live.post_count]);
            w.live.deinit(d);
            w.live = new;
            self.stirWater();
            try self.buildTargets(s.size);
        };
        if (self.targets == null or !std.meta.eql(solids.targets.?.size, s.size)) try self.buildTargets(s.size);
        const stream = solids.stream.?;
        try self.smoothing.guide(d, s.size, !solids.reference);

        const view = s.view;
        const v = view.lod;
        const blows = wind.of(s.environment.*, v.eye, v.proj_px);
        s.went = wind.way(self.wind_now, blows);
        s.wind = blows;
        if (solids.blows(blows)) {
            try solids.prepareWind();
            s.wind.field[3] = @floatFromInt(stream.instance_count);
        }
        self.wind_now = s.wind;
        s.last_wind.field[3] = s.wind.field[3];
        s.last_wind.drift[3] = 1;
        s.weather = self.sky.weather;
        s.guides = self.smoothing.guides != null;
        s.renewed = self.renewed;
        d.writeBuffer(self.view_buffer, 0, std.mem.asBytes(&shared.View{
            .view_proj = @bitCast(view.view_proj),
            .planes = @bitCast(v.planes),
            .eye = .{ v.eye[0], v.eye[1], v.eye[2], solids.far.voxel_limit_px },
            .ray_x = .{ view.ray[0][0], view.ray[0][1], view.ray[0][2], 1.0 / math.length(view.ray[0]) },
            .ray_y = .{ view.ray[1][0], view.ray[1][1], view.ray[1][2], 1.0 / math.length(view.ray[1]) },
            .ray_z = vec4(view.ray[2])[0..3].* ++ .{v.relax},
            .size = .{ @floatFromInt(s.size[0]), @floatFromInt(s.size[1]) },
            .proj_px = v.proj_px,
            .threshold_px = v.threshold_px,
            .near = v.near,
            .instance_total = solids.activeCount(),
            .capacity = @min(solids.capacity, shared.pair_capacity),
            .stride = shared.pair_capacity,
            .band = solids.far.band,
            .switch_px = solids.far.switch_px,
            .far_positions = stream.far_positions,
            .walk_threads = solids.walkThreads(),
            .dither = s.dither,
            .frame = s.salt,
            .handover = solids.far.handover,
            .handover_band = solids.far.handover_band,
            .wind = s.wind,
        }));
        self.meter.prepare(s);
        if (self.terrain) |*t| t.prepare(d, view.view_proj, v, view.ray, s.size, s.wind);
        if (self.canopy) |*c| c.prepare(d, &self.terrain.?.selection, v, solids.far.handover);
        if (self.grass) |*g| {
            try g.prepare(d, &self.terrain.?, v, s.environment.sunDirection(), s.wind, if (self.water) |*w| &w.levels else null, lighting.bindings);
            if (!g.drawn() and self.terrain.?.ground.contact != 0) try self.terrain.?.setContact(d, null, lighting.bindings, light.resources());
        }
        solids.prepare(s);
    }

    fn give(self: *Renderer, s: *const Stage, veil: *?shadow.Veil) extras_layer.Given {
        const solid = self.solids.targets.?;
        return .{
            .base = s,
            .solids = &self.solids,
            .bounce = &self.bounce,
            .ground = if (self.terrain) |*t| t else null,
            .told_veil = veil,
            .device = s.device,
            .frame = s.frame,
            .allocator = s.allocator,
            .view = s.view.lod,
            .ray = s.view.ray,
            .unjittered = s.unjittered,
            .size = s.size,
            .seconds = s.seconds,
            .shutter = lens_layer.smeared(s.environment.lens.shutter, s.seconds),
            .environment = s.environment,
            .quality = self.quality,
            .uniform = s.uniform,
            .light = self.lights(),
            .rooms = null,
            .glazing = self.bounce.glazing.list(),
            .weather = s.weather,
            .guides = s.guides,
            .colour = solid.scene,
            .depth = solid.depth,
            .renewed = s.renewed,
            .passes = s.passes,
        };
    }

    fn drawnGrass(self: *Renderer) ?*Grass {
        const g = if (self.grass) |*g| g else return null;
        return if (g.drawn()) g else null;
    }

    const Wet = struct { any: bool = false, cascade: bool = false, throws: bool = false };

    fn moveWater(self: *Renderer, s: *const Stage) !Wet {
        const w = if (self.water) |*w| w else return .{};
        const cascade = if (w.on and w.sea != null and w.sea.?.on) w.sea.?.settings.cascade else null;
        if (cascade) |c| {
            const solid = self.solids.targets.?;
            if (self.cascade == null) self.cascade = try .init(s.device, s.allocator);
            w.live.drawn = false;
            try self.cascade.?.advance(s, c, &w.sea.?, &self.sky, solid.scene, solid.depth, self.targets.?.water.?.sea.?);
            return .{ .any = true, .cascade = true };
        }
        if (self.cascade) |*c| c.fresh = true;
        if (w.sea) |*sea| if (sea.settings.plunge) |wave| {
            if (self.plunge == null) self.plunge = try .init(s.device);
            sea.plunge = self.plunge.?.place(wave, sea.settings.level, s.environment.seconds);
        };
        if (!w.prepare(s.device, s.view, s.environment.seconds)) return .{};
        w.live.draw(s.passes, s.frame, w.indices, w.args, w.chunks.len);
        const sea = if (w.live.drawn and w.live.lively) if (w.sea) |*sea| sea else null else null;
        if (sea == null or sea.?.settings.parcels == 0) return .{ .any = true };
        if (self.surf) |*x| if (x.count != sea.?.settings.parcels) {
            x.deinit(s.device);
            self.surf = null;
        };
        if (self.surf == null) self.surf = try .init(s.device, sea.?, &w.live, sea.?.settings.parcels);
        self.surf.?.advance(s, sea.?, &w.live);
        return .{ .any = true, .throws = true };
    }

    fn hides(self: *const Renderer) f32 {
        if (self.water) |*w| if (w.sea) |*sea| return sea.settings.hides();
        return -1e9;
    }

    fn find(self: *Renderer, s: *const Stage, given: *extras_layer.Given) !pictures.Seen {
        const solids = &self.solids;
        const solid = solids.targets.?;
        const grass = self.drawnGrass();
        solids.choose(s);
        if (grass) |g| {
            self.passes.label("grass");
            self.passes.label("grass counts");
            g.generate(s.frame);
        }
        var pass = s.frame.beginRenderPass(.{
            .color = .{ .texture = solid.ids, .clear = @splat(shared.no_id) },
            .depth = .{ .texture = solid.depth },
        });
        self.passes.label("visibility 1");
        if (self.terrain) |*t| t.draw(&pass, t.id_pipeline, t.id_group);
        try extras_layer.each(&self.extras, .depth, .{ given, &pass });
        if (self.canopy) |*c| c.draw(&pass, c.id_pipeline, c.id_group);
        if (grass) |g| g.draw(&pass, g.pipelines().id, g.id_group);
        solids.drawFound(s, &pass);
        pass.end();
        solids.drawHidden(s);
        if (grass) |g| {
            self.passes.label("contact");
            try g.drawContact(s.device, s.frame, &self.terrain.?, solid.depth, solid.ids, s.size, lighting.bindings, self.lights().resources());
        }
        return .{ .depth = solid.depth, .ids = solid.ids };
    }

    fn colour(self: *Renderer, s: *const Stage, given: *extras_layer.Given, seen: pictures.Seen) !pictures.Scene {
        const solids = &self.solids;
        const scene: pictures.Scene = .{ .colour = solids.targets.?.scene, .depth = seen.depth };
        const beside: [3]gpu.ColorTarget = if (self.smoothing.guides) |g| g.targets() else undefined;
        var pass = s.frame.beginRenderPass(.{
            .color = .{ .texture = scene.colour },
            .also = if (s.guides) &beside else &.{},
            .depth = .{ .texture = scene.depth, .load = .load },
        });
        self.passes.label("resolve and forward");
        solids.colour(s, &pass);
        if (self.terrain) |*t| t.draw(&pass, (if (s.weather) t.weather_pipeline else t.pipeline).of(s.guides), t.group);
        try extras_layer.each(&self.extras, .surface, .{ given, &pass });
        if (self.canopy) |*c| c.draw(&pass, (if (s.weather) c.weather_pipeline else c.pipeline).of(s.guides), c.group);
        if (self.drawnGrass()) |g| g.draw(&pass, (if (s.weather) g.pipelines().weather_draw else g.pipelines().draw).of(s.guides), g.group);
        pass.end();
        if (self.skin) |skin| if (Skin.shows(solids)) {
            for (0..2) |_| self.passes.label("skin");
            skin.draw(s.frame, scene.colour, self.targets.?.skin.?);
        };
        if (self.falls) |*f| if (f.prepare(s.device, s.view.lod, s.environment.seconds)) {
            self.passes.label("falls");
            f.draw(s.frame, scene.colour, self.targets.?.falls.?, s.weather);
        };
        return scene;
    }

    fn layWater(self: *Renderer, s: *const Stage, wet: Wet, seen: pictures.Seen, scene: *pictures.Scene) !void {
        const w = &self.water.?;
        const t = self.targets.?.water.?;
        scene.colour = t.texture;
        if (t.sea) |sea| scene.depth = sea.depth;
        if (wet.cascade) return self.cascade.?.draw(s, &w.sea.?, t.texture, t.sea.?);
        if (w.sea) |*sea| {
            if (sea.visible) for (0..2) |_| self.passes.label("sea waves");
            self.passes.label("sea grid");
            sea.drawWaves(s.frame, t.sea.?);
        }
        self.passes.label("water");
        w.draw(s.frame, t, s.weather);
        const sea = if (w.sea) |*sea| sea else return;
        if (sea.on and sea.settings.plunge != null) try self.plunge.?.draw(s, sea, self.lights(), t.texture, t.sea.?.depth, seen.depth);
        if (!sea.visible or !w.live.drawn or !w.live.lively) return;
        self.passes.label("spray");
        sea.drawSpray(s.frame, t.texture, t.sea.?, s.weather, w.live.detail.clumps);
        if (wet.throws) try self.surf.?.draw(s, sea, &w.live, self.lights(), t.texture, t.sea.?.depth);
    }

    fn flow(self: *const Renderer, s: *const Stage, wet: Wet) ?pictures.Flow {
        const w = if (self.water) |*w| w else return null;
        if (wet.cascade) return .{ .texture = self.cascade.?.bodies.?[1], .window = .{ @floatFromInt(self.cascade.?.each), 0, 0, -1 } };
        if (w.sea) |*sea| if (sea.on and sea.settings.plunge != null) if (self.plunge.?.moves) |moves| return .{ .texture = moves, .window = .{ 2, 0, 0, -1 } };
        if (!w.live.drawn) return null;
        return .{ .texture = if (wet.throws) self.surf.?.moves else w.live.flow, .window = w.live.window(s.seconds) };
    }

    pub fn passLabels(self: *const Renderer) []const []const u8 {
        return self.passes.names[0..self.passes.count];
    }

    fn buildTargets(self: *Renderer, size: [2]u32) !void {
        self.renewed += 1;
        const d = self.device;
        if (self.cascade) |*c| c.forget(d);
        if (self.surf) |*s| s.deinit(d);
        self.surf = null;
        if (self.plunge) |*p| p.forget(d);
        if (self.targets) |t| {
            if (t.water) |w| {
                d.destroyTexture(w.texture);
                if (w.sea) |s| for ([_]gpu.Texture{ s.grid, s.moved, s.depth }) |texture| d.destroyTexture(texture);
            }
            if (t.skin) |s| d.destroyTexture(s.light);
        }
        self.targets = null;
        if (self.lens) |*l| l.forget(d);
        const light = self.lights();
        try self.solids.resize(size, light);
        const solid = self.solids.targets.?;
        self.targets = .{
            .water = if (self.water) |*w| try w.target(d, size, solid.scene, solid.depth, self.view_buffer, self.canopy, light.resources()) else null,
            .skin = if (self.skin) |s| try s.target(try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }), &self.solids) else null,
            .falls = if (self.falls) |*f| try f.groups(d, self.view_buffer, solid.depth, light.resources()) else null,
        };
    }
};

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}
