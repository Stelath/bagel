const std = @import("std");
const gpu = @import("../gpu.zig");
const Stage = @import("stage.zig").Stage;
const pictures = @import("pictures.zig");
const Solids = @import("solids.zig").Solids;
const lighting = @import("lighting.zig");
const Lighting = lighting.Lighting;
const Sky = @import("sky.zig").Sky;
const Ground = @import("ground.zig").Ground;
const shadow = @import("shadow.zig");
const gi = @import("gi.zig");
const Meter = @import("meter.zig").Meter;
const Smoothing = @import("smoothing.zig").Smoothing;
const lens_layer = @import("lens.zig");
const Lens = lens_layer.Lens;
const Screen = @import("screen.zig").Screen;
const Between = @import("between.zig").Between;
const Place = @import("extras.zig").Place;
const Skin = @import("skin.zig").Skin;

pub const Renderer = @import("renderer.zig").Renderer(Realistic);

pub const Realistic = struct {
    sky: Sky,
    solids: Solids,
    shadows: shadow.Cascades,
    bounce: gi.Clipmap,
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

    pub fn draw(self: *Realistic, s: *Stage) !void {
        try self.smoothing.shake(s);
        try self.prepare(s);
        const solids = &self.solids;
        const light = self.lights();
        const moved = try s.gather(.simulate, .{ s, light, self.sky.tables(), solids.drawn() });
        const ground = moved.of(Ground);

        self.sky.draw(s);
        const seen = try solids.find(s);
        try self.shadows.draw(s, solids, light, ground, moved.of(shadow.Veil), self.bounce.weigh(s, self.sky.clouds));
        try self.bounce.draw(s, solids, light, ground, if (moved.of(gi.Hidden)) |h| h.below else -1e9);
        var mirrors: gi.Mirrors = .{ .bounce = &self.bounce, .solids = solids, .light = light };
        try s.ask(.shadow, .{ s, seen, light, self.bounce.inside(), &mirrors });

        var scene = try self.colour(s, seen);
        try s.ask(.colour, .{ s, seen, light, &scene });
        try s.ask(.seeThrough, .{ s, seen, light, moved, &scene });

        const bright = try self.meter.measure(s, scene);
        const lens = try Lens.ready(&self.lens, s);
        if (lens) |l| try l.focus(s, &scene, bright, &self.bounce.light);
        self.smoothing.wants_motion = s.environment.lens.shutter > 0 or self.between.wanted();
        var steady = try self.smoothing.draw(s, solids, scene, bright, if (ground) |g| g.blades else null, self.sky.turned());
        if (lens) |l| try l.smear(s, &steady);
        const over = try s.gather(.afterSmoothing, .{ s, seen, light, &steady });
        if (over.of(pictures.Cover) != null) scene.colour = steady.colour;
        if (lens) |l| try l.spread(s, scene, steady);
        const to = try self.between.target(s.device, s.frame, self.smoothing.told());
        try self.screen.draw(s, steady, bright, lens, to);
        if (to != null) try self.between.draw(s, self.smoothing.told().?, if (s.environment.lens.distortion != 0) lens.?.uniform else null);
    }

    fn prepare(self: *Realistic, s: *Stage) !void {
        const solids = &self.solids;
        if (solids.stale) {
            try solids.build(s.allocator, self.lights());
            if (self.lit_skin) |t| self.lit_skin = try self.skin.?.target(t.light, solids);
        }
        if (solids.targets == null or !std.meta.eql(solids.targets.?.size, s.size)) try self.buildTargets(s.size);
        try self.smoothing.guide(s.device, s.size, !solids.reference);

        s.weather = self.sky.weather;
        s.guides = self.smoothing.guides != null;
        try solids.begin(s);
        self.meter.prepare(s);
        solids.prepare(s);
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
        try s.ask(.surface, .{ &pass, s.variant() });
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
