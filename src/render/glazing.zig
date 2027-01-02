const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const Stage = @import("stage.zig").Stage;
const lighting = @import("lighting.zig");

pub const Glazing = struct {
    corner: math.Vec3,
    across: math.Vec3,
    up: math.Vec3,
    sheets: f32 = 1,
    screen: f32 = 0,

    pub const Row = extern struct { corner: [4]f32, across: [4]f32, up: [4]f32 };

    pub fn row(g: Glazing) Row {
        return .{ .corner = at(g.corner, g.sheets), .across = at(g.across, 0), .up = at(g.up, g.screen) };
    }
};

pub const GlazingId = u32;

const most = 64;
const words_each = 14;

pub const LightWords = [1 + most * words_each]u32;

fn lightWords(all: []const Glazing) LightWords {
    var words: LightWords = @splat(0);
    words[0] = @intCast(all.len);
    for (all, 0..) |g, i| {
        const n = math.normalize(math.cross(g.across, g.up));
        const across = g.across / @as(math.Vec3, @splat(math.dot(g.across, g.across)));
        const up = g.up / @as(math.Vec3, @splat(math.dot(g.up, g.up)));
        const own = at(n, math.dot(n, g.corner)) ++ at(across, math.dot(across, g.corner)) ++ at(up, math.dot(up, g.corner)) ++ [_]f32{ g.sheets, g.screen };
        words[1 + words_each * i ..][0..words_each].* = @bitCast(own);
    }
    return words;
}

pub const Layer = struct {
    all: [most]Glazing = undefined,
    count: u32 = 0,
    rows: gpu.Buffer,
    screen: ?struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup, renewed: u32 } = null,
    mirrored: bool = false,

    pub fn init(d: *gpu.Device) !Layer {
        return .{ .rows = try d.createBuffer(.{ .size = most * @sizeOf(Glazing.Row), .usage = .{ .storage = true, .copy_dst = true } }) };
    }

    pub fn add(self: *Layer, g: Glazing) error{TooMuchGlazing}!GlazingId {
        if (self.count == most) return error.TooMuchGlazing;
        self.all[self.count] = g;
        self.count += 1;
        return self.count - 1;
    }

    pub fn list(self: *const Layer) []const Glazing {
        return self.all[0..self.count];
    }

    pub fn writeLight(self: *const Layer, d: *gpu.Device, to: gpu.Buffer, offset: usize) void {
        if (self.count == 0) return;
        const words = lightWords(self.list());
        d.writeBuffer(to, offset, std.mem.sliceAsBytes(words[0 .. 1 + words_each * self.count]));
    }

    pub fn arrange(self: *Layer, d: *gpu.Device, order: []const GlazingId) !u32 {
        if (self.mirrored) return error.GlazingMirroredTwice;
        self.mirrored = true;
        var rows: [most]Glazing.Row = undefined;
        for (order, rows[0..order.len]) |id, *row| row.* = self.all[id].row();
        d.writeBuffer(self.rows, 0, std.mem.sliceAsBytes(rows[0..order.len]));
        return @intCast(order.len);
    }

    pub fn mirror(self: *Layer, s: *const Stage, scene: gpu.Texture, depth: gpu.Texture, light: lighting.Lighting, count: u32, to: gpu.Texture) !void {
        if (self.screen == null or self.screen.?.renewed != s.renewed) {
            const pipeline = if (self.screen) |old| old.pipeline else try s.device.createRenderPipeline(.{
                .module = try s.device.createShaderModule(@embedFile("shaders/glazingmirror")),
                .vertex_entry = "vs_mirror",
                .fragment_entry = "fs_mirror",
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .bindings = &([_]gpu.Binding{ .uniform, .storage, .texture, .texture } ++ lighting.bindings),
            });
            const resources = [_]gpu.Resource{ .{ .buffer = s.uniform }, .{ .buffer = self.rows }, .{ .texture = scene }, .{ .texture = depth } } ++ light.resources();
            self.screen = .{ .pipeline = pipeline, .group = try s.device.createBindGroup(pipeline, &resources), .renewed = s.renewed };
        }
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = to } });
        pass.setPipeline(self.screen.?.pipeline);
        pass.setBindGroup(self.screen.?.group);
        pass.draw(6 * count, 1);
        pass.end();
    }
};

fn at(v: math.Vec3, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}
