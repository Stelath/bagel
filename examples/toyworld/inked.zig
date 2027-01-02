const bagel = @import("bagel");
const gpu = bagel.gpu;
const steps = bagel.steps;

pub const Inked = struct {
    sky: steps.Sky,
    solids: steps.Solids,
    shadows: steps.Shadows,
    bounced: steps.Bounced,
    bright: steps.Bright,
    outline: Outline,
    smoothing: steps.Smoothing,
    screen: steps.Screen,

    pub const places: []const bagel.Place = &.{ .simulate, .depth, .shadow, .surface, .colour };

    pub fn init(d: *gpu.Device) !Inked {
        return .{
            .sky = try .init(d),
            .solids = try .init(d),
            .shadows = try .init(d),
            .bounced = try .none(d),
            .bright = try .init(d),
            .outline = try .init(d),
            .smoothing = try .init(d),
            .screen = try .init(d),
        };
    }

    pub fn lights(f: *const Inked) bagel.Lighting {
        return .{ .sky = &f.sky, .shadows = &f.shadows.maps, .bounced = &f.bounced };
    }

    pub fn draw(f: *Inked, s: *bagel.Stage) !void {
        const light = f.lights();
        try f.smoothing.shake(s);
        f.sky.draw(s);
        try f.solids.ready(s, light);
        f.bright.prepare(s, 0);
        const moved = try s.gather(.simulate, .{ s, light, f.sky.tables(), f.solids.drawn() });

        const seen = try f.solids.find(s);
        try f.shadows.draw(s, &f.solids, light, null, moved.of(bagel.Veil), .{});
        try s.ask(.shadow, .{ s, seen, light });

        var scene = try f.solids.colour(s, seen);
        try f.outline.draw(s, scene);
        try s.ask(.colour, .{ s, seen, light, &scene });

        const steady = try f.smoothing.draw(s, &f.solids, scene, f.bright, null, f.sky.turned());
        try f.screen.draw(s, steady, f.bright, null, null);
    }
};

const Outline = struct {
    pipeline: gpu.RenderPipeline,
    groups: bagel.PictureGroups = .{},

    fn init(d: *gpu.Device) !Outline {
        return .{ .pipeline = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/outline")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .blend = .over,
            .cull_mode = .none,
            .bindings = &.{ .uniform, .texture },
        }) };
    }

    fn draw(o: *Outline, s: *const bagel.Stage, scene: bagel.Scene) !void {
        const group = try o.groups.get(s.device, o.pipeline, scene.depth, null, &.{ .{ .buffer = s.uniform }, .{ .texture = scene.depth } });
        s.passes.label("outline");
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = scene.colour, .load = .load } });
        pass.setPipeline(o.pipeline);
        pass.setBindGroup(group);
        pass.draw(3, 1);
        pass.end();
    }
};
