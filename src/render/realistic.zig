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
const water = @import("water.zig");
const Place = @import("extras.zig").Place;
const falls = @import("falls.zig");
const Skin = @import("skin.zig").Skin;
const live = @import("live.zig");
const sea_layer = @import("sea.zig");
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
    targets: ?Targets = null,

    pub const places: []const Place = &.{ .simulate, .depth, .shadow, .surface, .colour, .seeThrough, .afterSmoothing };

    pub const Targets = struct {
        water: ?water.Water.Target,
        falls: ?falls.Falls.Groups,
        skin: ?Skin.Target,
    };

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
        if (self.water != null) if (self.solids.targets) |targets| try self.buildTargets(allocator, targets.size);
    }

    pub fn drawWater(self: *Realistic, allocator: std.mem.Allocator, lines: []const world_format.StreamLine, ground: world_format.Ground, medium: water.Medium, sea: ?sea_layer.Settings) !void {
        var new: water.Water = try .init(self.solids.device, allocator, lines, ground, &self.terrain.?, medium, if (sea) |s| try .init(self.solids.device, allocator, ground, s, lighting.bindings) else null, self.live_detail, lighting.bindings);
        if (self.water) |*w| {
            new.on = w.on;
            new.ripples = w.ripples;
            new.live.on = w.live.on;
            new.live.setPosts(w.live.posts[0..w.live.post_count]);
            w.live.deinit(self.solids.device);
            w.deinit(self.solids.device, allocator);
        }
        self.water = new;
        self.stirWater();
        if (self.solids.targets) |t| try self.buildTargets(allocator, t.size);
    }

    pub fn setSea(self: *Realistic, allocator: std.mem.Allocator, ground: world_format.Ground, sea: ?sea_layer.Settings) !void {
        if (self.water) |*w| if (w.sea) |*s| return s.set(self.solids.device, allocator, sea);
        if (sea == null) return;
        const lines: []const world_format.StreamLine, const medium: water.Medium = if (self.water) |w| .{ w.lines, w.medium } else .{ &.{}, .{ .absorption = @splat(0), .scattering = @splat(0) } };
        try self.drawWater(allocator, lines, ground, medium, sea);
    }

    pub fn drawFalls(self: *Realistic, allocator: std.mem.Allocator, strands: []const falls.Strand, sheets: []const falls.Sheet) !void {
        if (self.falls) |*f| {
            try f.set(self.solids.device, allocator, strands, sheets);
        } else {
            if (strands.len + sheets.len == 0) return;
            self.falls = try .init(self.solids.device, allocator, strands, sheets, lighting.bindings);
            if (self.solids.targets) |t| try self.buildTargets(allocator, t.size);
        }
        self.stirWater();
    }

    pub fn setMarks(self: *Realistic, squares: gpu.Texture) !void {
        const t = if (self.terrain) |*t| t else return error.NoWorldDrawn;
        try t.setMarks(self.solids.device, squares, lighting.bindings, self.lights().resources());
    }

    fn stirWater(self: *Realistic) void {
        const w = if (self.water) |*w| w else return;
        const f = if (self.falls) |*f| f else return w.live.setPours(&.{});
        var pours: [falls.max_strands]live.Pour = undefined;
        for (pours[0..f.strands.len], f.strands) |*p, s| p.* = s.foot();
        w.live.setPours(pours[0..f.strands.len]);
    }

    pub fn draw(self: *Realistic, s: *Stage) !void {
        try self.smoothing.shake(s);
        try self.prepare(s);
        const solids = &self.solids;
        const light = self.lights();
        const ground: ?*const Terrain = if (self.terrain) |*t| t else null;
        const moved = try s.gather(.simulate, .{ s, self.sky.tables(), solids.drawn() });
        if (moved.of(terrain.Marks)) |marks| self.terrain.?.moveMarks(s.device, marks);
        const wet = try self.moveWater(s);
        if (solids.bender) |*b| b.draw(s.device, s.frame);

        self.sky.draw(s);
        const seen = try self.find(s);
        try self.shadows.draw(s, solids, light, ground, moved.of(shadow.Veil), self.bounce.weigh(s, self.sky.clouds));
        try self.bounce.draw(s, solids, light, ground, if (self.canopy) |c| c.horizons else null, self.hides());
        if (self.drawnGrass()) |g| {
            s.passes.label("grass light");
            g.lightBlades(s.frame, s.weather);
        }
        var mirrors: gi.Mirrors = .{ .bounce = &self.bounce, .solids = solids, .light = light };
        try s.ask(.shadow, .{ s, light, self.bounce.inside(), &mirrors });

        var scene = try self.colour(s, seen);
        try s.ask(.colour, .{ s, seen, light, &scene });
        if (wet.any) try self.layWater(s, wet, seen, &scene);
        scene.flow = self.flow(s, wet);
        try s.ask(.seeThrough, .{ s, seen, light, &scene });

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
            try self.buildTargets(s.allocator, s.size);
        };
        if (self.targets == null or !std.meta.eql(solids.targets.?.size, s.size)) try self.buildTargets(s.allocator, s.size);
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
            try g.prepare(d, &self.terrain.?, v, s.environment.sunDirection(), s.wind, if (self.water) |*w| &w.levels else null, lighting.bindings);
            if (!g.drawn() and self.terrain.?.ground.contact != 0) try self.terrain.?.setContact(d, null, lighting.bindings, light.resources());
        }
        solids.prepare(s);
    }

    fn drawnGrass(self: *Realistic) ?*Grass {
        const g = if (self.grass) |*g| g else return null;
        return if (g.drawn()) g else null;
    }

    const Wet = struct { any: bool = false, cascade: bool = false, throws: bool = false };

    fn moveWater(self: *Realistic, s: *const Stage) !Wet {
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
        if (!w.prepare(s.device, s.view, s.environment.seconds, s.seconds)) return .{};
        w.live.draw(s.passes, s.frame, w.indices, w.args, w.chunks.len);
        const sea = if (w.live.drawn and w.live.lively) if (w.sea) |*sea| sea else null else null;
        if (sea == null or sea.?.settings.parcels == 0) return .{ .any = true };
        if (self.surf) |*x| if (x.count != sea.?.settings.parcels) {
            x.deinit(s.device, s.allocator);
            self.surf = null;
        };
        if (self.surf == null) self.surf = try .init(s.device, sea.?, &w.live, sea.?.settings.parcels);
        self.surf.?.advance(s, sea.?, &w.live);
        return .{ .any = true, .throws = true };
    }

    fn hides(self: *const Realistic) f32 {
        if (self.water) |*w| if (w.sea) |*sea| return sea.settings.hides();
        return -1e9;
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
            skin.draw(s.frame, scene.colour, self.targets.?.skin.?);
        };
        if (self.falls) |*f| if (f.prepare(s.device, s.view.lod, s.environment.seconds)) {
            s.passes.label("falls");
            f.draw(s.frame, scene.colour, self.targets.?.falls.?, s.weather);
        };
        return scene;
    }

    fn layWater(self: *Realistic, s: *const Stage, wet: Wet, seen: pictures.Seen, scene: *pictures.Scene) !void {
        const w = &self.water.?;
        const t = self.targets.?.water.?;
        scene.colour = t.texture;
        if (t.sea) |sea| scene.depth = sea.depth;
        if (wet.cascade) return self.cascade.?.draw(s, &w.sea.?, t.texture, t.sea.?);
        if (w.sea) |*sea| {
            if (sea.visible) for (0..2) |_| s.passes.label("sea waves");
            s.passes.label("sea grid");
            sea.drawWaves(s.frame, t.sea.?);
        }
        s.passes.label("water");
        w.draw(s.frame, t, s.weather);
        const sea = if (w.sea) |*sea| sea else return;
        if (sea.on and sea.settings.plunge != null) try self.plunge.?.draw(s, sea, self.lights(), t.texture, t.sea.?.depth, seen.depth);
        if (!sea.visible or !w.live.drawn or !w.live.lively) return;
        s.passes.label("spray");
        sea.drawSpray(s.frame, t.texture, t.sea.?, s.weather, w.live.detail.clumps);
        if (wet.throws) try self.surf.?.draw(s, sea, &w.live, self.lights(), t.texture, t.sea.?.depth);
    }

    fn flow(self: *const Realistic, s: *const Stage, wet: Wet) ?pictures.Flow {
        const w = if (self.water) |*w| w else return null;
        if (wet.cascade) return .{ .texture = self.cascade.?.bodies.?[1], .window = .{ @floatFromInt(self.cascade.?.each), 0, 0, -1 } };
        if (w.sea) |*sea| if (sea.on and sea.settings.plunge != null) if (self.plunge.?.moves) |moves| return .{ .texture = moves, .window = .{ 2, 0, 0, -1 } };
        if (!w.live.drawn) return null;
        return .{ .texture = if (wet.throws) self.surf.?.moves else w.live.flow, .window = w.live.window(s.seconds) };
    }

    fn buildTargets(self: *Realistic, allocator: std.mem.Allocator, size: [2]u32) !void {
        const d = self.solids.device;
        if (self.cascade) |*c| c.forget(d);
        if (self.surf) |*s| s.deinit(d, allocator);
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
            .water = if (self.water) |*w| try w.target(d, size, solid.scene, solid.depth, self.solids.view_buffer, self.canopy, light.resources()) else null,
            .skin = if (self.skin) |s| try s.target(try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }), &self.solids) else null,
            .falls = if (self.falls) |*f| try f.groups(d, self.solids.view_buffer, solid.depth, light.resources()) else null,
        };
    }
};
