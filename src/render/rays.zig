//! What hardware rays meet: every baked mesh once, at one level of detail, and an instance of it wherever one stands, a
//! world's plants and stones as far as they matter, its terrain, and loose ground (pack.zig) as it was laid. Made for the indirect light (gi.zig) where the device
//! can trace rays, from the geometry stream's own vertices.
//!
//! shortcut: plain meshes, grass, water and the wind's sway are not in it; add what a scene's light is seen to miss.

const std = @import("std");
const gpu = @import("../gpu.zig");
const baked = @import("baked");
const shared = @import("shared.zig");
const math = @import("../math/math.zig");
const render = @import("renderer.zig");

/// The most a mesh's shape may be off, in its own units: finer than the light's texels, and a fraction of the triangles.
const detail = 0.001;
/// The same out of doors, as a share of the mesh's size: a tree's leaves need not be as fine as a cup. A room may be one mesh.
const detail_share = 0.001;
/// How far off rays find the light out of doors, metres; past it the clipmap does (gi.zig).
pub const reach = 160;
/// A streamed instance counts up to this many times its radius off, and `near` metres more.
const spans = 60;
const near = 10;
/// A plant of many parts is a single piece to rays from so far off, for a wood of them would be more places than the card takes.
const in_parts = 25;
/// Metres the eye goes between two gatherings of them.
const stride = 4;
/// The most of them.
const most_streamed = 1 << 17;
/// Quads along each side of the terrain's mesh, at most.
const terrain_quads = 1024;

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
    /// The renderer's own instances as the ray scene has them, and all it has.
    stood: std.ArrayList(shared.Instance) = .empty,
    placed: std.ArrayList(gpu.RayInstance) = .empty,
    built: bool = false,
    /// The world's, as last gathered, and from where.
    streamed: std.ArrayList(gpu.RayInstance) = .empty,
    gathered: ?struct { at: [3]i32, version: u32 } = null,
    /// The world's terrain and its loose ground, as many as there are, after the baked meshes.
    lands: u32,
    /// Where the parts of each baked mesh start among the ray scene's meshes, after those.
    parts: []const u32,

    /// Heights in rows along x.
    const Land = struct { corner: [2]f32, spacing: f32, size: [2]u32, heights: []const f32 };

    pub const bindings = [_]gpu.Binding{ .rays, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .texture, .sampler, .storage, .storage } ++ @as([8]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{ .storage, .storage, .storage, .storage, .storage, .storage };
    /// Of one gathered texel's `Held` in shaders/gi.slang.
    pub const held_size = 32;

    pub fn init(r: *render.Renderer, allocator: std.mem.Allocator) !Rays {
        const d = r.device;
        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(allocator);
        var materials: std.ArrayList(u32) = .empty;
        defer materials.deinit(allocator);
        var lands: [2]Land = undefined;
        var land_count: u32 = 0;
        if (r.terrain) |*t| {
            const g = t.selection.ground;
            lands[land_count] = .{ .corner = .{ g.origin, g.origin }, .spacing = g.spacing, .size = .{ @intCast(g.n), @intCast(g.n) }, .heights = g.h };
            land_count += 1;
        }
        // shortcut: as it was laid, so rays do not see its tracks, whose own shading does; follow it once a pile must light or shade another thing.
        if (r.pack) |*p| {
            lands[land_count] = .{ .corner = p.desc.corner, .spacing = p.desc.spacing, .size = p.desc.size, .heights = p.desc.heights };
            land_count += 1;
        }
        const parts = try allocator.alloc(u32, r.baked.items.len);
        errdefer allocator.free(parts);
        var count: u32 = @intCast(r.baked.items.len + land_count);
        for (parts, r.baked.items) |*first, m| {
            first.* = count;
            count += @intCast(m.parts.len);
        }
        const starts = try allocator.alloc([2]u32, count + 1);
        defer allocator.free(starts);
        const meshes = try allocator.alloc(gpu.RayMesh, count);
        defer allocator.free(meshes);
        var total: u32 = 0;
        for (r.baked.items) |m| total += @intCast(m.vertices.len);
        var vertex: u32 = 0;
        var material: u32 = 0;
        for (r.baked.items, r.places.items, parts, 0..) |m, places, first_part, n| {
            const most = r.gi.ray_detail orelse if (r.gi.rooms) detail else @max(detail, detail_share * m.bounds[3]);
            // The mesh's own, then each of its parts; a part's clusters follow the own indices and the parts' before it.
            var cluster: usize = 0;
            var first: usize = m.indices.len;
            for (m.parts) |p| first -= p.index_count;
            for (0..m.parts.len + 1) |k| {
                const own = k == 0;
                const clusters = if (own) m.clusters else m.part_clusters[cluster..][0..m.parts[k - 1].cluster_count];
                var widest: f32 = 1;
                if (!own) {
                    widest = 0;
                    for (m.places) |p| if (p.part == k - 1) {
                        widest = @max(widest, p.scale);
                    };
                    if (widest == 0) widest = 1;
                }
                const id = if (own) n else first_part + k - 1;
                for (&starts[id], [2]bool{ false, true }) |*s, holes| {
                    s.* = @intCast(materials.items.len);
                    for (clusters, 0..) |c, i| {
                        if (own and places.len > 0 and places[i].scale != 0) continue;
                        const of = m.materials[c.material()];
                        if (!drawn(c, most / (of.error_scale * widest)) or (of.alpha_cutoff > 0) != holes) continue;
                        for (m.indices[(if (own) 0 else first) + c.index_offset ..][0 .. 3 * c.triangleCount()]) |at| try indices.append(allocator, at + vertex);
                        try materials.appendNTimes(allocator, c.material() + material, c.triangleCount());
                    }
                }
                const start = starts[id];
                const end: u32 = @intCast(materials.items.len);
                meshes[id] = .{
                    .vertices = r.stream.?.vertices,
                    .vertex_stride = @sizeOf(shared.FoliageVertex),
                    .first_vertex = 0,
                    .vertex_count = @max(1, total),
                    .indices = undefined,
                    .first_index = 3 * start[0],
                    .opaque_indices = 3 * (start[1] - start[0]),
                    .masked_indices = 3 * (end - start[1]),
                    .moves = own and r.bends(@intCast(n)),
                };
                if (!own) {
                    cluster += m.parts[k - 1].cluster_count;
                    first += m.parts[k - 1].index_count;
                }
            }
            vertex += @intCast(m.vertices.len);
            material += @intCast(m.materials.len);
        }
        const usage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true, .rays = true };
        starts[starts.len - 1] = .{ 0, 0 };
        for (lands[0..land_count], r.baked.items.len..) |land, k| {
            const step = @max(1, std.math.divCeil(usize, @max(land.size[0], land.size[1]) - 1, terrain_quads) catch unreachable);
            const wide = (land.size[0] - 1) / step + 1;
            const deep = (land.size[1] - 1) / step + 1;
            const first: u32 = @intCast(materials.items.len);
            const points = try allocator.alloc([3]f32, wide * deep);
            defer allocator.free(points);
            for (points, 0..) |*p, i| {
                const x = i % wide * step;
                const z = i / wide * step;
                p.* = .{ land.corner[0] + @as(f32, @floatFromInt(x)) * land.spacing, land.heights[z * land.size[0] + x], land.corner[1] + @as(f32, @floatFromInt(z)) * land.spacing };
            }
            for (0..deep - 1) |z| for (0..wide - 1) |x| {
                const a: u32 = @intCast(z * wide + x);
                const s: u32 = @intCast(wide);
                // The diagonal the terrain is drawn with.
                for ([2][3]u32{ .{ a, a + s, a + s + 1 }, .{ a, a + s + 1, a + 1 } }) |tri| {
                    try indices.appendSlice(allocator, &tri);
                    const o: math.Vec3 = points[tri[0]];
                    try materials.append(allocator, packedWay(math.normalize(math.cross(@as(math.Vec3, points[tri[1]]) - o, @as(math.Vec3, points[tri[2]]) - o))));
                }
            };
            const corners = try d.createBuffer(.{ .size = points.len * 12, .usage = usage });
            d.writeBuffer(corners, 0, std.mem.sliceAsBytes(points));
            starts[k] = .{ first, std.math.maxInt(u32) };
            meshes[k] = .{ .vertices = corners, .vertex_stride = 12, .first_vertex = 0, .vertex_count = @intCast(points.len), .indices = undefined, .first_index = 3 * first, .opaque_indices = @intCast(6 * (wide - 1) * (deep - 1)), .masked_indices = 0 };
        }
        if (materials.items.len == 0) {
            try indices.appendNTimes(allocator, 0, 3);
            try materials.append(allocator, 0);
        }
        std.log.info("rays: {d} meshes, {d} triangles", .{ meshes.len, materials.items.len });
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
        var most_placed: usize = r.baked_instances.items.len + land_count;
        for (r.instance_meshes.items) |entry| if (entry & ~shared.moves < r.baked.items.len) {
            most_placed += r.baked.items[entry & ~shared.moves].places.len;
        };
        if (r.streamed) |*s| {
            var each: usize = 1;
            for (r.baked.items) |m| each = @max(each, 1 + m.places.len);
            most_placed += @min(s.capacity() * each, most_streamed);
        }
        return .{
            .of = r.stream.?.instances,
            .scene = try d.createRayScene(meshes, @intCast(@max(1, most_placed))),
            .parts = parts,
            .indices = on_gpu,
            .materials = materials_gpu,
            .meshes = starts_gpu,
            .links = links_gpu,
            .lands = land_count,
        };
    }

    /// Of shaders/gi.slang's RAYS, in order.
    pub fn resources(self: *const Rays, st: *const render.Renderer.Stream, sampler: gpu.Sampler, held: gpu.Buffer, given: gpu.Buffer, movers: gpu.Buffer) [bindings.len]gpu.Resource {
        const c = st.arrays[0];
        const b = st.arrays[1];
        const m = st.arrays[2];
        return .{
            .{ .rays = self.scene },     .{ .buffer = self.indices }, .{ .buffer = self.materials }, .{ .buffer = self.meshes }, .{ .buffer = st.vertices },
            .{ .texture = c[0] },        .{ .texture = c[1] },        .{ .texture = c[2] },          .{ .texture = c[3] },       .{ .sampler = sampler },
            .{ .buffer = st.instances }, .{ .buffer = st.indices },   .{ .texture = b[0] },          .{ .texture = b[1] },       .{ .texture = b[2] },
            .{ .texture = b[3] },        .{ .texture = m[0] },        .{ .texture = m[1] },          .{ .texture = m[2] },       .{ .texture = m[3] },
            .{ .buffer = held },         .{ .buffer = held },         .{ .buffer = self.links },     .{ .buffer = given },       .{ .buffer = given },
            .{ .buffer = movers },
        };
    }

    /// Places every instance as it stands now.
    pub fn place(self: *Rays, allocator: std.mem.Allocator, r: *const render.Renderer, frame: *gpu.Frame, eye: math.Vec3) !void {
        const fresh = try self.gather(allocator, r, eye);
        var bent = false;
        if (r.bender) |*b| for (r.baked_instances.items, r.instance_meshes.items) |i, entry| if (i.scale != 0) {
            if (b.of(entry & ~shared.moves)) |x| bent = bent or x.stirred;
        };
        // Built again only when something moved: it takes 1.5 ms of an RTX 5060 for a house and its garden.
        // shortcut: then every part of what stands still is placed anew too, 47,000 of them in 0.13 ms of an RTX 5080 and 0.06 ms of the
        // processor; keep those apart once there are many more.
        if (self.built and !fresh and !bent and std.mem.eql(u8, std.mem.sliceAsBytes(self.stood.items), std.mem.sliceAsBytes(r.baked_instances.items))) return;
        self.stood.clearRetainingCapacity();
        try self.stood.appendSlice(allocator, r.baked_instances.items);
        self.placed.clearRetainingCapacity();
        for (r.baked_instances.items, r.instance_meshes.items) |i, entry| {
            const mesh = entry & ~shared.moves;
            if (i.scale == 0 or mesh >= r.baked.items.len) continue;
            try self.put(allocator, &self.placed, r, i, mesh);
        }
        for (0..self.lands) |k| {
            const mesh: u32 = @intCast(r.baked.items.len + k);
            try self.placed.append(allocator, .{ .transform = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 }, .mesh = mesh, .id = mesh, .one_sided = true, .mask = 1 });
        }
        try self.placed.appendSlice(allocator, self.streamed.items);
        self.built = true;
        frame.buildRayScene(self.scene, self.placed.items);
    }

    /// Adds `i` of baked mesh `mesh` to `to`, its parts at their places.
    fn put(self: *const Rays, allocator: std.mem.Allocator, to: *std.ArrayList(gpu.RayInstance), r: *const render.Renderer, i: shared.Instance, mesh: u32) !void {
        const seen = mask(r, mesh);
        try to.append(allocator, .{ .transform = rows(i), .mesh = mesh, .id = mesh, .mask = seen });
        for (r.baked.items[mesh].places) |p| {
            const id = self.parts[mesh] + p.part;
            try to.append(allocator, .{ .transform = rows(within(i, p)), .mesh = id, .id = id, .mask = seen });
        }
    }

    /// The world's plants and stones that matter from `eye`, anew once it has gone some way or the world has changed; whether so.
    fn gather(self: *Rays, allocator: std.mem.Allocator, r: *const render.Renderer, eye: math.Vec3) !bool {
        const s = if (r.streamed) |*s| s else return false;
        const cell: math.Vec3 = @floor(eye / @as(math.Vec3, @splat(stride)));
        const at: [3]i32 = .{ @intFromFloat(cell[0]), @intFromFloat(cell[1]), @intFromFloat(cell[2]) };
        if (self.gathered) |g| if (std.meta.eql(g.at, at) and g.version == s.version) return false;
        self.gathered = .{ .at = at, .version = s.version };
        self.streamed.clearRetainingCapacity();
        for (0..s.offsets.len - 1) |slot| {
            const starts = s.slotStarts(slot);
            for (s.kinds, 0..) |kind, k| {
                const mesh = kind.mesh orelse continue;
                const radius = r.baked.items[mesh].bounds[3] * kind.scale;
                const whole = r.baked.items[mesh].standIn();
                for (s.instances[starts[k]..starts[k + 1]]) |instance| {
                    const away = math.length(@as(math.Vec3, instance.position) - eye);
                    if (instance.scale == 0 or away > @min(reach + 40, near + spans * radius * instance.scale)) continue;
                    var i = instance;
                    i.scale *= kind.scale;
                    if (away > in_parts) if (whole) |part| {
                        if (self.streamed.items.len == most_streamed) return true;
                        const id = self.parts[mesh] + part;
                        try self.streamed.append(allocator, .{ .transform = rows(i), .mesh = id, .id = id, .mask = mask(r, mesh) });
                        continue;
                    };
                    if (self.streamed.items.len + 1 + r.baked.items[mesh].places.len > most_streamed) return true;
                    try self.put(allocator, &self.streamed, r, i, mesh);
                }
            }
        }
        std.log.debug("rays: {d} of the world's instances", .{self.streamed.items.len});
        return true;
    }

    pub fn deinit(self: *Rays, allocator: std.mem.Allocator) void {
        self.streamed.deinit(allocator);
        self.placed.deinit(allocator);
        self.stood.deinit(allocator);
        allocator.free(self.parts);
    }
};

