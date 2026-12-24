//! What hardware rays meet: every baked mesh once, at one level of detail, and an instance of it wherever one stands.
//! Made for light indoors (gi.zig) where the device can trace rays, from the geometry stream's own vertices.
//!
//! shortcut: plain meshes, streamed instances, terrain, grass and the wind's sway are not in it; add them when rays light the
//! outdoors too.

const std = @import("std");
const gpu = @import("../gpu.zig");
const baked = @import("baked");
const shared = @import("shared.zig");
const render = @import("renderer.zig");

/// The most a mesh's shape may be off, in its own units: finer than the light's texels, and a fraction of the triangles.
const detail = 0.002;

pub const Rays = struct {
    /// The stream's buffer this was made for.
    of: gpu.Buffer,
    scene: gpu.RayScene,
    /// Three vertices of the stream's a triangle.
    indices: gpu.Buffer,
    /// One of the stream's materials a triangle.
    materials: gpu.Buffer,
    /// Each mesh's first triangle, and its first of those with holes.
    meshes: gpu.Buffer,
    placed: std.ArrayList(gpu.RayInstance) = .empty,

    pub const bindings = [_]gpu.Binding{ .rays, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .texture, .sampler, .storage, .storage };
    /// Of one gathered texel's `Held` in shaders/gi.slang.
    pub const held_size = 32;

    pub fn init(r: *render.Renderer, allocator: std.mem.Allocator) !Rays {
        const d = r.device;
        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(allocator);
        var materials: std.ArrayList(u32) = .empty;
        defer materials.deinit(allocator);
        const starts = try allocator.alloc([2]u32, @max(1, r.baked.items.len));
        defer allocator.free(starts);
        const meshes = try allocator.alloc(gpu.RayMesh, r.baked.items.len);
        defer allocator.free(meshes);
        var total: u32 = 0;
        for (r.baked.items) |m| total += @intCast(m.vertices.len);
        var vertex: u32 = 0;
        var material: u32 = 0;
        for (r.baked.items, starts[0..r.baked.items.len], meshes) |m, *start, *mesh| {
            for (start, [2]bool{ false, true }) |*s, holes| {
                s.* = @intCast(materials.items.len);
                for (m.clusters) |c| {
                    if (!drawn(c, detail) or (m.materials[c.material()].alpha_cutoff > 0) != holes) continue;
                    for (m.indices[c.index_offset..][0 .. 3 * c.triangleCount()]) |i| try indices.append(allocator, i + vertex);
                    try materials.appendNTimes(allocator, c.material() + material, c.triangleCount());
                }
            }
            const end: u32 = @intCast(materials.items.len);
            mesh.* = .{
                .vertices = r.stream.?.vertices,
                .vertex_stride = @sizeOf(shared.FoliageVertex),
                .first_vertex = 0,
                .vertex_count = @max(1, total),
                .indices = undefined,
                .first_index = 3 * start[0],
                .opaque_indices = 3 * (start[1] - start[0]),
                .masked_indices = 3 * (end - start[1]),
            };
            vertex += @intCast(m.vertices.len);
            material += @intCast(m.materials.len);
        }
        if (materials.items.len == 0) {
            try indices.appendNTimes(allocator, 0, 3);
            try materials.append(allocator, 0);
        }
        const usage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true, .rays = true };
        const on_gpu = try d.createBuffer(.{ .size = indices.items.len * 4, .usage = usage });
        d.writeBuffer(on_gpu, 0, std.mem.sliceAsBytes(indices.items));
        for (meshes) |*m| m.indices = on_gpu;
        const materials_gpu = try d.createBuffer(.{ .size = materials.items.len * 4, .usage = usage });
        d.writeBuffer(materials_gpu, 0, std.mem.sliceAsBytes(materials.items));
        const starts_gpu = try d.createBuffer(.{ .size = starts.len * 8, .usage = usage });
        d.writeBuffer(starts_gpu, 0, std.mem.sliceAsBytes(starts));
        return .{
            .of = r.stream.?.instances,
            .scene = try d.createRayScene(meshes, @intCast(@max(1, r.baked_instances.items.len))),
            .indices = on_gpu,
            .materials = materials_gpu,
            .meshes = starts_gpu,
        };
    }

    /// Of shaders/gi.slang's RAYS, in order.
    pub fn resources(self: *const Rays, st: *const render.Renderer.Stream, sampler: gpu.Sampler, held: gpu.Buffer) [bindings.len]gpu.Resource {
        const c = st.arrays[0];
        return .{
            .{ .rays = self.scene }, .{ .buffer = self.indices }, .{ .buffer = self.materials }, .{ .buffer = self.meshes }, .{ .buffer = st.vertices },
            .{ .texture = c[0] },    .{ .texture = c[1] },        .{ .texture = c[2] },          .{ .texture = c[3] },       .{ .sampler = sampler },
            .{ .buffer = held },     .{ .buffer = held },
        };
    }

    /// Places every instance as it stands now.
    pub fn place(self: *Rays, allocator: std.mem.Allocator, r: *const render.Renderer, frame: *gpu.Frame) !void {
        self.placed.clearRetainingCapacity();
        for (r.baked_instances.items, r.instance_meshes.items) |i, mesh| {
            if (i.scale == 0 or mesh >= r.baked.items.len) continue;
            try self.placed.append(allocator, .{ .transform = rows(i), .mesh = mesh, .id = mesh });
        }
        frame.buildRayScene(self.scene, self.placed.items);
    }

    pub fn deinit(self: *Rays, allocator: std.mem.Allocator) void {
        self.placed.deinit(allocator);
    }
};

/// Whether `c` is part of its mesh at an error of `most`: every point of the surface is in exactly one such cluster.
fn drawn(c: baked.Cluster, most: f32) bool {
    return c.self_error <= most and c.parent_error > most;
}

/// The three rows of a rotation, scale and place.
fn rows(i: shared.Instance) [12]f32 {
    const x, const y, const z, const w = i.rotation;
    const s = i.scale;
    return .{
        s * (1 - 2 * (y * y + z * z)), s * 2 * (x * y - z * w),       s * 2 * (x * z + y * w),       i.position[0],
        s * 2 * (x * y + z * w),       s * (1 - 2 * (x * x + z * z)), s * 2 * (y * z - x * w),       i.position[1],
        s * 2 * (x * z - y * w),       s * 2 * (y * z + x * w),       s * (1 - 2 * (x * x + y * y)), i.position[2],
    };
}

test "an instance's rows" {
    // A quarter turn about y takes +x to -z.
    const h = @sqrt(0.5);
    const m = rows(.{ .position = .{ 1, 2, 3 }, .scale = 2, .rotation = .{ 0, h, 0, h } });
    const want = [12]f32{ 0, 0, 2, 1, 0, 2, 0, 2, -2, 0, 0, 3 };
    for (m, want) |a, b| try std.testing.expectApproxEqAbs(b, a, 1e-6);
}
