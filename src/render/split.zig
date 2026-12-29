//! `--split`, a diagnostic of the benchmark: where the last frame's cluster triangles went, from its pair lists
//! and visibility buffer read back. By mesh (foliage or not), level of detail, distance and size on screen, and how
//! many cover no pixel of the visibility buffer.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");

const distance_bands = [_]f32{ 4, 8, 16, 32, 64, 128, 256, std.math.inf(f32) };
/// Pixels of a triangle's area on screen, upper bounds.
const area_bands = [_]f32{ 0.25, 1, 4, 16, std.math.inf(f32) };
const max_levels = 24;
const max_materials = 8;

/// As the bake's `dilates`: two-sided and alpha-tested in the file, the test kept or not.
fn foliageOf(m: anytype) bool {
    return m.two_sided != 0 and m.alpha_cutoff != 0;
}

const Tally = struct {
    triangles: u64 = 0,
    /// Covering no pixel of the visibility buffer.
    hidden: u64 = 0,
    /// Of at least a pixel's area and still covering none: behind something nearer.
    occluded: u64 = 0,
    pixels: u64 = 0,
    by_area: [area_bands.len]u64 = @splat(0),

    fn add(t: *Tally, area: f32, covered: u32) void {
        t.triangles += 1;
        t.pixels += covered;
        if (covered == 0) t.hidden += 1;
        if (covered == 0 and area >= 1) t.occluded += 1;
        for (area_bands, 0..) |b, i| if (area < b) {
            t.by_area[i] += 1;
            break;
        };
    }

    fn print(t: Tally, name: []const u8) void {
        if (t.triangles == 0) return;
        const n: f64 = @floatFromInt(t.triangles);
        std.debug.print("  {s}: {d} triangles, {d} pixels won ({d:.1} triangles a pixel); no pixel {d:.0}%, of them a pixel or more {d:.0}%; area under 1/4, 1, 4, 16 px and over: {d:.0} {d:.0} {d:.0} {d:.0} {d:.0}%\n", .{
            name, t.triangles, t.pixels, n / @as(f64, @floatFromInt(@max(t.pixels, 1))), pct(t.hidden, n), pct(t.occluded, n),
            pct(t.by_area[0], n), pct(t.by_area[1], n), pct(t.by_area[2], n), pct(t.by_area[3], n), pct(t.by_area[4], n),
        });
    }
};

fn pct(x: u64, n: f64) f64 {
    return @as(f64, @floatFromInt(x)) * 100 / n;
}

