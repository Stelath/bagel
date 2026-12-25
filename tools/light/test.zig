//! The baker against a reference that shares none of its code: every triangle asked of every ray, light on faces and not at
//! points, and nothing stored.

const std = @import("std");
const baked = @import("baked");
const light = @import("light");
const bake = @import("bake.zig");
const V = light.V;

const Quad = struct { V, V, V, V };

/// A room 4 x 3 x 5 m with a red wall, a window in its roof, and a block on its floor.
const Room = struct {
    vertices: std.ArrayList(baked.Vertex) = .empty,
    indices: std.ArrayList(u32) = .empty,
    clusters: std.ArrayList(baked.Cluster) = .empty,

    fn quad(r: *Room, a: std.mem.Allocator, q: Quad, skin: u32) !void {
        const n = unit(cross(q[1] - q[0], q[2] - q[0]));
        const first: u32 = @intCast(r.vertices.items.len);
        const from: u32 = @intCast(r.indices.items.len);
        inline for (0..4) |i| try r.vertices.append(a, .{ .position = q[i], .normal = n });
        for ([_]u32{ 0, 1, 2, 0, 2, 3 }) |i| try r.indices.append(a, first + i);
        try r.clusters.append(a, .{ .self_sphere = .{ 0, 0, 0, 9 }, .parent_sphere = .{ 0, 0, 0, 9 }, .self_error = 0, .parent_error = std.math.floatMax(f32), .index_offset = from, .triangle_count_material = baked.Cluster.pack(2, skin) });
    }

    /// Faces of a box, seen from within if `in`.
    fn box(r: *Room, a: std.mem.Allocator, lo: V, hi: V, in: bool, worn: [6]?u32) !void {
        for (0..6) |f| {
            const skin = worn[f] orelse continue;
            const k = f / 2;
            var at: [4][3]f32 = undefined;
            const l: [3]f32 = lo;
            const h: [3]f32 = hi;
            for (&at, [_][2]bool{ .{ false, false }, .{ true, false }, .{ true, true }, .{ false, true } }) |*p, c| {
                p[k] = if (f % 2 == 1) h[k] else l[k];
                p[(k + 1) % 3] = if (c[0]) h[(k + 1) % 3] else l[(k + 1) % 3];
                p[(k + 2) % 3] = if (c[1]) h[(k + 2) % 3] else l[(k + 2) % 3];
            }
            try r.quad(a, if ((f % 2 == 1) != in) .{ at[0], at[1], at[2], at[3] } else .{ at[3], at[2], at[1], at[0] }, skin);
        }
    }

    fn mesh(r: *const Room) baked.Mesh {
        return .{ .bounds = .{ 0, 1.5, 0, 9 }, .vertices = r.vertices.items, .indices = r.indices.items, .clusters = r.clusters.items, .materials = &skins, .textures = &.{}, .texture_data = &.{} };
    }
};

const skins = [_]baked.Material{
    .{ .base_color_factor = .{ 0.6, 0.6, 0.6, 1 }, .metallic_factor = 0 },
    .{ .base_color_factor = .{ 0.6, 0.08, 0.05, 1 }, .metallic_factor = 0 },
};
const sky: V = .{ 0.4, 0.6, 1.0 };
const sun_light: V = .{ 60, 55, 45 };
const sun: V = unit(.{ 0.25, 1, 0.15 });

