//! The light inside a thick cloud near by, of droplets, powder snow or dust (shaders/volume.slang): what is thrown once and what is
//! bent a little come from the depth between a place and the sun, which each cloud finds in its own cells, and what has been
//! thrown many times from a grid here. The cloud's owner says each frame what every cell of it sends out, or what light falls in
//! from where the cloud ends, so that its borders may have any colour; rounds of shaders/volumeround.slang hand it on from cell to
//! cell, beginning with what the last frame left.

const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");
const shared = @import("shared.zig");
const flow = @import("flow.zig");

/// Mirrors `VolumeRound` in shaders/volume.slang.
const Round = extern struct { size: [4]u32, moved: [4]f32, lost: [4]f32 };

pub const Grid = struct {
    size: [3]u32,
    /// For its owner to fill: rgb the light a cell sends out a metre, a what it takes a metre of light that goes every way
    /// (`VOLUME_EVEN` times how thick it is); a 0 where there is no cloud, and rgb four times the light that falls on a face from there.
    cells: gpu.Texture,
    /// What comes of it, for `volumeMany`.
    many: gpu.Texture,
    between: gpu.Texture,
    /// Of the first round, whose cells were elsewhere, of the other half's, and of the first half's from then on.
    uniforms: [3]gpu.Buffer,
    pipeline: gpu.ComputePipeline,
    groups: [3]gpu.BindGroup,

    pub fn init(d: *gpu.Device, size: [3]u32, clamped: gpu.Sampler) !Grid {
        var self: Grid = undefined;
        self.size = size;
        for ([_]*gpu.Texture{ &self.cells, &self.many, &self.between }) |t| t.* = try flow.volume(d, size);
        for (&self.uniforms) |*u| u.* = try d.createBuffer(.{ .size = @sizeOf(Round), .usage = .{ .uniform = true, .copy_dst = true } });
        self.pipeline = try flow.compute(d, @embedFile("shaders/volumeround"), &.{ .uniform, .texture, .texture, .sampler, .image }, &.{});
        for (&self.groups, self.uniforms, [_]gpu.Texture{ self.many, self.between, self.many }, [_]gpu.Texture{ self.between, self.many, self.between }) |*g, uniform, from, to|
            g.* = try d.createBindGroup(self.pipeline, &.{ .{ .buffer = uniform }, .{ .texture = self.cells }, .{ .texture = from }, .{ .sampler = clamped }, .{ .texture = to } });
        return self;
    }

    pub fn deinit(self: *Grid, d: *gpu.Device) void {
        for ([_]gpu.Texture{ self.cells, self.many, self.between }) |t| d.destroyTexture(t);
        for (self.uniforms) |u| d.destroyBuffer(u);
    }

    /// `pairs` times a round of each half of the cells, once `cells` are filled. `cell` in metres; `moved` how many of them its box has gone since the
    /// last frame, null to begin afresh; `kept` the share of light that a grain keeps to itself.
    pub fn spread(self: *const Grid, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, cell: f32, moved: ?[3]f32, kept: [3]f32, pairs: u32) void {
        for (self.uniforms, 0..) |u, i| {
            const by: [3]f32 = if (i == 0) moved orelse @splat(0) else @splat(0);
            d.writeBuffer(u, 0, std.mem.asBytes(&Round{ .size = self.size ++ .{@intFromBool(i == 0 and moved == null)}, .moved = by ++ .{cell}, .lost = kept ++ .{@as(f32, @floatFromInt(i % 2))} }));
        }
        for (0..2 * pairs) |k| flow.run(frame, r, "volume light", self.pipeline, self.groups[if (k == 0) 0 else 1 + (k + 1) % 2], (self.size[0] * self.size[1] * self.size[2] + 63) / 64);
    }
};
