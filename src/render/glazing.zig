const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const render = @import("renderer.zig");
const sky = @import("sky.zig");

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

    pub fn mirror(self: *Layer, r: *render.Renderer, frame: *gpu.Frame, order: []const GlazingId, to: gpu.Texture) !void {
        if (self.mirrored) return error.GlazingMirroredTwice;
        self.mirrored = true;
        var rows: [most]Glazing.Row = undefined;
        for (order, rows[0..order.len]) |id, *row| row.* = self.all[id].row();
        r.device.writeBuffer(self.rows, 0, std.mem.sliceAsBytes(rows[0..order.len]));
        const count: u32 = @intCast(order.len);
        r.label("glazing mirror");
        if (r.clipmap.mirrorGlazing(r, frame, to, count)) return;
        if (self.screen == null or self.screen.?.renewed != r.renewed) {
            const pipeline = if (self.screen) |s| s.pipeline else try r.device.createRenderPipeline(.{
                .module = try r.device.createShaderModule(@embedFile("shaders/glazingmirror")),
                .vertex_entry = "vs_mirror",
                .fragment_entry = "fs_mirror",
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .bindings = &([_]gpu.Binding{ .uniform, .storage, .texture, .texture } ++ sky.bindings),
            });
            const targets = r.targets.?;
            const resources = [_]gpu.Resource{ .{ .buffer = r.view_buffer }, .{ .buffer = self.rows }, .{ .texture = targets.scene }, .{ .texture = targets.depth } } ++ r.sky.resources();
            self.screen = .{ .pipeline = pipeline, .group = try r.device.createBindGroup(pipeline, &resources), .renewed = r.renewed };
        }
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = to } });
        pass.setPipeline(self.screen.?.pipeline);
        pass.setBindGroup(self.screen.?.group);
        pass.draw(6 * count, 1);
        pass.end();
    }
};

fn at(v: math.Vec3, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}