test "a baked room is as bright as a path tracer has it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var room: Room = .{};
    // Its roof is four strips about the window.
    try room.box(a, .{ -2, 0, -2.5 }, .{ 2, 3, 2.5 }, true, .{ 1, 0, 0, null, 0, 0 });
    for ([_][4]f32{ .{ -2, -0.6, -2.5, 2.5 }, .{ 0.6, 2, -2.5, 2.5 }, .{ -0.6, 0.6, -2.5, -0.6 }, .{ -0.6, 0.6, 0.6, 2.5 } }) |s|
        try room.quad(a, .{ .{ s[0], 3, s[2] }, .{ s[1], 3, s[2] }, .{ s[1], 3, s[3] }, .{ s[0], 3, s[3] } }, 0);
    try room.box(a, .{ 0.7, 0, -1.6 }, .{ 1.4, 0.9, -0.8 }, false, .{ 0, 0, 0, 0, 0, 0 });
    const mesh = room.mesh();
    var skies: [light.sky_size[0] * light.sky_size[1]][3]f32 = @splat(sky);
    const scene: light.Scene = .{ .lit = .{ .sun = sun, .clouds = .{ 0, 0 }, .sky_light = 1 }, .sun = sun_light, .leaf = @splat(1), .sky = &skies, .lamps = &.{}, .meshes = &.{0}, .instances = &.{.{ .position = @splat(0), .scale = 1, .rotation = .{ 0, 0, 0, 1 } }}, .names = "room\x00" };
    const made = try bake.bake(a, std.testing.io, scene, &.{mesh}, .{ .centre = .{ 0, 1.5, 0 }, .half = .{ 2.2, 1.7, 2.7 }, .detail = 0.15, .rays = 1024, .least = 256, .noise = 0.005, .quiet = true });

    // On the floor out of the sun, the red wall, the other, the roof, the block's side and beside its foot.
    const places = [_][2]V{
        .{ .{ -1.2, 0, 1.4 }, .{ 0, 1, 0 } },   .{ .{ -2, 1.2, 0.3 }, .{ 1, 0, 0 } },    .{ .{ 2, 1.6, 0.4 }, .{ -1, 0, 0 } },
        .{ .{ -1.1, 3, -0.9 }, .{ 0, -1, 0 } }, .{ .{ 0.7, 0.5, -1.2 }, .{ -1, 0, 0 } }, .{ .{ 0.2, 0, -1.9 }, .{ 0, 1, 0 } },
    };
    var worst: f32 = 0;
    var all: f32 = 0;
    for (places) |p| {
        const want = reference(mesh, p[0], p[1]);
        const got = made.on(p[0], p[1]) orelse return error.NoLight;
        const off = @reduce(.Max, @abs(got - want)) / @reduce(.Max, want);
        worst = @max(worst, off);
        all += off / places.len;
        if (off > 0.15) std.debug.print("at {any}: {any}, and the reference {any}\n", .{ p[0], got, want });
    }
    if (worst > 0.15 or all > 0.08) {
        std.debug.print("off by {d:.3} on average and {d:.3} at worst, of 0.08 and 0.15 allowed\n", .{ all, worst });
        return error.TestUnexpectedResult;
    }
}

/// Irradiance on the face, out of the sun, by 60 000 paths.
fn reference(m: baked.Mesh, p: V, n: V) V {
    var random: std.Random.DefaultPrng = .init(7);
    const r = random.random();
    var sum: V = @splat(0);
    const paths = 60_000;
    for (0..paths) |_| {
        var o = p + n * splat(1e-3);
        var d = matt(n, r);
        var kept: V = splat(std.math.pi);
        for (0..20) |_| {
            const hit = nearest(m, o, d) orelse {
                sum += kept * sky;
                break;
            };
            const c = m.materials[hit.skin].base_color_factor;
            kept *= V{ c[0], c[1], c[2] };
            o = o + d * splat(hit.far) + hit.n * splat(1e-3);
            const cos = dot(hit.n, sun);
            if (cos > 0 and nearest(m, o, sun) == null) sum += kept * sun_light * splat(cos / std.math.pi);
            d = matt(hit.n, r);
        }
    }
    return sum / splat(paths);
}

fn nearest(m: baked.Mesh, o: V, d: V) ?struct { far: f32, n: V, skin: u32 } {
    var best: ?struct { f32, V, u32 } = null;
    for (m.clusters) |c| for (0..2) |t| {
        var q: [3]V = undefined;
        for (&q, 0..) |*x, k| x.* = m.vertices[m.indices[c.index_offset + 3 * t + k]].position;
        const n = cross(q[1] - q[0], q[2] - q[0]);
        const along = dot(n, d);
        if (along == 0) continue;
        const far = dot(n, q[0] - o) / along;
        if (far <= 1e-5 or (best != null and far >= best.?[0])) continue;
        const at = o + d * splat(far);
        if (dot(cross(q[1] - q[0], at - q[0]), n) < 0 or dot(cross(q[2] - q[1], at - q[1]), n) < 0 or dot(cross(q[0] - q[2], at - q[2]), n) < 0) continue;
        best = .{ far, unit(n), c.material() };
    };
    const b = best orelse return null;
    return .{ .far = b[0], .n = b[1], .skin = b[2] };
}

fn matt(n: V, r: std.Random) V {
    while (true) {
        const v = V{ 2 * r.float(f32) - 1, 2 * r.float(f32) - 1, 2 * r.float(f32) - 1 };
        const l = dot(v, v);
        if (l < 1 and l > 1e-4) return unit(n * splat(1.0001) + v / splat(@sqrt(l)));
    }
}

fn splat(x: f32) V {
    return @splat(x);
}
fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}
fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
fn unit(v: V) V {
    return v / splat(@sqrt(dot(v, v)));
}
