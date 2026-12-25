//! Marks pressed into the ground: footprints, paws, treads. Each is a stamp, a small picture of how deep it goes and of
//! what it throws up loose, laid on the ground with a place, a turn and a depth in metres. Those about the eye are drawn
//! from above into two squares (shaders/marks.slang), a fine one and a coarse one further out, again only when the eye has
//! gone some way, and shaders/terrain.slang shades the ground with them: dents that hide their own floor, that the sun
//! throws shadows across, with loose ground along their edges. Without marks the ground costs what it did.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");

pub const Mark = struct {
    /// World metres of its middle.
    x: f32,
    z: f32,
    /// Of the stamp's length, radians from +x towards +z.
    turn: f32 = 0,
    /// Metres the stamp covers; a negative width mirrors it, as a left foot does a right one.
    long: f32,
    wide: f32,
    /// Metres down that black in the stamp stands for, and white up.
    depth: f32,
    stamp: u32 = 0,
};

/// Mirrors `Mark` in shaders/marks.slang.
pub const Row = extern struct { place: [4]f32, shape: [4]f32 };
/// Mirrors `Square` in shaders/marks.slang.
pub const Square = extern struct { corner: [2]f32, side: f32, pad: f32 = 0 };

const texels = 2048;
/// Metres a side.
const sides = [2]f32{ 16, 64 };
/// The squares move with the eye by this part of their side at a time.
const step = 1.0 / 32.0;

pub const Marks = struct {
    count: u32,
    /// How many times as light as what lies there the loose ground is.
    lighter: f32,
    /// rg16_float, a layer per square: metres over the ground, and how much of it lies loose.
    squares: gpu.Texture,
    rows: gpu.Buffer,
    pictures: gpu.Texture,
    uniforms: [2]gpu.Buffer,
    groups: [2]gpu.BindGroup,
    pipeline: gpu.RenderPipeline,
    corners: [2][2]f32 = @splat(@splat(std.math.inf(f32))),

    /// `stamps` are pictures `side` texels square, RGBA, one after the other: in red the height, 128 level with the ground,
    /// and in green how much lies loose. Their length runs along x. Each must be level and bare at its edges.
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
                // Halved in place: each texel of the next level only reads texels at or after its own index.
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

    /// Draws the squares the eye has left the middle of; what `GroundUniform.marks` takes when any was, else null.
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
