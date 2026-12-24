//! Lookouts, part of the light indoors (rooms.zig): the faces of the cells know a wall's light, not a door frame's or a
//! sleeve's. A lookout stands on what one pixel of each tile of the picture shows, looks all ways through the cells, and
//! keeps what it found from frame to frame (shaders/lookouts.slang); the gather takes each pixel's light from those about
//! it, for the pixel's own facing, and the shading turns that by the normal map. What none of them knows the faces do.

const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");
const rooms = @import("rooms.zig");
const sky = @import("sky.zig");

/// Mirrored by shaders/rooms.slang, and `tile` by shaders/shared.slang.
const most = 160 * 90;
const ways = 64;
const words = 10;

fn tile(scene: [2]u32) u32 {
    return @max(16, std.math.divCeil(u32, scene[0], 160) catch unreachable, std.math.divCeil(u32, scene[1], 90) catch unreachable);
}

pub const Lookouts = struct {
    /// This frame's and the last one's, by turns, as is `ways`.
    places: gpu.Buffer,
    ways: gpu.Buffer,
    /// What the gather reads.
    looks: gpu.Buffer,
    pipelines: struct { place: gpu.ComputePipeline, look: gpu.ComputePipeline, share: gpu.ComputePipeline, show: gpu.RenderPipeline },
    groups: ?struct { place: gpu.BindGroup, look: gpu.BindGroup, share: gpu.BindGroup, show: gpu.BindGroup } = null,

    const place_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture, .storage, .storage, .storage, .storage };
    const look_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture } ++ rooms.Rooms.bindings ++ [_]gpu.Binding{ .storage, .storage, .storage } ++ sky.own_bindings;
    const share_bindings = [_]gpu.Binding{.uniform} ++ rooms.Rooms.bindings ++ [_]gpu.Binding{ .storage, .storage, .uniform, .storage };
    /// What the gather takes, after its own and the cells'.
    pub const bindings = [_]gpu.Binding{.storage};

    pub fn init(d: *gpu.Device) !Lookouts {
        const storage: gpu.BufferUsage = .{ .storage = true };
        const picture = try d.createShaderModule(@embedFile("shaders/lookouts_show"));
        return .{
            .places = try d.createBuffer(.{ .size = 2 * most * 32, .usage = storage }),
            .ways = try d.createBuffer(.{ .size = 2 * most * ways * 8, .usage = storage }),
            .looks = try d.createBuffer(.{ .size = most * words * 16, .usage = storage }),
            .pipelines = .{
                .place = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/lookouts_place")), .entry = "cs_place", .workgroup_size = 64, .bindings = &place_bindings }),
                .look = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/lookouts_look")), .entry = "cs_look", .workgroup_size = 64, .bindings = &look_bindings }),
                .share = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/lookouts")), .entry = "cs_share", .workgroup_size = 64, .bindings = &share_bindings }),
                .show = try d.createRenderPipeline(.{ .module = picture, .vertex_entry = "vs_show", .fragment_entry = "fs_show", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &.{ .uniform, .storage } }),
            },
        };
    }

    /// For `bindings`.
    pub fn resources(self: *const Lookouts) [bindings.len]gpu.Resource {
        return .{.{ .buffer = self.looks }};
    }

    /// Makes the groups, again when what they hold is new.
    pub fn bind(self: *Lookouts, r: *render.Renderer, near: *const rooms.Rooms, grid: gpu.Buffer) !void {
        const d = r.device;
        const st = r.stream.?;
        const t = r.targets.?;
        const p = &self.pipelines;
        const gi: gpu.Resource = .{ .buffer = r.sky.gi.uniform };
        const own = [_]gpu.Resource{ .{ .buffer = self.places }, .{ .buffer = self.ways }, .{ .buffer = self.looks } };
        self.groups = .{
            .place = try d.createBindGroup(p.place, &.{ gi, .{ .buffer = r.view_buffer }, .{ .texture = t.depth }, .{ .texture = t.ids }, own[0], .{ .buffer = st.draws }, .{ .buffer = st.clusters }, .{ .buffer = st.materials } }),
            .look = try d.createBindGroup(p.look, &([_]gpu.Resource{ gi, .{ .buffer = r.view_buffer }, .{ .texture = t.depth }, .{ .texture = t.scene } } ++ near.resources() ++ [_]gpu.Resource{ .{ .buffer = grid }, own[0], own[1] } ++ r.sky.resources()[0..sky.own_bindings.len].*)),
            .share = try d.createBindGroup(p.share, &([_]gpu.Resource{gi} ++ near.resources() ++ [_]gpu.Resource{ own[0], own[1], .{ .buffer = r.view_buffer }, own[2] })),
            .show = try d.createBindGroup(p.show, &.{ gi, own[2] }),
        };
    }

    /// Finds the frame's light, once the cells have theirs and the indirect light's uniform is written.
    pub fn draw(self: *const Lookouts, r: *render.Renderer, frame: *gpu.Frame, scene: [2]u32) void {
        const side = tile(scene);
        const count = (std.math.divCeil(u32, scene[0], side) catch unreachable) * (std.math.divCeil(u32, scene[1], side) catch unreachable);
        const g = &self.groups.?;
        const p = &self.pipelines;
        inline for (.{ "lookouts place", "lookouts look", "lookouts share" }, .{ p.place, p.look, p.share }, .{ g.place, g.look, g.share }, .{ count, count * ways, count }) |name, pipeline, group, n| {
            var pass = frame.beginComputePass();
            r.label(name);
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.dispatch(std.math.divCeil(u32, n, 64) catch unreachable);
            pass.end();
        }
    }

    /// Lays what the shading reads of them beside the gathered light.
    pub fn show(self: *const Lookouts, pass: *gpu.RenderPass) void {
        pass.setPipeline(self.pipelines.show);
        pass.setBindGroup(self.groups.?.show);
        pass.draw(3, 1);
    }
};