/// 1 for all, and `STILL` in shaders/rays.slang for what stands where it is however the wind blows.
fn mask(r: *const render.Renderer, mesh: u32) u8 {
    for (r.wind.items[mesh]) |w| if (w.bend != 0 or w.branch != 0 or w.flutter != 0) return 1;
    return 3;
}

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

/// Unit `n` as `packWay` in shaders/rays.slang.
fn packedWay(n: math.Vec3) u32 {
    const flat = n / @as(math.Vec3, @splat(@reduce(.Add, @abs(n))));
    var p: [2]f32 = .{ flat[0], flat[1] };
    if (flat[2] < 0) p = .{ std.math.copysign(1 - @abs(flat[1]), flat[0]), std.math.copysign(1 - @abs(flat[0]), flat[1]) };
    return @as(u32, @intFromFloat((p[0] * 0.5 + 0.5) * 65535 + 0.5)) | @as(u32, @intFromFloat((p[1] * 0.5 + 0.5) * 65535 + 0.5)) << 16;
}

/// What stands at `p` in the mesh of `i`, in the world.
fn within(i: shared.Instance, p: baked.Place) shared.Instance {
    const a: math.Vec3 = i.rotation[0..3].*;
    const b: math.Vec3 = p.rotation[0..3].*;
    const s, const t = .{ i.rotation[3], p.rotation[3] };
    const turn = a * @as(math.Vec3, @splat(t)) + b * @as(math.Vec3, @splat(s)) + math.cross(a, b);
    return .{
        .position = @as(math.Vec3, i.position) + math.rotate(i.rotation, p.position) * @as(math.Vec3, @splat(i.scale)),
        .scale = i.scale * p.scale,
        .rotation = .{ turn[0], turn[1], turn[2], s * t - math.dot(a, b) },
    };
}

test "a part within an instance stands where its points go one after the other" {
    const i: shared.Instance = .{ .position = .{ 1, 2, 3 }, .scale = 2, .rotation = .{ 0, 0.6, 0, 0.8 } };
    const p: baked.Place = .{ .position = .{ 4, -1, 0 }, .scale = 0.5, .rotation = .{ 0.8, 0, 0, 0.6 }, .part = 0 };
    const v: [3]f32 = .{ 0.3, 0.7, -2 };
    const want = @as(math.Vec3, i.position) + math.rotate(i.rotation, p.point(v)) * @as(math.Vec3, @splat(i.scale));
    const m = rows(within(i, p));
    inline for (0..3) |k| try std.testing.expectApproxEqAbs(want[k], m[4 * k] * v[0] + m[4 * k + 1] * v[1] + m[4 * k + 2] * v[2] + m[4 * k + 3], 1e-5);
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
