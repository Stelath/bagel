const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");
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
const Place = @import("extras.zig").Place;
const Skin = @import("skin.zig").Skin;
const world_format = @import("world_format");

pub const Renderer = @import("renderer.zig").Renderer(Realistic);

pub const Realistic = struct {
    sky: Sky,
    solids: Solids,
    shadows: shadow.Cascades,
    bounce: gi.Clipmap,
    terrain: ?Terrain = null,
    canopy: ?Canopy = null,
    grass: ?Grass = null,
    levels: ?*const world_format.StreamLevels = null,
    skin: ?Skin = null,
    lit_skin: ?Skin.Target = null,
    meter: Meter,
    smoothing: Smoothing,
    lens: ?Lens = null,
    screen: Screen,
    between: Between = .{},

    pub const places: []const Place = &.{ .simulate, .depth, .shadow, .surface, .colour, .seeThrough, .afterSmoothing };

    pub fn init(d: *gpu.Device) !Realistic {
        return .{
            .sky = try .init(d),
            .solids = try .init(d),
            .shadows = try .init(d),
            .bounce = try .init(d),
            .skin = if (@import("build_options").spreads) try .init(d) else null,
            .meter = try .init(d),
            .smoothing = try .init(d),
            .screen = try .init(d),
        };
    }

    pub fn lights(self: *const Realistic) Lighting {
        return .{ .sky = &self.sky, .shadows = &self.shadows.maps, .bounced = &self.bounce.light };
    }

    pub fn drawWorld(self: *Realistic, allocator: std.mem.Allocator, w: *const world.World, world_kinds: []const streamed.Kind, layers: []const terrain.Layer) !void {
        self.terrain = try .init(self.solids.device, allocator, w.index, w.ground, layers, self.solids.texture_size, lighting.bindings, self.lights().resources());
        self.grass = try Grass.init(self.solids.device, allocator, &self.terrain.?, layers, self.solids.view_buffer, lighting.bindings, self.lights().resources());
        self.solids.streamed = try .init(allocator, w, world_kinds);
        self.levels = &w.levels;
        var leaves: canopy_layer.Leaves = .{};
        for (world_kinds, w.index.kind_totals) |k, n| if (k.mesh) |m| leaves.add(self.solids.baked.items[m], n);
        self.terrain.?.selection.uniform.leaf = leaves.mean();
        self.solids.stale = true;
    }

    pub fn drawCanopy(self: *Realistic, allocator: std.mem.Allocator, shape: []const u8, look: []const u8, handover: f32) !void {
        const t = if (self.terrain) |*t| t else return error.NoWorldDrawn;
        self.canopy = try .init(self.solids.device, allocator, t, self.solids.view_buffer, shape, look, lighting.bindings, self.lights().resources());
        if (self.grass) |*g| {
            const shelter = try allocator.alloc(u8, @as(usize, g.texels) * g.texels);
            allocator.free(g.shelter);
            g.shelter = shelter;
            for (shelter, 0..) |*v, i| v.* = world_format.canopyCover(shape, g.texels, i);
        }
        self.solids.far.handover = handover;
        self.solids.handover_start = handover;
        self.bounce.groups = null;
        if (self.solids.targets) |targets| try self.buildTargets(targets.size);
    }

    pub fn setMarks(self: *Realistic, squares: gpu.Texture) !void {
        const t = if (self.terrain) |*t| t else return error.NoWorldDrawn;
        try t.setMarks(self.solids.device, squares, lighting.bindings, self.lights().resources());
    }

    pub fn draw(self: *Realistic, s: *Stage) !void {
        try self.smoothing.shake(s);
        try self.prepare(s);
        const solids = &self.solids;
        const light = self.lights();
        const ground: ?*const Terrain = if (self.terrain) |*t| t else null;
        const land: ?terrain.Ground = if (self.terrain) |*t| .{ .uniform = t.uniform_buffer, .heights = t.heights } else null;
        const crowns: ?canopy_layer.Crowns = if (self.canopy) |c| .{ .horizons = c.horizons, .look = c.look } else null;
        const moved = try s.gather(.simulate, .{ s, self.sky.tables(), solids.drawn(), land });
        if (moved.of(terrain.Marks)) |marks| self.terrain.?.moveMarks(s.device, marks);
        if (solids.bender) |*b| b.draw(s.device, s.frame);

        self.sky.draw(s);
        const seen = try self.find(s);
        try self.shadows.draw(s, solids, light, ground, moved.of(shadow.Veil), self.bounce.weigh(s, self.sky.clouds));
        try self.bounce.draw(s, solids, light, ground, if (crowns) |c| c.horizons else null, if (moved.of(gi.Hidden)) |h| h.below else -1e9);
        if (self.drawnGrass()) |g| {
            s.passes.label("grass light");
            g.lightBlades(s.frame, s.weather);
        }
        var mirrors: gi.Mirrors = .{ .bounce = &self.bounce, .solids = solids, .light = light };
        try s.ask(.shadow, .{ s, light, self.bounce.inside(), &mirrors });

        var scene = try self.colour(s, seen);
        try s.ask(.colour, .{ s, seen, light, &scene });
        try s.ask(.seeThrough, .{ s, seen, light, crowns, &scene });

        const bright = try self.meter.measure(s, scene);
        const lens = try Lens.ready(&self.lens, s);
        if (lens) |l| try l.focus(s, &scene, bright, &self.bounce.light);
        self.smoothing.wants_motion = s.environment.lens.shutter > 0 or self.between.wanted();
        var steady = try self.smoothing.draw(s, solids, scene, bright, if (self.drawnGrass()) |g| g.blades else null, self.sky.turned());
        if (lens) |l| try l.smear(s, &steady);
        const over = try s.gather(.afterSmoothing, .{ s, seen, light, &steady });
        if (over.of(pictures.Cover) != null) scene.colour = steady.colour;
        if (lens) |l| try l.spread(s, scene, steady);
        const to = try self.between.target(s.device, s.frame, self.smoothing.told());
        try self.screen.draw(s, steady, bright, lens, to);
        if (to != null) try self.between.draw(s, self.smoothing.told().?, if (s.environment.lens.distortion != 0) lens.?.uniform else null);
    }

    fn prepare(self: *Realistic, s: *Stage) !void {
        const d = s.device;
        const solids = &self.solids;
        const light = self.lights();
        if (solids.stale) {
            try solids.build(s.allocator, light);
            if (self.lit_skin) |t| self.lit_skin = try self.skin.?.target(t.light, solids);
        }
        if (solids.targets == null or !std.meta.eql(solids.targets.?.size, s.size)) try self.buildTargets(s.size);
        try self.smoothing.guide(d, s.size, !solids.reference);

        s.weather = self.sky.weather;
        s.guides = self.smoothing.guides != null;
        try solids.begin(s);
        self.meter.prepare(s);
        const view = s.view;
        const v = view.lod;
        if (self.terrain) |*t| t.prepare(d, view.view_proj, v, view.ray, s.size, s.wind);
        if (self.canopy) |*c| c.prepare(d, &self.terrain.?.selection, v, solids.far.handover);
        if (self.grass) |*g| {
            try g.prepare(d, &self.terrain.?, v, s.environment.sunDirection(), s.wind, self.levels, lighting.bindings);
            if (!g.drawn() and self.terrain.?.ground.contact != 0) try self.terrain.?.setContact(d, null, lighting.bindings, light.resources());
        }
        solids.prepare(s);
    }

    fn drawnGrass(self: *Realistic) ?*Grass {
        const g = if (self.grass) |*g| g else return null;
        return if (g.drawn()) g else null;
    }

    fn find(self: *Realistic, s: *const Stage) !pictures.Seen {
        const solids = &self.solids;
        const solid = solids.targets.?;
        const grass = self.drawnGrass();
        solids.choose(s);
        if (grass) |g| {
            s.passes.label("grass");
            s.passes.label("grass counts");
            g.generate(s.frame);
        }
        var pass = s.frame.beginRenderPass(.{
            .color = .{ .texture = solid.ids, .clear = @splat(shared.no_id) },
            .depth = .{ .texture = solid.depth },
        });
        s.passes.label("visibility 1");
        if (self.terrain) |*t| t.draw(&pass, t.id_pipeline, t.id_group);
        try s.ask(.depth, .{&pass});
        if (self.canopy) |*c| c.draw(&pass, c.id_pipeline, c.id_group);
        if (grass) |g| g.draw(&pass, g.pipelines().id, g.id_group);
        solids.drawFound(s, &pass);
        pass.end();
        solids.drawHidden(s);
        if (grass) |g| {
            s.passes.label("contact");
            try g.drawContact(s.device, s.frame, &self.terrain.?, solid.depth, solid.ids, s.size, lighting.bindings, self.lights().resources());
        }
        return .{ .depth = solid.depth, .ids = solid.ids };
    }

    fn colour(self: *Realistic, s: *const Stage, seen: pictures.Seen) !pictures.Scene {
        const solids = &self.solids;
        const scene: pictures.Scene = .{ .colour = solids.targets.?.scene, .depth = seen.depth };
        const beside: [3]gpu.ColorTarget = if (self.smoothing.guides) |g| g.targets() else undefined;
        var pass = s.frame.beginRenderPass(.{
            .color = .{ .texture = scene.colour },
            .also = if (s.guides) &beside else &.{},
            .depth = .{ .texture = scene.depth, .load = .load },
        });
        s.passes.label("resolve and forward");
        solids.drawColour(s, &pass);
        if (self.terrain) |*t| t.draw(&pass, (if (s.weather) t.weather_pipeline else t.pipeline).of(s.guides), t.group);
        try s.ask(.surface, .{ &pass, s.variant() });
        if (self.canopy) |*c| c.draw(&pass, (if (s.weather) c.weather_pipeline else c.pipeline).of(s.guides), c.group);
        if (self.drawnGrass()) |g| g.draw(&pass, (if (s.weather) g.pipelines().weather_draw else g.pipelines().draw).of(s.guides), g.group);
        pass.end();
        if (self.skin) |skin| if (Skin.shows(solids)) {
            for (0..2) |_| s.passes.label("skin");
            skin.draw(s.frame, scene.colour, self.lit_skin.?);
        };
        return scene;
    }

    fn buildTargets(self: *Realistic, size: [2]u32) !void {
        const d = self.solids.device;
        if (self.lit_skin) |t| d.destroyTexture(t.light);
        self.lit_skin = null;
        if (self.lens) |*l| l.forget(d);
        try self.solids.resize(size, self.lights());
        if (self.skin) |skin| self.lit_skin = try skin.target(try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }), &self.solids);
    }
};
