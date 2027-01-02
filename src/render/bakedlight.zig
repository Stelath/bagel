const std = @import("std");
const light = @import("light");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const Stage = @import("stage.zig").Stage;
const Solids = @import("solids.zig").Solids;
const Lighting = @import("lighting.zig").Lighting;
const sky_layer = @import("sky.zig");
const Environment = @import("environment.zig").Environment;

pub const Uniform = extern struct {
    levels: [light.max_levels]light.Level = @splat(.{ .origin = @splat(0), .spacing = 1, .dims = @splat(0), .first = 0 }),
    count: u32,
    lift: f32 = light.lift,
    most_lift: f32 = light.most_lift,
    share: f32 = 1,
};

pub const BakedLight = struct {
    lit: light.Lit,
    levels: Uniform,
    uniform: gpu.Buffer,
    cells: gpu.Buffer,
    points: gpu.Buffer,
    alone: gpu.RenderPipeline,
    over: gpu.RenderPipeline,
    group: ?struct { depth: gpu.Texture, instances: gpu.Buffer, group: gpu.BindGroup } = null,

    const bindings = [_]gpu.Binding{ .uniform, .uniform, .uniform, .texture, .texture, .storage, .storage, .storage, .storage, .storage };

    pub fn init(d: *gpu.Device, bytes: []const u8) !BakedLight {
        const l: light.Light = try .read(bytes);
        const storage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true };
        const module = try d.createShaderModule(@embedFile("shaders/bakedlight"));
        var desc: gpu.RenderPipelineDesc = .{ .module = module, .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &bindings };
        const alone = try d.createRenderPipeline(desc);
        desc.blend = .over;
        var u: Uniform = .{ .count = @intCast(l.levels.len) };
        for (u.levels[0..l.levels.len], l.levels) |*to, from| to.* = from;
        const b: BakedLight = .{
            .lit = l.lit,
            .levels = u,
            .uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
            .cells = try d.createBuffer(.{ .size = l.cells.len * 4, .usage = storage }),
            .points = try d.createBuffer(.{ .size = @max(l.points.len, 1) * @sizeOf(light.Point), .usage = storage }),
            .alone = alone,
            .over = try d.createRenderPipeline(desc),
        };
        d.writeBuffer(b.uniform, 0, std.mem.asBytes(&b.levels));
        d.writeBuffer(b.cells, 0, std.mem.sliceAsBytes(l.cells));
        d.writeBuffer(b.points, 0, std.mem.sliceAsBytes(l.points));
        return b;
    }

    pub fn weigh(b: *BakedLight, d: *gpu.Device, e: Environment, clouds: [2]f32) f32 {
        const share = shareOf(b.lit, e.sunDirection(), clouds, e.sky_light);
        if (share != b.levels.share) {
            b.levels.share = share;
            d.writeBuffer(b.uniform, 0, std.mem.asBytes(&b.levels));
        }
        return share;
    }

    pub fn draw(b: *BakedLight, stage: *const Stage, solids: *const Solids, by: Lighting, pass: *gpu.RenderPass) !void {
        const t = solids.targets.?;
        const s = solids.stream.?;
        if (b.group == null or !std.meta.eql(b.group.?.depth, t.depth) or !std.meta.eql(b.group.?.instances, s.instances)) b.group = .{ .depth = t.depth, .instances = s.instances, .group = try stage.device.createBindGroup(b.alone, &.{
            .{ .buffer = stage.uniform }, .{ .buffer = by.bounced.uniform }, .{ .buffer = b.uniform },   .{ .texture = t.depth }, .{ .texture = t.ids },
            .{ .buffer = s.draws },       .{ .buffer = s.clusters },         .{ .buffer = s.materials }, .{ .buffer = b.cells },  .{ .buffer = b.points },
        }) };
        pass.setPipeline(if (b.levels.share == 1) b.alone else b.over);
        pass.setBindGroup(b.group.?.group);
        pass.draw(3, 1);
    }
};

fn shareOf(lit: light.Lit, sun: math.Vec3, clouds: [2]f32, sky_light: f32) f32 {
    const off = math.length(sun - @as(math.Vec3, lit.sun)) * std.math.deg_per_rad;
    const least = @min(lit.sky_light, sky_light) / @max(lit.sky_light, sky_light, 1e-3);
    const cloud = @max(@abs(clouds[0] - lit.clouds[0]), @abs(clouds[1] - lit.clouds[1]) / @max(lit.clouds[1], 1));
    return fade(0.5, 3, off) * fade(0.02, 0.15, cloud) * fade(0.02, 0.15, 1 - least);
}