/// Reads the last frame's lists and ids back over a few frozen frames and prints the split.
pub fn print(app: anytype, device: *gpu.Device) !void {
    const r = &app.renderer;
    const gpa = app.allocator;
    const st = r.stream.?;
    r.freeze = true;
    defer r.freeze = false;
    // Every frozen frame the same, so the ids and the colour read back from two of them agree pixel for pixel.
    r.taa.fixed = .{ 0, 0 };
    defer r.taa.fixed = null;
    const counts = std.mem.bytesToValue(shared.Counts, try readBack(app, device, .{ .buffer = .{ st.args, @sizeOf(shared.Counts) } }));
    const draws = try gpa.dupe(u8, try readBack(app, device, .{ .buffer = .{ st.draws, render.list_count * render.pair_capacity * @sizeOf(shared.Pair) } }));
    defer gpa.free(draws);
    const ids = try gpa.dupe(u8, try readBack(app, device, .{ .texture = r.targets.?.ids }));
    defer gpa.free(ids);
    const scene = try gpa.dupe(u8, try readBack(app, device, .{ .texture = r.targets.?.scene }));
    defer gpa.free(scene);
    const pairs: []align(1) const shared.Pair = std.mem.bytesAsSlice(shared.Pair, draws);

    // Pixels won by each triangle of each pair, counted at the pair's index.
    var won: std.AutoHashMapUnmanaged(u32, [128]u16) = .empty;
    defer won.deinit(gpa);
    for (std.mem.bytesAsSlice(u32, ids)) |id| if (id < render.voxel_base) {
        const e = try won.getOrPut(gpa, id >> 7);
        if (!e.found_existing) e.value_ptr.* = @splat(0);
        e.value_ptr[id & 127] +|= 1;
    };

    // Where each mesh's clusters start in the stream, and each cluster's level.
    const meshes = r.baked.items;
    const starts = try gpa.alloc(u32, meshes.len + 1);
    defer gpa.free(starts);
    starts[0] = 0;
    for (meshes, 0..) |m, i| starts[i + 1] = starts[i] + @as(u32, @intCast(m.clusters.len));
    const levels = try gpa.alloc(u8, starts[meshes.len]);
    defer gpa.free(levels);
    for (meshes, 0..) |m, i| try levelsOf(gpa, m, levels[starts[i]..starts[i + 1]]);

    // Pixels and their mean luminance (linear, before exposure) by what won them: sky, terrain, voxels, clusters
    // of other materials, of foliage.
    const kinds = [_][]const u8{ "sky", "terrain", "voxels", "clusters not foliage", "foliage clusters" };
    var kind_pixels: [kinds.len]u64 = @splat(0);
    var kind_light: [kinds.len]f64 = @splat(0);
    const rgba: []align(1) const [4]f16 = std.mem.bytesAsSlice([4]f16, scene);
    for (std.mem.bytesAsSlice(u32, ids), rgba) |id, c| {
        const k: usize = if (id == render.no_id) 0 else if (id == render.terrain_id) 1 else if (id >= render.voxel_base) 2 else k: {
            const global = pairs[id >> 7].cluster & ((1 << 28) - 1);
            const mi = meshOf(starts, global);
            break :k if (foliageOf(meshes[mi].materials[meshes[mi].clusters[global - starts[mi]].material()])) 4 else 3;
        };
        kind_pixels[k] += 1;
        kind_light[k] += 0.2126 * @as(f64, c[0]) + 0.7152 * @as(f64, c[1]) + 0.0722 * @as(f64, c[2]);
    }

    const size = r.targets.?.size;
    const c = app.camera;
    const aspect = @as(f32, @floatFromInt(size[0])) / @as(f32, @floatFromInt(size[1]));
    const vp = math.mul(math.perspective(c.fov_y, aspect, c.near), math.lookAt(c.position, c.target, .{ 0, 1, 0 }));

    // By mesh and material; by mesh, foliage or not, and level; by foliage or not and distance.
    const per_material = try gpa.alloc([max_materials]Tally, meshes.len);
    defer gpa.free(per_material);
    @memset(per_material, @splat(.{}));
    const by_level = try gpa.alloc([2][max_levels]Tally, meshes.len);
    defer gpa.free(by_level);
    @memset(by_level, @splat(@splat(.{})));
    var by_distance: [2][distance_bands.len]Tally = @splat(@splat(.{}));
    var passes: [2]Tally = @splat(.{});
    var pair_count: [2]u64 = @splat(0);
    // Pairs none of whose triangles won a pixel, and their triangles: all that culling whole clusters could save.
    var empty_pairs: [2]u64 = @splat(0);
    var empty_triangles: [2]u64 = @splat(0);
    // Trial: pairs by triangle count, 8 a bin.
    var per_count: [16]u64 = @splat(0);
    for (0..2) |pass| for (0..render.list_count) |l| {
        const n = counts.lists[pass * render.list_count + l].draw.instance_count;
        for (0..n) |k| {
            const index: u32 = @intCast(l * render.pair_capacity + if (pass == 0) k else render.pair_capacity - 1 - k);
            const p = pairs[index];
            const global = p.cluster & ((1 << 28) - 1);
            const mi = meshOf(starts, global);
            const m = meshes[mi];
            const cl = m.clusters[global - starts[mi]];
            const inst = instanceOf(r, p.instance) orelse continue;
            const material = m.materials[cl.material()];
            const foliage = foliageOf(material);
            const pixels = won.get(index) orelse @as([128]u16, @splat(0));
            pair_count[pass] += 1;
            per_count[@min(15, (cl.triangleCount() - 1) / 8)] += 1;
            if (!won.contains(index)) {
                empty_pairs[pass] += 1;
                empty_triangles[pass] += cl.triangleCount();
            }
            for (0..cl.triangleCount()) |t| {
                var screen: [3][2]f32 = undefined;
                var behind = false;
                var centre: math.Vec3 = @splat(0);
                for (0..3) |k3| {
                    const v = m.vertices[m.indices[cl.index_offset + t * 3 + k3]];
                    const w = @as(math.Vec3, inst.position) + math.rotate(inst.rotation, v.position) * @as(math.Vec3, @splat(inst.scale));
                    centre += w;
                    const h = math.mulVec(vp, .{ w[0], w[1], w[2], 1 });
                    if (h[3] <= c.near) behind = true;
                    screen[k3] = .{ (h[0] / h[3] * 0.5 + 0.5) * @as(f32, @floatFromInt(size[0])), (h[1] / h[3] * 0.5 + 0.5) * @as(f32, @floatFromInt(size[1])) };
                }
                const a = screen[0];
                const area = if (behind) std.math.inf(f32) else @abs((screen[1][0] - a[0]) * (screen[2][1] - a[1]) - (screen[2][0] - a[0]) * (screen[1][1] - a[1])) / 2;
                const d = math.length(centre / @as(math.Vec3, @splat(3)) - c.position);
                const covered = pixels[t];
                per_material[mi][@min(cl.material(), max_materials - 1)].add(area, covered);
                by_level[mi][@intFromBool(foliage)][levels[global]].add(area, covered);
                for (distance_bands, 0..) |b, i| if (d < b) {
                    by_distance[@intFromBool(foliage)][i].add(area, covered);
                    break;
                };
                passes[pass].add(area, covered);
            }
        }
    };
    std.debug.print("split of the last frame at {d}x{d}: {d} pairs in pass one, {d} in pass two; of them {d} and {d} won no pixel, with {d} and {d} triangles\n", .{ size[0], size[1], pair_count[0], pair_count[1], empty_pairs[0], empty_pairs[1], empty_triangles[0], empty_triangles[1] });
    std.debug.print("  pixels by what won them, with their mean luminance:", .{});
    for (kinds, kind_pixels, kind_light) |name, n, l| std.debug.print(" {s} {d} ({d:.4});", .{ name, n, l / @as(f64, @floatFromInt(@max(n, 1))) });
    std.debug.print("\n", .{});
    var name: [64]u8 = undefined;
    for (per_material, meshes, 0..) |t, m, i| for (t, 0..) |x, k| x.print(try std.fmt.bufPrint(&name, "mesh {d} material {d}{s}", .{ i, k, if (k < m.materials.len and foliageOf(m.materials[k])) " (foliage)" else "" }));
    for (by_level, 0..) |t, i| for (t, 0..) |f, k| for (f, 0..) |x, l| x.print(try std.fmt.bufPrint(&name, "mesh {d} {s} level {d}", .{ i, if (k == 1) "foliage" else "other", l }));
    for (by_distance, 0..) |t, k| {
        var near: f32 = 0;
        for (t, distance_bands) |x, b| {
            x.print(try std.fmt.bufPrint(&name, "{s} {d} to {d} m", .{ if (k == 1) "foliage" else "other", near, b }));
            near = b;
        }
    }
    for (passes, 0..) |t, i| t.print(try std.fmt.bufPrint(&name, "pass {d}", .{i + 1}));
    std.debug.print("  trial: pairs by triangles, 1-8, 9-16 .. 121-128:", .{});
    for (per_count) |n| std.debug.print(" {d}", .{n});
    std.debug.print("\n", .{});
}

