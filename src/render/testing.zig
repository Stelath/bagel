const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("math");
const format = @import("world_format");
const shared = @import("shared.zig");
const View = @import("view.zig").View;
const extras_layer = @import("extras.zig");
const World = @import("../world/world.zig").World;
const Renderer = @import("realistic.zig").Renderer;

pub const hysteresis = @import("../world/world.zig").hysteresis;
pub const Kind = @import("streamed.zig").Kind;
pub const Counts = shared.Counts;
pub const far_header = shared.far_header;
pub const has_ground = extras_layer.any("layForTest");
pub const no_id = shared.no_id;
pub const terrain_id = shared.terrain_id;
pub const canopy_id = shared.canopy_id;

pub const Ground = struct {
    vertices: [4]baked.Vertex,
    material: [1]baked.Material = .{.{ .base_color_texture = 0, .normal_texture = 1, .metallic_roughness_texture = 2, .metallic_factor = 0 }},
    textures: [3]baked.Texture,
    data: []u8,

    pub const Look = struct {
        metres: f32 = 2,
        colour: [3]f32,
        pattern: f32 = 0.5,
        height: [2]u8 = .{ 0, 255 },
        tint_levels: bool = false,
        phase: f32 = 0,
    };

    pub const texture_side = 64;
    const levels = baked.mipCount(texture_side, texture_side);
    const level_tints = [_][3]f32{ .{ 1, 0.4, 0.4 }, .{ 0.4, 1, 0.4 }, .{ 0.4, 0.4, 1 }, .{ 1, 1, 0.4 }, .{ 0.4, 1, 1 }, .{ 1, 0.4, 1 }, .{ 1, 1, 1 } };

    pub fn init(allocator: std.mem.Allocator, look: Look) !Ground {
        var s: Ground = .{ .vertices = undefined, .textures = undefined, .data = undefined };
        const m = look.metres;
        for (&s.vertices, [_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |*v, c|
            v.* = .{ .position = .{ c[0] * m, 0, c[1] * m }, .u = c[0], .v = c[1], .normal = .{ 0, 1, 0 } };
        var bytes: u64 = 0;
        for (&s.textures, [_]baked.Format{ .rgba8_srgb, .rgba8_unorm, .rgba8_unorm }) |*t, f| {
            t.* = .{ .width = texture_side, .height = texture_side, .mip_count = levels, .format = f, .offset = bytes };
            bytes += t.levelOffset(levels);
        }
        s.data = try allocator.alloc(u8, @intCast(bytes));
        var linear: [texture_side * texture_side][4]f32 = undefined;
        for (0..3) |kind| {
            for (0..texture_side) |y| for (0..texture_side) |x| {
                const u = (@as(f32, @floatFromInt(x)) + 0.5) / texture_side * std.math.tau;
                const v = (@as(f32, @floatFromInt(y)) + 0.5) / texture_side * std.math.tau;
                const p = @sin(u + look.phase) * @cos(v - look.phase);
                const q = @cos(u - 2 * look.phase) * @sin(2 * v);
                const h = 0.5 + 0.5 * p;
                linear[y * texture_side + x] = switch (kind) {
                    0 => .{ look.colour[0] * (1 + look.pattern * p), look.colour[1] * (1 + look.pattern * q), look.colour[2] * (1 + look.pattern * p * q), (@as(f32, @floatFromInt(look.height[0])) * (1 - h) + @as(f32, @floatFromInt(look.height[1])) * h) / 255 },
                    1 => .{ 0.5 + 0.2 * p, 0.5 + 0.2 * q, 1, 1 },
                    else => .{ 0, 0.6 + 0.3 * q, 0, 1 },
                };
            };
            var n: usize = texture_side;
            for (0..levels) |level| {
                const out = s.data[@intCast(s.textures[kind].offset + s.textures[kind].levelOffset(@intCast(level)))..];
                for (linear[0 .. n * n], 0..) |c, i| for (0..4) |ch| {
                    const tinted = if (kind == 0 and ch < 3 and look.tint_levels) c[ch] * level_tints[level][ch] else c[ch];
                    out[i * 4 + ch] = if (kind == 0 and ch < 3) srgb(tinted) else unorm(tinted);
                };
                const half = @max(1, n / 2);
                for (0..half) |y| for (0..half) |x| {
                    var sum: [4]f32 = @splat(0);
                    for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
                        for (&sum, linear[(2 * y + dy) * n + 2 * x + dx]) |*a, b| a.* += b;
                    };
                    for (&linear[y * half + x], sum) |*a, b| a.* = b / 4;
                };
                n = half;
            }
        }
        return s;
    }

    pub fn deinit(s: Ground, allocator: std.mem.Allocator) void {
        allocator.free(s.data);
    }

    pub fn mesh(s: *const Ground) baked.Mesh {
        return .{ .bounds = .{ 0, 0, 0, 0 }, .vertices = &s.vertices, .indices = &.{}, .clusters = &.{}, .materials = &s.material, .textures = &s.textures, .texture_data = s.data };
    }
};

fn unorm(x: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}

fn srgb(x: f32) u8 {
    const l = std.math.clamp(x, 0, 1);
    return unorm(if (l <= 0.0031308) l * 12.92 else 1.055 * std.math.pow(f32, l, 1.0 / 2.4) - 0.055);
}

pub fn project(v: View, size: [2]u32, p: math.Vec3) ?[2]usize {
    const c = math.mulVec(v.view_proj, .{ p[0], p[1], p[2], 1 });
    if (c[3] <= 0) return null;
    const x = (c[0] / c[3] * 0.5 + 0.5) * @as(f32, @floatFromInt(size[0]));
    const y = (0.5 - c[1] / c[3] * 0.5) * @as(f32, @floatFromInt(size[1]));
    if (x < 5 or y < 5 or x > @as(f32, @floatFromInt(size[0])) - 5 or y > @as(f32, @floatFromInt(size[1])) - 5) return null;
    return .{ @intFromFloat(x), @intFromFloat(y) };
}

pub fn layGround(extras: *extras_layer.Extras, d: *gpu.Device, allocator: std.mem.Allocator, view: gpu.Buffer, index: format.Index, ground: format.Ground, colour: [3]f32) !void {
    const set: Ground = try .init(allocator, .{ .colour = colour, .pattern = 0 });
    defer set.deinit(allocator);
    const weights = try allocator.alloc(u8, @as(usize, index.texels) * index.texels);
    defer allocator.free(weights);
    @memset(weights, 255);
    try extras_layer.each(extras, "layForTest", .{ d, allocator, view, index, ground, set.mesh(), weights });
}

pub fn openWorld(allocator: std.mem.Allocator, io: std.Io, radius: f32) !?*World {
    if (!@import("world_files").present) return null;
    const w = try allocator.create(World);
    errdefer allocator.destroy(w);
    w.* = try World.open(allocator, io, try @import("../world/files.zig").source(io), radius);
    return w;
}

pub fn closeWorld(allocator: std.mem.Allocator, w: *World) void {
    w.deinit();
    allocator.destroy(w);
}

pub fn load(w: *World, r: *Renderer, eye: math.Vec3) !void {
    var quiet: u32 = 0;
    while (quiet < 2) {
        const changes = try w.update(eye);
        r.applyWorld(changes);
        w.wait();
        quiet = if (changes.len == 0) quiet + 1 else 0;
    }
}

pub fn planted(allocator: std.mem.Allocator, d: *gpu.Device, w: *World, mesh: baked.Mesh) !Renderer {
    var r = try Renderer.init(d);
    errdefer r.deinit(allocator);
    r.steps.smoothing.on = false;
    r.steps.bounce.settings.enabled = false;
    r.steps.solids.texture_size = 16;
    r.steps.solids.culling = .{ .instances = false, .clusters = false };
    r.steps.shadows.settings.cache = false;
    const id = try r.steps.solids.addBakedMesh(allocator, mesh);
    const kinds = try allocator.alloc(Kind, w.index.kinds.count);
    defer allocator.free(kinds);
    for (kinds, 0..) |*k, i| k.* = .{ .mesh = if (i + 1 < kinds.len) r.steps.solids.meshes.items[id].baked else null, .scale = if (i == 0) 0.5 else 1 };
    try r.steps.solids.setWorld(allocator, w, kinds);
    try layGround(&r.extras, d, allocator, r.steps.solids.view_buffer, w.index, w.ground, .{ 0.1, 0.1, 0.1 });
    return r;
}

pub const Camera = struct { eye: math.Vec3, target: math.Vec3 };

pub fn lookouts(w: *const World) [3]Camera {
    const g = w.ground;
    const half = w.index.size / 2;
    var top: math.Vec3 = .{ 0, -std.math.inf(f32), 0 };
    var z = -half * 0.7;
    while (z < half * 0.7) : (z += 8) {
        var x = -half * 0.7;
        while (x < half * 0.7) : (x += 8) if (g.height(x, z) > top[1]) {
            top = .{ x, g.height(x, z), z };
        };
    }
    const toward_centre = if (@abs(top[0]) + @abs(top[2]) > 1) math.normalize(.{ -top[0], 0, -top[2] }) else math.Vec3{ 0, 0, -1 };
    const centre: math.Vec3 = .{ 0, g.height(0, 0), 0 };
    const air: math.Vec3 = .{ 0, g.height(0, half * 0.5) + 600, half * 0.5 };
    return .{
        .{ .eye = centre + math.Vec3{ 0, 1.7, 0 }, .target = centre + math.Vec3{ 0, 1.6, -1 } },
        .{ .eye = top + math.Vec3{ 0, 14, 0 }, .target = top + math.Vec3{ 0, 13.8, 0 } + toward_centre },
        .{ .eye = air, .target = air + math.Vec3{ 0, -0.35, -1 } },
    };
}
