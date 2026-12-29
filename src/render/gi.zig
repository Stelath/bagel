//! TRIAL (milestone 10), throwaway: indirect light. A camera-centred clipmap of extinction and scattered sunlight
//! built every frame from the instances' voxel forms (shaders/gibuild.slang), then a pass at 1 / `factor` of the
//! scene's resolution (shaders/gi.slang) that gives each texel its irradiance from a screen-space visibility bitmask,
//! cones through the clipmap, or both; shading reads it through shaders/sky.slang.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const sky_zig = @import("sky.zig");
const terrain_zig = @import("terrain.zig");

const levels = shared.gi_levels;
const cells = shared.gi_dims[0] * shared.gi_dims[1] * shared.gi_dims[2];
const list_entries = 1 << 20;
const splat_threads = 65536;

pub const Gi = struct {
    /// 0 off, 1 screen only, 2 voxels only, 3 both.
    mode: u32 = 0,
    cones: u32 = 6,
    ss_radius: f32 = 1.5,
    frame: u32 = 0,
    /// Trial: rebuild the clipmap only when a level's corner moves, or every 64 frames for the sun.
    cache: bool = false,
    built: [levels][4]f32 = @splat(@splat(std.math.nan(f32))),
    built_frame: u32 = 0,
    pass: gpu.RenderPipeline,
    list_pipeline: gpu.ComputePipeline,
    splat_pipeline: gpu.ComputePipeline,
    inject_pipeline: gpu.ComputePipeline,
    list: gpu.Buffer,
    accum: gpu.Buffer,
    grid: gpu.Buffer,
    dummy: gpu.Texture,

    const build_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .uniform, .texture };
    const pass_bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .storage, .storage, .storage, .storage, .uniform, .texture };

    pub fn init(d: *gpu.Device) !Gi {
        const build = try d.createShaderModule(@embedFile("shaders/gibuild"));
        const zero = try std.heap.page_allocator.alloc(u8, levels * cells * 16);
        defer std.heap.page_allocator.free(zero);
        @memset(zero, 0);
        const storage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true };
        const self: Gi = .{
            .pass = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/gi")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .bindings = &(pass_bindings ++ sky_zig.bindings),
            }),
            .list_pipeline = try d.createComputePipeline(.{ .module = build, .entry = "cs_list", .workgroup_size = 64, .bindings = &(build_bindings ++ sky_zig.bindings) }),
            .splat_pipeline = try d.createComputePipeline(.{ .module = build, .entry = "cs_splat", .workgroup_size = 64, .bindings = &(build_bindings ++ sky_zig.bindings) }),
            .inject_pipeline = try d.createComputePipeline(.{ .module = build, .entry = "cs_inject", .workgroup_size = 64, .bindings = &(build_bindings ++ sky_zig.bindings) }),
            .list = try d.createBuffer(.{ .size = 4 * (1 + list_entries), .usage = storage }),
            .accum = try d.createBuffer(.{ .size = levels * cells * 16, .usage = storage }),
            .grid = try d.createBuffer(.{ .size = levels * cells * 16, .usage = storage }),
            .dummy = try d.createTexture(.{ .width = 1, .height = 1, .format = .rgba16_float, .usage = .{ .sampled = true, .copy_dst = true } }),
        };
        d.writeBuffer(self.list, 0, zero[0..4]);
        d.writeBuffer(self.accum, 0, zero);
        d.writeBuffer(self.grid, 0, zero);
        d.writeTexture(self.dummy, 0, 0, zero[0..8]);
        return self;
    }

    /// Everything the passes read, from the renderer.
    pub const Inputs = struct {
        view_buffer: gpu.Buffer,
        instances: gpu.Buffer,
        instance_meshes: gpu.Buffer,
        meshes: gpu.Buffer,
        voxels: gpu.Buffer,
        draws: gpu.Buffer,
        clusters: gpu.Buffer,
        materials: gpu.Buffer,
        instance_count: u32,
        depth: gpu.Texture,
        ids: gpu.Texture,
        history: ?gpu.Texture,
        history_size: [2]u32,
        last: ?math.Mat4,
        terrain_uniform: gpu.Buffer,
        heights: gpu.Texture,
        eye: math.Vec3,
        scene: [2]u32,
    };

    /// Writes the uniform shading reads (mode 0 too), and with a mode draws the clipmap and the gi texture.
    pub fn run(self: *Gi, d: *gpu.Device, frame: *gpu.Frame, sky: *const sky_zig.Sky, in: ?Inputs, labels: anytype) !void {
        const factor = sky_zig.trial_gi_factor;
        var u = std.mem.zeroes(shared.Gi);
        u.mode = if (in == null) 0 else self.mode;
        u.factor = factor;
        u.cones = self.cones;
        u.ss_radius = self.ss_radius;
        u.frame = self.frame;
        u.gi_size = .{ @floatFromInt(sky.gi_size[0]), @floatFromInt(sky.gi_size[1]) };
        self.frame +%= 1;
        const i = in orelse {
            d.writeBuffer(sky.gi_uniform, 0, std.mem.asBytes(&u));
            return;
        };
        if (self.mode == 0) {
            d.writeBuffer(sky.gi_uniform, 0, std.mem.asBytes(&u));
            return;
        }
        u.scene_size = .{ @floatFromInt(i.scene[0]), @floatFromInt(i.scene[1]) };
        u.history_size = .{ @floatFromInt(i.history_size[0]), @floatFromInt(i.history_size[1]) };
        u.history_valid = @intFromBool(i.history != null and i.last != null);
        u.last_view_proj = @bitCast(i.last orelse math.Mat4{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } });
        for (&u.level, 0..) |*l, k| {
            const cell: f32 = @floatFromInt(@as(u32, 1) << @intCast(k));
            const dims: [3]f32 = .{ shared.gi_dims[0], shared.gi_dims[1], shared.gi_dims[2] };
            const base: [3]f32 = .{ i.eye[0] - dims[0] / 2 * cell, i.eye[1] - dims[1] * 0.375 * cell, i.eye[2] - dims[2] / 2 * cell };
            l.* = .{ @floor(base[0] / cell) * cell, @floor(base[1] / cell) * cell, @floor(base[2] / cell) * cell, cell };
        }
        d.writeBuffer(sky.gi_uniform, 0, std.mem.asBytes(&u));
        const sky_res = sky.resources();
        const moved = !std.meta.eql(self.built, u.level) or self.frame -% self.built_frame > 64;
        if (self.mode & 2 != 0 and (!self.cache or moved)) {
            self.built = u.level;
            self.built_frame = self.frame;
            const res = [_]gpu.Resource{
                .{ .buffer = i.view_buffer }, .{ .buffer = sky.gi_uniform }, .{ .buffer = i.instances }, .{ .buffer = i.instance_meshes }, .{ .buffer = i.meshes },
                .{ .buffer = i.voxels },      .{ .buffer = self.list },      .{ .buffer = self.accum },   .{ .buffer = self.grid },
                .{ .buffer = i.terrain_uniform }, .{ .texture = i.heights },
            } ++ sky_res;
            const steps = .{
                .{ self.list_pipeline, std.math.divCeil(u32, @max(i.instance_count, 1), 64) catch unreachable, "gi list" },
                .{ self.splat_pipeline, splat_threads / 64, "gi splat" },
                .{ self.inject_pipeline, levels * cells / 64, "gi inject" },
            };
            inline for (steps) |st| {
                var c = frame.beginComputePass();
                labels.label(st[2]);
                c.setPipeline(st[0]);
                c.setBindGroup(try d.createBindGroup(st[0], &res));
                c.dispatch(st[1]);
                c.end();
            }
        }
        var own_sky = sky_res;
        own_sky[own_sky.len - 1] = .{ .texture = self.dummy };
        const group = try d.createBindGroup(self.pass, &([_]gpu.Resource{
            .{ .buffer = i.view_buffer }, .{ .texture = i.depth },     .{ .texture = i.ids },           .{ .texture = i.history orelse self.dummy },
            .{ .buffer = i.draws },       .{ .buffer = i.clusters },   .{ .buffer = i.materials },      .{ .buffer = self.grid },
            .{ .buffer = i.terrain_uniform }, .{ .texture = i.heights },
        } ++ own_sky));
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = sky.gi_texture } });
        labels.label("gi pass");
        pass.setPipeline(self.pass);
        pass.setBindGroup(group);
        pass.draw(3, 1);
        pass.end();
    }
};
