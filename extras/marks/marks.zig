const std = @import("std");
const bagel = @import("bagel");
const math = @import("math");
const gpu = bagel.gpu;

pub const Mark = struct {
    x: f32,
    z: f32,
    turn: f32 = 0,
    long: f32,
    wide: f32,
    depth: f32,
    stamp: u32 = 0,
};

const Row = extern struct { place: [4]f32, shape: [4]f32 };
const Square = extern struct { corner: [2]f32, side: f32, pad: f32 = 0 };

const texels = 2048;
const sides = [2]f32{ 16, 64 };
const step = 1.0 / 32.0;

pub const Layer = struct {
    marks: ?Marks = null,

    pub fn draw(self: *Layer, app: *bagel.App, marks: []const Mark, stamps: []const u8, side: u32, lighter: f32) !void {
        const d = app.renderer.device;
        const new: Marks = try .init(d, app.allocator, marks, stamps, side, lighter);
        try app.renderer.steps.setMarks(new.squares);
        if (self.marks) |*m| m.deinit(d);
        self.marks = new;
    }

    pub fn deinit(self: *Layer, d: *gpu.Device, _: std.mem.Allocator) void {
        if (self.marks) |*m| m.deinit(d);
    }

    pub fn simulate(self: *Layer, s: *const bagel.Stage) !?bagel.Marks {
        const m = if (self.marks) |*m| m else return null;
        return .{ .squares = m.follow(s.device, s.frame, s.view.lod.eye) orelse return null };
    }
};

const Marks = struct {
    count: u32,
    lighter: f32,
    squares: gpu.Texture,
    rows: gpu.Buffer,
    pictures: gpu.Texture,
    uniforms: [2]gpu.Buffer,
    groups: [2]gpu.BindGroup,
    pipeline: gpu.RenderPipeline,
    corners: [2][2]f32 = @splat(@splat(std.math.inf(f32))),

    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, marks: []const Mark, stamps: []const u8, side: u32, lighter: f32) !Marks {
        const each = @as(usize, side) * side * 4;
        if (marks.len == 0 or side == 0 or stamps.len == 0 or stamps.len % each != 0 or !std.math.isPowerOfTwo(side)) return error.StampSize;
        const layers: u32 = @intCast(stamps.len / each);
        const rows = try allocator.alloc(Row, marks.len);
        defer allocator.free(rows);
        for (rows, marks) |*r, m| {
            if (m.stamp >= layers) return error.StampMissing;
            r.* = .{ .place = .{ m.x, m.z, @cos(m.turn), @sin(m.turn) }, .shape = .{ m.long / 2, m.wide / 2, m.depth, @floatFromInt(m.stamp) } };
        }
        const buffer = try d.createBuffer(.{ .size = rows.len * @sizeOf(Row), .usage = .{ .storage = true, .copy_dst = true } });
        d.writeBuffer(buffer, 0, std.mem.sliceAsBytes(rows));

        const levels = std.math.log2_int(u32, side) + 1;
        const pictures = try d.createTexture(.{ .width = side, .height = side, .dimension = .@"2d_array", .layers = layers, .mip_levels = levels, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
        const work = try allocator.alloc([4]u8, side * side);
        defer allocator.free(work);
        for (0..layers) |layer| {
            @memcpy(std.mem.sliceAsBytes(work), stamps[layer * each ..][0..each]);
            var s: usize = side;
            for (0..levels) |level| {
                d.writeTexture(pictures, @intCast(level), @intCast(layer), std.mem.sliceAsBytes(work[0 .. s * s]));
                const half = s / 2;
                for (0..half) |y| for (0..half) |x| {
                    const i = 2 * y * s + 2 * x;
                    for (&work[y * half + x], 0..) |*out, c| out.* = @intCast((@as(u32, work[i][c]) + work[i + 1][c] + work[i + s][c] + work[i + s + 1][c] + 2) / 4);
                };
                s = half;
            }
        }

        var self: Marks = .{
            .count = @intCast(marks.len),
            .lighter = lighter,
            .rows = buffer,
            .pictures = pictures,
            .squares = try d.createTexture(.{ .width = texels, .height = texels, .dimension = .@"2d_array", .layers = 2, .format = .rg16_float, .usage = .{ .render_target = true, .sampled = true } }),
            .uniforms = undefined,
            .groups = undefined,
            .pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/marks")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rg16_float,
                .cull_mode = .none,
                .blend = .add,
                .bindings = &.{ .uniform, .storage, .texture, .sampler },
            }),
        };
        const sampler = try d.createSampler(.{ .address_mode = .clamp_to_edge });
        for (&self.uniforms, &self.groups) |*u, *g| {
            u.* = try d.createBuffer(.{ .size = @sizeOf(Square), .usage = .{ .uniform = true, .copy_dst = true } });
            g.* = try d.createBindGroup(self.pipeline, &.{ .{ .buffer = u.* }, .{ .buffer = buffer }, .{ .texture = pictures }, .{ .sampler = sampler } });
        }
        return self;
    }

    pub fn deinit(self: *Marks, d: *gpu.Device) void {
        d.destroyTexture(self.squares);
        d.destroyTexture(self.pictures);
        d.destroyBuffer(self.rows);
        for (self.uniforms) |u| d.destroyBuffer(u);
    }

    pub fn follow(self: *Marks, d: *gpu.Device, frame: *gpu.Frame, eye: math.Vec3) ?[2][4]f32 {
        var moved = false;
        for (&self.corners, sides, 0..) |*corner, side, k| {
            const now = cornerFor(eye, side);
            if (std.mem.eql(f32, corner, &now)) continue;
            corner.* = now;
            moved = true;
            d.writeBuffer(self.uniforms[k], 0, std.mem.asBytes(&Square{ .corner = now, .side = side }));
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = self.squares, .layer = @intCast(k), .clear = .{ 0, 0, 0, 0 } } });
            pass.setPipeline(self.pipeline);
            pass.setBindGroup(self.groups[k]);
            pass.draw(6, self.count);
            pass.end();
        }
        if (!moved) return null;
        var out: [2][4]f32 = undefined;
        for (&out, self.corners, sides) |*o, c, side| o.* = .{ c[0], c[1], 1 / side, self.lighter };
        return out;
    }
};

fn cornerFor(eye: math.Vec3, side: f32) [2]f32 {
    const by = side * step;
    return .{ @round(eye[0] / by) * by - side / 2, @round(eye[2] / by) * by - side / 2 };
}

test "a square holds the eye near its middle and moves by whole texels" {
    for (sides) |side| for ([_]f32{ -301.7, -0.2, 0, 3.99, 512.3 }) |x| {
        const c = cornerFor(.{ x, 0, -x }, side);
        try std.testing.expect(@abs(x - c[0] - side / 2) <= side * step / 2 + 1e-3);
        const t = c[0] / side * texels;
        try std.testing.expectEqual(@round(t), t);
    };
}

test "the shaders read the structs as they are written" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const marks = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/marks/" ++ format), .{});
        defer marks.deinit();
        try bagel.expectLayout(Square, marks.value, "square");
        try bagel.expectLayout(Row, marks.value, "marks");
    }
}
