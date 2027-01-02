const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const MeshId = @import("mesh.zig").MeshId;
const View = @import("view.zig").View;
const Environment = @import("environment.zig").Environment;
const Stage = @import("stage.zig").Stage;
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
const Taa = @import("taa.zig").Taa;
const lens_layer = @import("lens.zig");
const Lens = lens_layer.Lens;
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
    tone_pipeline: gpu.RenderPipeline,
    view_buffer: gpu.Buffer,
    tone_buffer: gpu.Buffer,
    passes: @import("passes.zig").Passes = .{},
    before_sky: usize = 0,
    extras: extras_layer.Extras = .{},
    renewed: u32 = 0,
    readers: std.ArrayList(Readers) = .empty,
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
    taa: Taa,
    lens: ?Lens = null,
    between: Between = .{},
    lens_on: bool = true,
    grade_on: bool = true,
    show: shared.Show = .picture,
    frame_seconds: f32 = 1.0 / 60.0,
    quality: extras_layer.Quality = .auto,

    const Readers = struct { picture: gpu.Texture, tone: gpu.BindGroup, meter: gpu.BindGroup };

    pub const Targets = struct {
        tone_group: gpu.BindGroup,
        meter_group: gpu.BindGroup,
        water: ?water.Water.Target,
        falls: ?falls.Falls.Groups,
        skin: ?Skin.Target,
    };

    pub fn init(d: *gpu.Device) !Renderer {
        const view_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } });
        return .{
            .device = d,
            .tone_pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/tone")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = d.colorFormat(),
                .cull_mode = .none,
                .bindings = &.{ .uniform, .texture, .storage },
            }),
            .view_buffer = view_buffer,
            .tone_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.Tone), .usage = .{ .uniform = true, .copy_dst = true } }),
            .sky = try .init(d),
            .solids = try .init(d, view_buffer),
            .shadows = try .init(d),
            .bounce = try .init(d),
            .skin = if (@import("build_options").spreads) try .init(d) else null,
            .meter = try .init(d),
            .taa = try .init(d),
        };
    }

    pub fn deinit(self: *Renderer, allocator: std.mem.Allocator) void {
        self.taa.deinit(self.device);
        self.between.deinit(self.device);
        self.solids.deinit(allocator);
        if (self.terrain) |*t| t.deinit(allocator);
        if (self.bounce.rooms) |*x| if (x.rays) |*rays| rays.deinit(allocator);
        if (self.canopy) |*c| c.deinit(allocator);
        if (self.water) |*w| w.deinit(allocator);
        extras_layer.deinit(&self.extras, self.device, allocator);
        self.readers.deinit(allocator);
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
        var environment = wanted;
        if (!self.lens_on) environment.lens = .{};
        if (!self.grade_on) environment.grade = .{ .white = environment.grade.white };
        if (@backingInt(self.show) >= @backingInt(shared.Show.plain)) {
            environment.lens = .{ .wide = environment.lens.wide, .distortion = environment.lens.distortion };
            environment.grade = .{};
            environment.tone_curve = .plain;
            environment.follow_scene = 0;
            if (@backingInt(self.show) >= @backingInt(shared.Show.colour) and @backingInt(self.show) <= @backingInt(shared.Show.depth)) environment.exposure = @log2(shared.light_unit * (1.0 / 1.2)) + environment.exposure_compensation;
        }
        const d = self.device;
        if (!self.taa.on) self.taa.cut();
        const size = self.taa.sceneSize(d.size());
        if (!@import("build_options").wide_lens and wanted.lens.wide != 0) return error.WideLensLeftOut;
        const unjittered = straight.through(wanted.lens.wide);
        const view = self.taa.frameView(unjittered, d.size());
        const dither, const salt = self.taa.noise();
        const solids = &self.solids;
        const light = self.lights();
        if (solids.stale) {
            try solids.build(allocator, light);
            if (self.targets) |*t| if (self.skin) |s| {
                t.skin = try s.target(t.skin.?.light, solids);
            };
        }
        var live_detail = self.live_detail;
        if (self.water) |w| if (w.sea) |s| if (s.settings.parcels > 0) {
            live_detail.flecks *= 4;
            live_detail.throws = true;
        };
        if (self.water) |*w| if (!std.meta.eql(w.live.detail, live_detail)) {
            const t = &self.terrain.?;
            var new: live.Live = try .init(d, w.ground, .{ .uniform = t.uniform_buffer, .heights = t.heights }, w.vertices, if (w.sea) |s| s.shore_map else null, live_detail);
            new.on = w.live.on;
            new.setPosts(w.live.posts[0..w.live.post_count]);
            w.live.deinit(d);
            w.live = new;
            self.stirWater();
            try self.buildTargets(size);
        };
        if (self.targets == null or !std.meta.eql(solids.targets.?.size, size)) try self.buildTargets(size);
        const stream = solids.stream.?;
        const pictures = solids.targets.?;
        const targets = self.targets.?;
        self.passes.count = 0;
        try self.taa.guide(d, size, !solids.reference);
        const guides = self.taa.guides != null;

        const v = view.lod;
        const blows = wind.of(environment, v.eye, v.proj_px);
        const went = wind.way(self.wind_now, blows);
        self.wind_now = blows;
        const windy = solids.blows(blows);
        if (windy) {
            try solids.prepareWind();
            self.wind_now.field[3] = @floatFromInt(stream.instance_count);
        }
        self.taa.last_wind.field[3] = self.wind_now.field[3];
        self.taa.last_wind.drift[3] = 1;
        d.writeBuffer(self.view_buffer, 0, std.mem.asBytes(&shared.View{
            .view_proj = @bitCast(view.view_proj),
            .planes = @bitCast(v.planes),
            .eye = .{ v.eye[0], v.eye[1], v.eye[2], solids.far.voxel_limit_px },
            .ray_x = .{ view.ray[0][0], view.ray[0][1], view.ray[0][2], 1.0 / math.length(view.ray[0]) },
            .ray_y = .{ view.ray[1][0], view.ray[1][1], view.ray[1][2], 1.0 / math.length(view.ray[1]) },
            .ray_z = vec4(view.ray[2])[0..3].* ++ .{v.relax},
            .size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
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
            .dither = dither,
            .frame = salt,
            .handover = solids.far.handover,
            .handover_band = solids.far.handover_band,
            .wind = self.wind_now,
        }));
        d.writeBuffer(self.tone_buffer, 0, std.mem.asBytes(&shared.Tone{
            .exposure = environment.exposureScale() * shared.light_unit,
            .curve = @backingInt(environment.tone_curve),
            .follow = if (self.meter.on) environment.follow_scene else 0,
            .rate = if (self.taa.on and self.taa.last != null) Meter.rate(self.frame_seconds) else 1,
            .most = environment.follow_most,
        }));
        if (self.terrain) |*t| {
            t.prepare(d, view.view_proj, v, view.ray, size, self.wind_now);
        }
        if (self.canopy) |*c| c.prepare(d, &self.terrain.?.selection, v, solids.far.handover);
        if (self.grass) |*g| {
            try g.prepare(d, &self.terrain.?, v, environment.sunDirection(), self.wind_now, if (self.water) |*w| &w.levels else null, lighting.bindings);
            if (!g.drawn() and self.terrain.?.ground.contact != 0) try self.terrain.?.setContact(d, null, lighting.bindings, light.resources());
        }
        const grass = if (self.grass) |*g| if (g.drawn()) g else null else null;
        var stage: Stage = .{
            .device = d,
            .frame = frame,
            .allocator = allocator,
            .passes = &self.passes,
            .environment = &environment,
            .uniform = self.view_buffer,
            .view = view,
            .unjittered = unjittered,
            .jitter = self.taa.jitter(),
            .salt = salt,
            .last = self.taa.last,
            .size = size,
            .seconds = self.frame_seconds,
            .wind = self.wind_now,
            .last_wind = self.taa.last_wind,
            .went = went,
            .show = self.show,
            .weather = self.sky.weather,
            .guides = guides,
            .renewed = self.renewed,
        };
        solids.prepare(&stage);

        var veil: ?shadow.Veil = null;
        var given: extras_layer.Given = .{
            .base = &stage,
            .solids = solids,
            .bounce = &self.bounce,
            .ground = if (self.terrain) |*t| t else null,
            .told_veil = &veil,
            .device = d,
            .frame = frame,
            .allocator = allocator,
            .view = v,
            .ray = view.ray,
            .unjittered = unjittered,
            .size = size,
            .seconds = self.frame_seconds,
            .shutter = lens_layer.smeared(environment.lens.shutter, self.frame_seconds),
            .environment = &environment,
            .quality = self.quality,
            .uniform = self.view_buffer,
            .light = light,
            .rooms = null,
            .glazing = self.bounce.glazing.list(),
            .weather = self.sky.weather,
            .guides = guides,
            .colour = pictures.scene,
            .depth = pictures.depth,
            .renewed = self.renewed,
            .passes = &self.passes,
        };
        try extras_layer.each(&self.extras, .simulate, .{&given});

        const cascade = if (self.water) |*w| if (w.on and w.sea != null and w.sea.?.on) w.sea.?.settings.cascade else null else null;
        if (cascade) |c| {
            if (self.cascade == null) self.cascade = try .init(d, allocator);
            self.water.?.live.drawn = false;
            try self.cascade.?.advance(&stage, c, &self.water.?.sea.?, &self.sky, pictures.scene, pictures.depth, targets.water.?.sea.?);
        } else if (self.cascade) |*c| c.fresh = true;
        if (cascade == null) if (self.water) |*w| if (w.sea) |*s| if (s.settings.plunge) |wave| {
            if (self.plunge == null) self.plunge = try .init(d);
            s.plunge = self.plunge.?.place(wave, s.settings.level, environment.seconds);
        };
        const wet = if (cascade != null) true else if (self.water) |*w| w.prepare(d, view, environment.seconds) else false;
        if (wet and cascade == null) self.water.?.live.draw(&self.passes, frame, self.water.?.indices, self.water.?.args, self.water.?.chunks.len);
        const throws = wet and cascade == null and self.water.?.live.drawn and self.water.?.live.lively and self.water.?.sea != null and self.water.?.sea.?.settings.parcels > 0;
        if (throws) {
            const w = &self.water.?;
            if (self.surf) |*s| if (s.count != w.sea.?.settings.parcels) {
                s.deinit(d);
                self.surf = null;
            };
            if (self.surf == null) self.surf = try .init(d, &w.sea.?, &w.live, w.sea.?.settings.parcels);
            self.surf.?.advance(&stage, &w.sea.?, &w.live);
        }

        if (solids.bender) |*b| b.draw(d, frame);

        self.before_sky = self.passes.count;
        self.sky.update(frame, environment, unjittered, salt);
        stage.weather = self.sky.weather;
        given.weather = self.sky.weather;
        solids.choose(&stage);

        if (grass) |g| {
            self.passes.label("grass");
            self.passes.label("grass counts");
            g.generate(frame);
        }
        var pass = frame.beginRenderPass(.{
            .color = .{ .texture = pictures.ids, .clear = @splat(shared.no_id) },
            .depth = .{ .texture = pictures.depth },
        });
        self.passes.label("visibility 1");
        if (self.terrain) |*t| t.draw(&pass, t.id_pipeline, t.id_group);
        try extras_layer.each(&self.extras, .depth, .{ &given, &pass });
        if (self.canopy) |*c| c.draw(&pass, c.id_pipeline, c.id_group);
        if (grass) |g| g.draw(&pass, g.pipelines().id, g.id_group);
        solids.drawFound(&stage, &pass);
        pass.end();
        solids.drawHidden(&stage);

        if (grass) |g| {
            self.passes.label("contact");
            try g.drawContact(d, frame, &self.terrain.?, pictures.depth, pictures.ids, size, lighting.bindings, light.resources());
        }
        const ground: ?*const Terrain = if (self.terrain) |*t| t else null;
        try self.shadows.draw(&stage, solids, light, ground, veil, self.bounce.weigh(&stage, self.sky.clouds));
        const hides: f32 = if (self.water) |w| if (w.sea) |s| s.settings.hides() else -1e9 else -1e9;
        try self.bounce.draw(&stage, solids, light, ground, if (self.canopy) |c| c.horizons else null, hides, .{ .transforms = self.taa.transforms, .count = self.taa.transform_count });
        if (grass) |g| {
            self.passes.label("grass light");
            g.lightBlades(frame, self.sky.weather);
        }
        given.rooms = if (self.bounce.settings.enabled and self.bounce.settings.rooms) if (self.bounce.rooms) |*x| &x.near else null else null;
        self.bounce.glazing.mirrored = false;
        try extras_layer.each(&self.extras, .shadow, .{&given});
        const beside: [3]gpu.ColorTarget = if (self.taa.guides) |g| g.targets() else undefined;
        pass = frame.beginRenderPass(.{
            .color = .{ .texture = pictures.scene },
            .also = if (guides) &beside else &.{},
            .depth = .{ .texture = pictures.depth, .load = .load },
        });
        self.passes.label("resolve and forward");
        const weather = stage.weather;
        solids.colour(&stage, &pass);
        if (self.terrain) |*t| t.draw(&pass, (if (weather) t.weather_pipeline else t.pipeline).of(guides), t.group);
        try extras_layer.each(&self.extras, .surface, .{ &given, &pass });
        if (self.canopy) |*c| c.draw(&pass, (if (weather) c.weather_pipeline else c.pipeline).of(guides), c.group);
        if (grass) |g| g.draw(&pass, (if (weather) g.pipelines().weather_draw else g.pipelines().draw).of(guides), g.group);
        pass.end();

        if (self.skin) |s| if (Skin.shows(solids)) {
            for (0..2) |_| self.passes.label("skin");
            s.draw(frame, pictures.scene, targets.skin.?);
        };
        if (self.falls) |*f| if (f.prepare(d, v, environment.seconds)) {
            self.passes.label("falls");
            f.draw(frame, pictures.scene, targets.falls.?, weather);
        };
        try extras_layer.each(&self.extras, .colour, .{&given});
        std.debug.assert(std.meta.eql(given.colour, pictures.scene) and std.meta.eql(given.depth, pictures.depth));

        var scene = pictures.scene;
        var tone_group = targets.tone_group;
        var meter_group = targets.meter_group;
        var depth = pictures.depth;
        if (wet) {
            const w = &self.water.?;
            const t = targets.water.?;
            if (cascade != null) {
                self.cascade.?.draw(&stage, &w.sea.?, t.texture, t.sea.?);
                depth = t.sea.?.depth;
            } else {
                if (w.sea) |*s| {
                    if (s.visible) for (0..2) |_| self.passes.label("sea waves");
                    self.passes.label("sea grid");
                    s.drawWaves(frame, t.sea.?);
                    depth = t.sea.?.depth;
                }
                self.passes.label("water");
                w.draw(frame, t, weather);
                if (w.sea) |*s| if (s.on and s.settings.plunge != null) try self.plunge.?.draw(&stage, s, light, t.texture, t.sea.?.depth, pictures.depth);
                if (w.sea) |*s| if (s.visible and w.live.drawn and w.live.lively) {
                    self.passes.label("spray");
                    s.drawSpray(frame, t.texture, t.sea.?, weather, w.live.detail.clumps);
                    if (throws) try self.surf.?.draw(&stage, s, &w.live, light, t.texture, t.sea.?.depth);
                };
            }
            scene = t.texture;
            tone_group = t.tone_group;
            meter_group = t.meter_group;
        }
        given.colour = scene;
        given.depth = depth;
        try extras_layer.each(&self.extras, .seeThrough, .{&given});
        depth = given.depth;
        if (!std.meta.eql(given.colour, scene)) {
            scene = given.colour;
            const readers = try self.readersOf(allocator, scene);
            tone_group = readers.tone;
            meter_group = readers.meter;
        }
        self.passes.label("meter");
        self.meter.draw(frame, meter_group);
        const lens = if (Lens.wanted(environment)) lens: {
            if (self.lens == null) self.lens = try .init(d);
            const l = &self.lens.?;
            try l.prepare(d, unjittered, view.lod.proj_px, environment, size, self.frame_seconds, !self.taa.on or (self.taa.last == null and self.taa.came == null));
            if (environment.lens.aperture > 0) {
                scene = try l.blur(d, frame, scene, depth, size);
                for (0..4) |_| self.passes.label("depth of field");
            }
            if (environment.eyes != null) for (0..try l.eyes.draw(&stage, l.uniform, self.tone_buffer, self.meter.adapted, &self.bounce.light, scene)) |_| self.passes.label("eyes");
            break :lens l;
        } else null;
        const blurs = lens != null and environment.lens.shutter > 0;
        if (self.taa.on) {
            self.taa.wants_motion = blurs or self.between.wanted();
            const rolling: ?gpu.Texture = if (cascade == null) if (self.water) |*w| if (w.sea) |*s| if (s.on and s.settings.plunge != null) self.plunge.?.moves else null else null else null else null;
            const lively: ?*const live.Live = if (rolling != null) null else if (self.water) |*w| if (w.live.drawn) &w.live else null else null;
            const moving: ?Taa.Wind = if (lively != null or cascade != null or rolling != null or self.taa.packaged() or self.taa.wants_motion or self.taa.transform_count != 0 or wind.on(self.taa.last_wind) or windy or (grass != null and wind.on(self.wind_now))) .{ .wind = self.wind_now, .water = if (lively) |l| l.window(self.frame_seconds) else .{ if (cascade != null) @floatFromInt(self.cascade.?.each) else 2, 0, 0, if (cascade != null or rolling != null) -1 else 0 }, .opaque_scene = pictures.scene, .resources = .{
                .{ .texture = pictures.ids },                                 .{ .buffer = stream.draws },    .{ .buffer = stream.clusters }, .{ .buffer = stream.instances },                        .{ .buffer = stream.materials },
                .{ .buffer = if (grass) |g| g.blades else stream.instances }, .{ .buffer = stream.vertices }, .{ .buffer = stream.indices },  .{ .buffer = self.taa.transforms orelse stream.draws }, .{ .texture = if (lively) |l| if (throws) self.surf.?.moves else l.flow else if (cascade != null) self.cascade.?.bodies.?[1] else rolling orelse pictures.scene },
            }, .far = if (stream.far_level_count > 0) .{ .resources = .{ .{ .texture = pictures.ids }, .{ .buffer = stream.instances }, .{ .buffer = stream.far_list }, .{ .buffer = stream.voxels } }, .positions = stream.far_positions } else null } else null;
            if (self.sky.planet) |p| self.taa.ball = p.motion;
            tone_group = try self.taa.draw(d, frame, unjittered, scene, depth, environment.exposureScale() * shared.light_unit, self.tone_pipeline, self.tone_buffer, self.meter.adapted, moving, self.frame_seconds);
            if (self.taa.followed) self.passes.label("sway");
            if (self.taa.wants_motion or self.taa.packaged()) self.passes.label("motion");
            if (self.taa.packaged()) self.passes.label("exposure");
            self.passes.label(if (self.taa.open) |o| o.package.step.name else "taa");
        }
        var from = if (self.taa.on) self.taa.resolved() else scene;
        if (blurs and self.taa.on) {
            from = try lens.?.smear(d, frame, from, self.taa.motion.?.texture, depth, size);
            for (0..2) |_| self.passes.label("motion blur");
        }
        given.colour = from;
        given.depth = pictures.depth;
        try extras_layer.each(&self.extras, .afterSmoothing, .{&given});
        const over = !std.meta.eql(given.colour, from);
        from = given.colour;
        if (lens) |l| {
            if (environment.lens.glare > 0 or environment.lens.droplets > 0 and environment.lens.droplet_blur > 0) for (0..try l.spread(d, frame, if (given.covered) from else scene, depth, from)) |_| self.passes.label("glare");
            tone_group = try l.toneGroup(d, self.tone_buffer, from, self.meter.adapted);
        } else if (over) tone_group = (try self.readersOf(allocator, from)).tone;
        if (self.taa.on and self.taa.open == null and !blurs)
            d.writeBuffer(self.tone_buffer, @offsetOf(shared.Tone, "regain"), std.mem.asBytes(&self.taa.worn));
        const drawn = try self.between.target(d, frame, if (self.taa.on and self.taa.fixed == null) &self.taa.picture else null);
        pass = frame.beginRenderPass(.{ .color = .{ .texture = drawn } });
        self.passes.label("tone");
        pass.setPipeline(if (lens) |l| l.tone else self.tone_pipeline);
        pass.setBindGroup(tone_group);
        pass.draw(3, 1);
        pass.end();
        if (drawn != null) {
            const curved = lens != null and environment.lens.distortion != 0;
            try self.between.draw(d, frame, &self.taa.picture, if (curved) lens.?.uniform else null);
            if (curved) self.passes.label("bent");
            self.passes.label(self.between.open.?.package.step.name);
            self.passes.label("show");
        }
    }

    pub fn passLabels(self: *const Renderer) []const []const u8 {
        return self.passes.names[0..self.passes.count];
    }

    fn readersOf(self: *Renderer, allocator: std.mem.Allocator, picture: gpu.Texture) !Readers {
        for (self.readers.items) |r| if (std.meta.eql(r.picture, picture)) return r;
        const resources = [_]gpu.Resource{ .{ .buffer = self.tone_buffer }, .{ .texture = picture }, .{ .buffer = self.meter.adapted } };
        const new: Readers = .{ .picture = picture, .tone = try self.device.createBindGroup(self.tone_pipeline, &resources), .meter = try self.device.createBindGroup(self.meter.pipeline, &resources) };
        try self.readers.append(allocator, new);
        return new;
    }

    fn buildTargets(self: *Renderer, size: [2]u32) !void {
        self.renewed += 1;
        self.readers.clearRetainingCapacity();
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
        const pictures = self.solids.targets.?;
        self.targets = .{
            .tone_group = try d.createBindGroup(self.tone_pipeline, &.{ .{ .buffer = self.tone_buffer }, .{ .texture = pictures.scene }, .{ .buffer = self.meter.adapted } }),
            .meter_group = try d.createBindGroup(self.meter.pipeline, &.{ .{ .buffer = self.tone_buffer }, .{ .texture = pictures.scene }, .{ .buffer = self.meter.adapted } }),
            .water = if (self.water) |*w| try w.target(d, size, pictures.scene, pictures.depth, self.view_buffer, self.canopy, light.resources(), .{ .tone = self.tone_pipeline, .meter = self.meter.pipeline, .tone_uniform = self.tone_buffer, .adapted = self.meter.adapted }) else null,
            .skin = if (self.skin) |s| try s.target(try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }), &self.solids) else null,
            .falls = if (self.falls) |*f| try f.groups(d, self.view_buffer, pictures.depth, light.resources()) else null,
        };
    }
};

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}
