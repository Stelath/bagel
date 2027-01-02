const std = @import("std");
const gpu = @import("../gpu.zig");
const Stage = @import("stage.zig").Stage;
const Solids = @import("solids.zig").Solids;
const Lighting = @import("lighting.zig").Lighting;
const rooms = @import("rooms.zig");
const sky = @import("sky.zig");

const slots = 2;
const most = 160 * 90 * slots;
const ways = 64;
const words = 14;

fn tileOf(scene: [2]u32, least: u32) u32 {
    return @max(least, std.math.divCeil(u32, scene[0], 160) catch unreachable, std.math.divCeil(u32, scene[1], 90) catch unreachable);
}

pub const Lookouts = struct {
    places: gpu.Buffer,
    ways: gpu.Buffer,
    claims: gpu.Buffer,
    looks: gpu.Buffer,
    pipelines: struct { keep: gpu.ComputePipeline, place: gpu.ComputePipeline, look: gpu.ComputePipeline, share: gpu.ComputePipeline, show: gpu.RenderPipeline },
    groups: ?struct { keep: gpu.BindGroup, place: gpu.BindGroup, look: gpu.BindGroup, share: gpu.BindGroup, show: gpu.BindGroup } = null,

    const place_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .storage, .storage, .texture, .storage, .storage, .storage };
    const look_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture } ++ rooms.Rooms.bindings ++ [_]gpu.Binding{ .storage, .storage, .storage } ++ sky.bindings;
    const share_bindings = [_]gpu.Binding{.uniform} ++ rooms.Rooms.bindings ++ [_]gpu.Binding{ .storage, .storage, .uniform, .storage };
    pub const bindings = [_]gpu.Binding{.storage};

    pub fn init(d: *gpu.Device) !Lookouts {
        const storage: gpu.BufferUsage = .{ .storage = true };
        const place = try d.createShaderModule(@embedFile("shaders/lookouts_place"));
        const picture = try d.createShaderModule(@embedFile("shaders/lookouts_show"));
        const claims = try d.createBuffer(.{ .size = most * 4, .usage = .{ .storage = true, .copy_dst = true } });
        d.writeBuffer(claims, 0, &std.mem.zeroes([most * 4]u8));
        return .{
            .claims = claims,
            .places = try d.createBuffer(.{ .size = 2 * most * 32, .usage = storage }),
            .ways = try d.createBuffer(.{ .size = 2 * most * ways * 8, .usage = storage }),
            .looks = try d.createBuffer(.{ .size = most * words * 16, .usage = storage }),
            .pipelines = .{
                .keep = try d.createComputePipeline(.{ .module = place, .entry = "cs_keep", .workgroup_size = 64, .bindings = place_bindings[0..5] }),
                .place = try d.createComputePipeline(.{ .module = place, .entry = "cs_place", .workgroup_size = 64, .bindings = &place_bindings }),
                .look = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/lookouts_look")), .entry = "cs_look", .workgroup_size = 64, .bindings = &look_bindings }),
                .share = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/lookouts")), .entry = "cs_share", .workgroup_size = 64, .bindings = &share_bindings }),
                .show = try d.createRenderPipeline(.{ .module = picture, .vertex_entry = "vs_show", .fragment_entry = "fs_show", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &.{ .uniform, .storage } }),
            },
        };
    }

    pub fn resources(self: *const Lookouts) [bindings.len]gpu.Resource {
        return .{.{ .buffer = self.looks }};
    }

    pub fn bind(self: *Lookouts, s: *const Stage, solids: *const Solids, light: Lighting, near: *const rooms.Rooms, grid: gpu.Buffer) !void {
        const d = s.device;
        const st = solids.stream.?;
        const t = solids.targets.?;
        const p = &self.pipelines;
        const gi: gpu.Resource = .{ .buffer = light.bounced.uniform };
        const own = [_]gpu.Resource{ .{ .buffer = self.places }, .{ .buffer = self.ways }, .{ .buffer = self.looks } };
        const place = [_]gpu.Resource{ gi, .{ .buffer = s.uniform }, .{ .texture = t.depth }, own[0], .{ .buffer = self.claims }, .{ .texture = t.ids }, .{ .buffer = st.draws }, .{ .buffer = st.clusters }, .{ .buffer = st.materials } };
        self.groups = .{
            .keep = try d.createBindGroup(p.keep, place[0..5]),
            .place = try d.createBindGroup(p.place, &place),
            .look = try d.createBindGroup(p.look, &([_]gpu.Resource{ gi, .{ .buffer = s.uniform }, .{ .texture = t.depth }, .{ .texture = t.scene } } ++ near.resources() ++ [_]gpu.Resource{ .{ .buffer = grid }, own[0], own[1] } ++ light.sky.resources())),
            .share = try d.createBindGroup(p.share, &([_]gpu.Resource{gi} ++ near.resources() ++ [_]gpu.Resource{ own[0], own[1], .{ .buffer = s.uniform }, own[2] })),
            .show = try d.createBindGroup(p.show, &.{ gi, own[2] }),
        };
    }

    pub fn draw(self: *const Lookouts, s: *const Stage, tile: u32) void {
        const scene = s.size;
        const side = tileOf(scene, tile);
        const count = (std.math.divCeil(u32, scene[0], side) catch unreachable) * (std.math.divCeil(u32, scene[1], side) catch unreachable);
        const g = &self.groups.?;
        const p = &self.pipelines;
        const all = slots * count;
        inline for (.{ "lookouts keep", "lookouts place", "lookouts look", "lookouts share" }, .{ p.keep, p.place, p.look, p.share }, .{ g.keep, g.place, g.look, g.share }, .{ all, count, all * ways, all }) |name, pipeline, group, n| {
            var pass = s.frame.beginComputePass();
            s.passes.label(name);
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.dispatch(std.math.divCeil(u32, n, 64) catch unreachable);
            pass.end();
        }
    }

    pub fn show(self: *const Lookouts, pass: *gpu.RenderPass) void {
        pass.setPipeline(self.pipelines.show);
        pass.setBindGroup(self.groups.?.show);
        pass.draw(3, 1);
    }
};

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("rooms.slang", .{ .{ "LOOK_MAX", most }, .{ "LOOK_SLOTS", slots }, .{ "LOOK_WORDS", words } });
}