fn fade(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((to - x) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

pub fn writeScene(allocator: std.mem.Allocator, io: std.Io, solids: *const Solids, e: Environment, clouds: [2]f32, sky: []const [4]f16, path: []const u8) !void {
    var instances: std.ArrayList(light.Instance) = .empty;
    defer instances.deinit(allocator);
    var meshes: std.ArrayList(u32) = .empty;
    defer meshes.deinit(allocator);
    for (solids.baked_instances.items, solids.instance_meshes.items) |i, mesh| if (mesh & shared.moves == 0 and i.scale > 0) {
        try instances.append(allocator, .{ .position = i.position, .scale = i.scale, .rotation = i.rotation });
        try meshes.append(allocator, mesh);
    };
    var names: std.ArrayList(u8) = .empty;
    defer names.deinit(allocator);
    for (solids.detail.items) |d| {
        try names.appendSlice(allocator, d.name);
        try names.append(allocator, 0);
    }
    const unit: math.Vec3 = @splat(1.0 / @as(f32, shared.light_unit));
    const lamps = try allocator.alloc(light.Lamp, e.lamps.len);
    defer allocator.free(lamps);
    for (lamps, e.lamps) |*to, l| to.* = .{ .position = l.position, .radius = l.radius, .light = l.light * unit, .reach = l.reach, .facing = if (l.facing) |f| math.normalize(f) else @splat(0), .spread = if (l.facing != null) @cos(l.spread) else -2 };
    var texels: [light.sky_size[0] * light.sky_size[1]][3]f32 = undefined;
    for (&texels, sky[0..texels.len]) |*to, s| to.* = .{ s[0], s[1], s[2] };
    const sun = sky[texels.len];
    const tint = std.math.lerp(@as(math.Vec3, @splat(1)), math.Vec3{ 0.64, 0.67, 0.52 }, @as(math.Vec3, @splat(std.math.clamp(e.foliage_variation, 0, 1))));
    const scene: light.Scene = .{
        .lit = .{ .sun = e.sunDirection(), .clouds = clouds, .sky_light = e.sky_light },
        .sun = .{ sun[0], sun[1], sun[2] },
        .leaf = tint,
        .sky = &texels,
        .lamps = lamps,
        .meshes = meshes.items,
        .instances = instances.items,
        .names = names.items,
    };
    const file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [1 << 14]u8 = undefined;
    var writer = file.writer(io, &buffer);
    try scene.write(&writer.interface);
    try writer.interface.flush();
}

pub fn drawSky(d: *gpu.Device, sky: *const sky_layer.Sky, frame: *gpu.Frame) !gpu.Texture {
    const count = light.sky_size[0] * light.sky_size[1] + 1;
    const pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/skyprobe_light")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &([_]gpu.Binding{ .storage, .texture } ++ sky_layer.bindings) });
    var asked: [count]shared.Probe = undefined;
    for (asked[0 .. count - 1], 0..) |*p, i| {
        const way = light.skyWay(i);
        p.* = .{ .kind = .open_radiance, .at = .{ way[0], way[1], way[2], 0 } };
    }
    asked[count - 1] = .{ .kind = .sun, .at = @splat(0) };
    const probes = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(asked)), .usage = .{ .storage = true, .copy_dst = true } });
    d.writeBuffer(probes, 0, std.mem.sliceAsBytes(&asked));
    const target = try d.createTexture(.{ .width = count, .height = 1, .format = .rgba16_float, .usage = .{ .render_target = true, .copy_src = true } });
    var pass = frame.beginRenderPass(.{ .color = .{ .texture = target } });
    pass.setPipeline(pipeline);
    pass.setBindGroup(try d.createBindGroup(pipeline, &([_]gpu.Resource{ .{ .buffer = probes }, .{ .texture = sky.transmittance } } ++ sky.resources())));
    pass.draw(3, 1);
    pass.end();
    return target;
}

test "baked light gives way as the sun moves" {
    const lit: light.Lit = .{ .sun = .{ 0, 1, 0 }, .clouds = .{ 0.4, 8 }, .sky_light = 1 };
    const turned = struct {
        fn by(degrees: f32) math.Vec3 {
            return .{ @sin(std.math.degreesToRadians(degrees)), @cos(std.math.degreesToRadians(degrees)), 0 };
        }
    }.by;
    try std.testing.expectEqual(1, shareOf(lit, turned(0), .{ 0.4, 8 }, 1));
    try std.testing.expectEqual(1, shareOf(lit, turned(0.49), .{ 0.4, 8 }, 1));
    try std.testing.expectApproxEqAbs(0.5, shareOf(lit, turned(1.75), .{ 0.4, 8 }, 1), 0.01);
    try std.testing.expectEqual(0, shareOf(lit, turned(3.01), .{ 0.4, 8 }, 1));
    try std.testing.expectEqual(0, shareOf(lit, turned(0), .{ 0.7, 8 }, 1));
    try std.testing.expectEqual(0, shareOf(lit, turned(0), .{ 0.4, 8 }, 0.5));
}

test "shaders repeat these constants" {
    try shared.expectMirrored("bakedlight.slang", .{ .{ "BAKED_LEVELS", light.max_levels }, .{ "BAKED_SIDE", light.side } });
}

test "layouts match slangc's reflection" {
    try shared.expectLayouts("bakedlight", .{.{ Uniform, "baked" }});
}