/// The mesh whose clusters `global` of the stream is among.
fn meshOf(starts: []const u32, global: u32) usize {
    return std.sort.upperBound(u32, starts, global, struct {
        fn order(a: u32, b: u32) std.math.Order {
            return std.math.order(a, b);
        }
    }.order) - 1;
}

fn instanceOf(r: *const render.Renderer, i: u32) ?shared.Instance {
    const own = r.baked_instances.items.len;
    if (i < own) return r.baked_instances.items[i];
    const s = if (r.streamed) |*s| s else return null;
    return (s.drawn(i - own) orelse return null)[0];
}

/// Each cluster's depth in its material's hierarchy: 0 for original geometry, else one more than the clusters of
/// the group it was simplified from, groups known by their sphere and error.
fn levelsOf(gpa: std.mem.Allocator, m: anytype, levels: []u8) !void {
    const Key = struct { material: u32, sphere: [4]u32, err: u32 };
    var of: std.AutoHashMapUnmanaged(Key, u8) = .empty;
    defer of.deinit(gpa);
    @memset(levels, 255);
    var changed = true;
    while (changed) {
        changed = false;
        for (m.clusters, levels) |cl, *l| {
            if (l.* != 255) continue;
            const level: u8 = if (cl.self_error == 0) 0 else (of.get(.{ .material = cl.material(), .sphere = @bitCast(cl.self_sphere), .err = @bitCast(cl.self_error) }) orelse continue) + 1;
            l.* = level;
            try of.put(gpa, .{ .material = cl.material(), .sphere = @bitCast(cl.parent_sphere), .err = @bitCast(cl.parent_error) }, level);
            changed = true;
        }
    }
    for (levels) |*l| if (l.* == 255) {
        l.* = max_levels - 1;
    };
}

fn readBack(app: anytype, device: *gpu.Device, what: @FieldType(@typeInfo(@TypeOf(app)).pointer.child, "read")) ![]const u8 {
    app.read = what;
    for (0..100) |_| {
        try app.render();
        if (device.readback()) |b| return b;
    }
    return error.NoReadback;
}
