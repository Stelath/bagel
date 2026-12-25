//! Light a game baked when it was built (`Game.baked_light` in build.zig; tools/light bakes it, light.zig says what is in the
//! file), in place of the live indirect light (gi.zig) for as long as the sun stands where it did: past half a degree the
//! live light comes in, and by three it is all there is. What moves takes the light of the points about it and does not shade
//! them. The sun, the lamps, their shadows, the sky, fog and glass stay live.

const std = @import("std");
const light = @import("light");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const Environment = @import("environment.zig").Environment;

/// Mirrored by `BakedLight` in shaders/bakedlight.slang.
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
    /// Over the live light, by its alpha.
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

    /// Settles and returns how much of the frame's light is the baked one under `e` and `clouds` (`Sky.clouds`).
    pub fn weigh(b: *BakedLight, d: *gpu.Device, e: Environment, clouds: [2]f32) f32 {
        const share = shareOf(b.lit, e.sunDirection(), clouds, e.sky_light);
        if (share != b.levels.share) {
            b.levels.share = share;
            d.writeBuffer(b.uniform, 0, std.mem.asBytes(&b.levels));
        }
        return share;
    }

    /// Draws its share of the light into the gathered light's texture, over the live one at less than all of it.
    pub fn draw(b: *BakedLight, r: *render.Renderer, pass: *gpu.RenderPass) !void {
        const t = r.targets.?;
        const s = r.stream.?;
        if (b.group == null or !std.meta.eql(b.group.?.depth, t.depth) or !std.meta.eql(b.group.?.instances, s.instances)) b.group = .{ .depth = t.depth, .instances = s.instances, .group = try r.device.createBindGroup(b.alone, &.{
            .{ .buffer = r.view_buffer }, .{ .buffer = r.sky.gi.uniform }, .{ .buffer = b.uniform },   .{ .texture = t.depth }, .{ .texture = t.ids },
            .{ .buffer = s.draws },       .{ .buffer = s.clusters },       .{ .buffer = s.materials }, .{ .buffer = b.cells },  .{ .buffer = b.points },
        }) };
        pass.setPipeline(if (b.levels.share == 1) b.alone else b.over);
        pass.setBindGroup(b.group.?.group);
        pass.draw(3, 1);
    }
};

fn shareOf(lit: light.Lit, sun: math.Vec3, clouds: [2]f32, sky_light: f32) f32 {
    // By the chord, which tells small angles exactly.
    const off = math.length(sun - @as(math.Vec3, lit.sun)) * std.math.deg_per_rad;
    const least = @min(lit.sky_light, sky_light) / @max(lit.sky_light, sky_light, 1e-3);
    const cloud = @max(@abs(clouds[0] - lit.clouds[0]), @abs(clouds[1] - lit.clouds[1]) / @max(lit.clouds[1], 1));
    return fade(0.5, 3, off) * fade(0.02, 0.15, cloud) * fade(0.02, 0.15, 1 - least);
}

fn fade(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((to - x) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

/// Writes the scene the baker reads: what stands still, the sun, the sky and the lamps, as the last frame had them.
/// shortcut: baked meshes only; add the ground of `App.drawWorld` and plain meshes when a game with them bakes.
pub fn writeScene(allocator: std.mem.Allocator, io: std.Io, r: *const render.Renderer, e: Environment, sky: []const [4]f16, path: []const u8) !void {
    var instances: std.ArrayList(light.Instance) = .empty;
    defer instances.deinit(allocator);
    var meshes: std.ArrayList(u32) = .empty;
    defer meshes.deinit(allocator);
    for (r.baked_instances.items, r.instance_meshes.items) |i, mesh| if (mesh & shared.moves == 0 and i.scale > 0) {
        try instances.append(allocator, .{ .position = i.position, .scale = i.scale, .rotation = i.rotation });
        try meshes.append(allocator, mesh);
    };
    var names: std.ArrayList(u8) = .empty;
    defer names.deinit(allocator);
    for (r.detail.items) |d| {
        try names.appendSlice(allocator, d.name);
        try names.append(allocator, 0);
    }
    const unit: math.Vec3 = @splat(1.0 / @as(f32, render.light_unit));
    const lamps = try allocator.alloc(light.Lamp, e.lamps.len);
    defer allocator.free(lamps);
    for (lamps, e.lamps) |*to, l| to.* = .{ .position = l.position, .radius = l.radius, .light = l.light * unit, .reach = l.reach, .facing = if (l.facing) |f| math.normalize(f) else @splat(0), .spread = if (l.facing != null) @cos(l.spread) else -2 };
    var texels: [light.sky_size[0] * light.sky_size[1]][3]f32 = undefined;
    for (&texels, sky[0..texels.len]) |*to, s| to.* = .{ s[0], s[1], s[2] };
    const sun = sky[texels.len];
    // `leafTint` in shaders/lighting.slang, on average.
    const tint = std.math.lerp(@as(math.Vec3, @splat(1)), math.Vec3{ 0.64, 0.67, 0.52 }, @as(math.Vec3, @splat(std.math.clamp(e.foliage_variation, 0, 1))));
    const scene: light.Scene = .{
        .lit = .{ .sun = e.sunDirection(), .clouds = r.sky.clouds, .sky_light = e.sky_light },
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

/// Draws what `writeScene` takes as `sky` into the texture it returns: the sky's light by `light.skyWay`, and the sun's.
pub fn drawSky(d: *gpu.Device, r: *const render.Renderer, frame: *gpu.Frame) !gpu.Texture {
    const own = @import("sky.zig").own_bindings;
    const count = light.sky_size[0] * light.sky_size[1] + 1;
    const pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/skyprobe_light")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &([_]gpu.Binding{ .storage, .texture } ++ own) });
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
    pass.setBindGroup(try d.createBindGroup(pipeline, &([_]gpu.Resource{ .{ .buffer = probes }, .{ .texture = r.sky.transmittance } } ++ r.sky.resources()[0..own.len].*)));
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
