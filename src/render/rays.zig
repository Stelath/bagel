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
const detail = 0.001;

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
    /// Which texels share their rays: `linked` for each of `link_sides`, one after another.
    links: gpu.Buffer,
    /// As the ray scene has them, and as they stand this frame.
    placed: std.ArrayList(gpu.RayInstance) = .empty,
    placing: std.ArrayList(gpu.RayInstance) = .empty,
    built: bool = false,

    pub const bindings = [_]gpu.Binding{ .rays, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .texture, .sampler, .storage, .storage } ++ @as([8]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{ .storage, .storage, .storage, .storage, .storage };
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
        var links: std.ArrayList(u32) = .empty;
        defer links.deinit(allocator);
        for (link_sides, 0..) |side, i| {
            const square = try linked(allocator, side, i);
            defer allocator.free(square);
            try links.appendSlice(allocator, square);
        }
        const links_gpu = try d.createBuffer(.{ .size = links.items.len * 4, .usage = usage });
        d.writeBuffer(links_gpu, 0, std.mem.sliceAsBytes(links.items));
        return .{
            .of = r.stream.?.instances,
            .scene = try d.createRayScene(meshes, @intCast(@max(1, r.baked_instances.items.len))),
            .indices = on_gpu,
            .materials = materials_gpu,
            .meshes = starts_gpu,
            .links = links_gpu,
        };
    }

    /// Of shaders/gi.slang's RAYS, in order.
    pub fn resources(self: *const Rays, st: *const render.Renderer.Stream, sampler: gpu.Sampler, held: gpu.Buffer, given: gpu.Buffer) [bindings.len]gpu.Resource {
        const c = st.arrays[0];
        const b = st.arrays[1];
        const m = st.arrays[2];
        return .{
            .{ .rays = self.scene },     .{ .buffer = self.indices }, .{ .buffer = self.materials }, .{ .buffer = self.meshes }, .{ .buffer = st.vertices },
            .{ .texture = c[0] },        .{ .texture = c[1] },        .{ .texture = c[2] },          .{ .texture = c[3] },       .{ .sampler = sampler },
            .{ .buffer = st.instances }, .{ .buffer = st.indices },   .{ .texture = b[0] },          .{ .texture = b[1] },       .{ .texture = b[2] },
            .{ .texture = b[3] },        .{ .texture = m[0] },        .{ .texture = m[1] },          .{ .texture = m[2] },       .{ .texture = m[3] },
            .{ .buffer = held },         .{ .buffer = held },         .{ .buffer = self.links },     .{ .buffer = given },       .{ .buffer = given },
        };
    }

    /// Places every instance as it stands now.
    pub fn place(self: *Rays, allocator: std.mem.Allocator, r: *const render.Renderer, frame: *gpu.Frame) !void {
        self.placing.clearRetainingCapacity();
        for (r.baked_instances.items, r.instance_meshes.items) |i, entry| {
            const mesh = entry & ~shared.moves;
            if (i.scale == 0 or mesh >= r.baked.items.len) continue;
            try self.placing.append(allocator, .{ .transform = rows(i), .mesh = mesh, .id = mesh });
        }
        // Built again only when something moved: it takes 1.5 ms of an RTX 5060 for a house and its garden.
        const same = self.placed.items.len == self.placing.items.len and for (self.placed.items, self.placing.items) |a, b| {
            if (!std.meta.eql(a, b)) break false;
        } else true;
        if (same and self.built) return;
        std.mem.swap(std.ArrayList(gpu.RayInstance), &self.placed, &self.placing);
        self.built = true;
        frame.buildRayScene(self.scene, self.placed.items);
    }

    pub fn deinit(self: *Rays, allocator: std.mem.Allocator) void {
        self.placed.deinit(allocator);
        self.placing.deinit(allocator);
    }
};

/// Mirrored by `partner` in shaders/gi.slang. All different, so that their repeats never fall together.
const link_sides = [_]u32{ 254, 230, 210 };
/// How far apart the texels of a link are along each axis, a standard deviation.
const link_spread = 10.6;

/// A square of links in pairs, each texel's steps to the other of its pair, x in the low half: neighbours at first, which
/// shuffling two by two, over and over, takes apart (section 3 of "ReSTIR PT Enhanced", Lin et al. 2026).
fn linked(allocator: std.mem.Allocator, side: u32, seed: u64) ![]u32 {
    var random: std.Random.DefaultPrng = .init(seed);
    const pairs = try allocator.alloc(u32, side * side);
    defer allocator.free(pairs);
    for (pairs, 0..) |*p, i| p.* = @intCast(i / 2);
    for (0..@intFromFloat(link_spread * link_spread / 2.0)) |round| {
        const off = round & 1;
        for (0..side / 2) |y| for (0..side / 2) |x| {
            const x0 = 2 * x + off;
            const y0 = 2 * y + off;
            var four: [4]u32 = undefined;
            for (&four, 0..) |*f, k| f.* = pairs[(y0 + (k >> 1)) % side * side + (x0 + (k & 1)) % side];
            random.random().shuffle(u32, &four);
            for (four, 0..) |f, k| pairs[(y0 + (k >> 1)) % side * side + (x0 + (k & 1)) % side] = f;
        };
    }
    const first = try allocator.alloc(?u32, side * side / 2);
    defer allocator.free(first);
    @memset(first, null);
    const links = try allocator.alloc(u32, side * side);
    for (pairs, 0..) |pair, i| {
        const j = first[pair] orelse {
            first[pair] = @intCast(i);
            continue;
        };
        const x = across(j % side, @intCast(i % side), side);
        const y = across(j / side, @intCast(i / side), side);
        links[j] = packed16(x, y);
        links[i] = packed16(-x, -y);
    }
    return links;
}

/// The short way from `a` to `b` on a ring of `side`.
fn across(a: u32, b: u32, side: u32) i32 {
    const s: i32 = @intCast(side);
    return @mod(@as(i32, @intCast(b)) - @as(i32, @intCast(a)) + @divExact(s, 2), s) - @divExact(s, 2);
}

fn packed16(x: i32, y: i32) u32 {
    return @as(u32, @as(u16, @bitCast(@as(i16, @intCast(x))))) | @as(u32, @as(u16, @bitCast(@as(i16, @intCast(y))))) << 16;
}

test "every link leads back, about as far as it should" {
    const side = 210;
    const links = try linked(std.testing.allocator, side, 1);
    defer std.testing.allocator.free(links);
    var square: f64 = 0;
    for (links, 0..) |link, i| {
        const x: i32 = @as(i16, @bitCast(@as(u16, @truncate(link))));
        const y: i32 = @as(i16, @bitCast(@as(u16, @intCast(link >> 16))));
        const j: usize = @intCast(@mod(@as(i32, @intCast(i / side)) + y, side) * side + @mod(@as(i32, @intCast(i % side)) + x, side));
        try std.testing.expect(j != i and links[j] == packed16(-x, -y));
        square += @floatFromInt(x * x + y * y);
    }
    try std.testing.expectApproxEqRel(link_spread, @sqrt(square / (2.0 * @as(f64, @floatFromInt(links.len)))), 0.05);
}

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
