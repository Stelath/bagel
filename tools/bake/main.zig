//! `bake [options] <input> <output> [depfile]`: bakes a mesh into the engine's clustered LOD format
//! (src/render/baked.zig). The input is glTF 2.0 (`.gltf` or `.glb`) with its materials and PNG or JPEG
//! textures, or OBJ as one untextured material. Runs on the build machine, called by a project's build;
//! the depfile lists every file read, so the build bakes again when any of them changes.
//!
//! Options, each before the input:
//!   --node NAME              glTF: only this node and its children, standing at the origin (see gltf.Options.node)
//!   --alpha MATERIAL=IMAGE   glTF: a greyscale PNG or JPEG becomes the alpha of the material's base colour; repeatable
//!   --material MATERIAL=FOLDER  glTF: the folder's color.png, normal.png and roughness.png become the material's textures; repeatable
//!   --materials FOLDER       glTF: the same for every material of the file, from the folder of its name in this one
//!   --max-texture-size N     textures larger than N are halved until they fit (default 4096)
//!   --triangle-budget N      a mesh of more triangles is simplified to about N before its hierarchy is built
//!   --voxel-side N           voxels along the finest level of the voxel form, a power of two up to 128 (default 16)
//!   --foliage-error X        foliage clusters' errors are divided by X, so they draw coarser sooner (default 1.5)
//!   --wood-error X           the other materials' cluster errors are divided by X (default 1)

const std = @import("std");
const baked = @import("baked");
const bake = @import("bake.zig");
const gltf = @import("gltf.zig");
const obj = @import("obj.zig");
const voxel = @import("voxel.zig");

const usage = "usage: bake [--node NAME] [--alpha MATERIAL=IMAGE]... [--material MATERIAL=FOLDER]... [--materials FOLDER] [--max-texture-size N] [--triangle-budget N] [--voxel-side N] [--foliage-error X] [--wood-error X] <input.gltf|input.glb|input.obj> <output> [depfile]\n";

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const all = try init.minimal.args.toSlice(arena);
    var options: gltf.Options = .{ .parts = true };
    var masks: std.ArrayList(gltf.AlphaMask) = .empty;
    var made: std.ArrayList(gltf.Made) = .empty;
    var max_texture_size: u32 = bake.default_max_texture_size;
    var triangle_budget: ?usize = null;
    var voxel_side: u32 = voxel.default_side;
    var foliage_error: f32 = bake.default_foliage_error;
    var wood_error: f32 = 1;
    var at: usize = 1;
    while (at + 1 < all.len and std.mem.startsWith(u8, all[at], "--")) : (at += 2) {
        const name = all[at];
        const value = all[at + 1];
        if (std.mem.eql(u8, name, "--node")) {
            options.node = value;
        } else if (std.mem.eql(u8, name, "--materials")) {
            options.made_in = value;
        } else if (std.mem.eql(u8, name, "--alpha") or std.mem.eql(u8, name, "--material")) {
            // The first '=' splits, so the path may hold one.
            const split = std.mem.indexOfScalar(u8, value, '=') orelse {
                std.debug.print("bake: {s} {s}: not MATERIAL=PATH\n", .{ name, value });
                return 2;
            };
            if (std.mem.eql(u8, name, "--alpha")) {
                try masks.append(arena, .{ .material = value[0..split], .path = value[split + 1 ..] });
            } else try made.append(arena, .{ .material = value[0..split], .folder = value[split + 1 ..] });
        } else if (std.mem.eql(u8, name, "--foliage-error") or std.mem.eql(u8, name, "--wood-error")) {
            const x = std.fmt.parseFloat(f32, value) catch 0;
            if (!(x > 0 and std.math.isFinite(x))) {
                std.debug.print("bake: {s} {s}: not a number above 0\n", .{ name, value });
                return 2;
            }
            if (std.mem.eql(u8, name, "--foliage-error")) foliage_error = x else wood_error = x;
        } else if (std.mem.eql(u8, name, "--voxel-side")) {
            voxel_side = std.fmt.parseInt(u32, value, 10) catch 0;
            if (voxel_side < 4 or voxel_side > voxel.max_side or !std.math.isPowerOfTwo(voxel_side)) {
                std.debug.print("bake: {s} {s}: not a power of two from 4 to {d}\n", .{ name, value, voxel.max_side });
                return 2;
            }
        } else if (std.mem.eql(u8, name, "--max-texture-size") or std.mem.eql(u8, name, "--triangle-budget")) {
            const n = std.fmt.parseInt(u32, value, 10) catch 0;
            if (n == 0) {
                std.debug.print("bake: {s} {s}: not a whole number above 0\n", .{ name, value });
                return 2;
            }
            if (std.mem.eql(u8, name, "--max-texture-size")) max_texture_size = n else triangle_budget = n;
        } else {
            std.debug.print("bake: unknown option {s}\n" ++ usage, .{name});
            return 2;
        }
    }
    options.alpha_masks = masks.items;
    options.made = made.items;
    const args = all[at..];
    if (args.len != 2 and args.len != 3) {
        std.debug.print(usage, .{});
        return 2;
    }
    const io = init.io;
    const gpa = init.gpa;
    const start = std.Io.Timestamp.now(io, .awake);
    const path = args[0];
    const cwd = std.Io.Dir.cwd();

    const extension = std.fs.path.extension(path);
    var files: []const []const u8 = &.{path};
    var notes: []const []const u8 = &.{};
    var material_names: []const []const u8 = &.{};
    var input: bake.Input = if (std.ascii.eqlIgnoreCase(extension, ".obj")) blk: {
        if (options.node != null or options.alpha_masks.len > 0 or options.made.len > 0 or options.made_in != null) {
            std.debug.print("bake: {s}: --node, --alpha, --material and --materials are for glTF only\n", .{path});
            return 2;
        }
        const text = cwd.readFileAlloc(io, path, arena, .unlimited) catch |err| {
            std.debug.print("bake: cannot read {s}: {t}\n", .{ path, err });
            return 1;
        };
        var line: usize = 0;
        const mesh = obj.parse(arena, text, &line) catch |err| {
            std.debug.print("{s}:{d}: {t}\n", .{ path, line, err });
            return 1;
        };
        break :blk .{ .vertices = mesh.vertices, .indices = mesh.indices };
    } else if (std.ascii.eqlIgnoreCase(extension, ".gltf") or std.ascii.eqlIgnoreCase(extension, ".glb")) blk: {
        var detail: []const u8 = "";
        const model = gltf.load(arena, io, cwd, path, options, &detail) catch |err| {
            std.debug.print("{s}: {s}: {t}\n", .{ path, detail, err });
            return 1;
        };
        files = model.files;
        notes = model.notes;
        material_names = model.material_names;
        break :blk model.input;
    } else {
        std.debug.print("bake: {s}: not .gltf, .glb or .obj\n", .{path});
        return 1;
    };
    input.max_texture_size = max_texture_size;
    input.triangle_budget = triangle_budget;
    input.foliage_error = foliage_error;
    input.wood_error = wood_error;
    input.voxel_side = voxel_side;
    input.io = io;

    const result = try bake.bake(gpa, input);
    defer result.deinit(gpa);
    try cwd.writeFile(io, .{ .sub_path = args[1], .data = result.blob });
    if (args.len == 3) {
        var depfile: std.Io.Writer.Allocating = .init(arena);
        try depfile.writer.print("{s}:", .{escape(arena, args[1])});
        for (files) |f| try depfile.writer.print(" {s}", .{escape(arena, f)});
        try depfile.writer.writeByte('\n');
        try cwd.writeFile(io, .{ .sub_path = args[2], .data = depfile.written() });
    }

    const m = try baked.readDetailed(result.blob);
    var coarsest_clusters: usize = 0;
    var coarsest_triangles: usize = 0;
    for (m.clusters) |c| if (c.parent_error == std.math.floatMax(f32)) {
        coarsest_clusters += 1;
        coarsest_triangles += c.triangleCount();
    };
    var largest: u32 = 0;
    for (m.textures) |t| largest = @max(largest, t.width, t.height);
    const seconds = @as(f64, @floatFromInt(start.untilNow(io, .awake).toNanoseconds())) / 1e9;
    const textures = m.texture_data.len + m.textures.len * @sizeOf(baked.Texture);
    const voxel_bytes = m.voxel_levels.len * @sizeOf(baked.VoxelLevel) + m.bricks.len * @sizeOf(baked.Brick) + m.voxels.len * @sizeOf(baked.Voxel);
    // To stdout, which a build keeps quiet; stderr output makes zig build report the step as a failed command.
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const w = &stdout.interface;
    try w.print("bake {s}{s}{s}: {d} triangles in", .{ std.fs.path.basename(path), if (options.node != null) " node " else "", options.node orelse "", input.indices.len / 3 });
    if (result.budget) |b| {
        try w.print(", {d} after the budget (error {e:.2}", .{ result.triangles, b.@"error" });
        if (b.leaf_area) |a| try w.print(", leaf area kept {d:.0}%", .{a * 100});
        try w.writeAll(")");
    }
    try w.print(", {d} corners with joints, {d} materials, {d} textures up to {d}, {d} clusters, {d} levels, coarsest form {d} clusters with {d} triangles, {d} bytes ({d} geometry, {d} textures, {d} voxels), {d:.2} s\n", .{
        m.joints.len,    m.materials.len,                          m.textures.len, largest,     m.clusters.len, result.levels, coarsest_clusters, coarsest_triangles,
        result.blob.len, result.blob.len - textures - voxel_bytes, textures,       voxel_bytes, seconds,
    });
    try w.print("  voxels: {d} levels of", .{m.voxel_levels.len});
    for (m.voxel_levels, 0..) |l, k| {
        const end = if (k + 1 < m.voxel_levels.len) m.voxel_levels[k + 1].first_voxel else m.voxels.len;
        try w.print("{s} {d}", .{ if (k == 0) "" else ",", end - l.first_voxel });
    }
    try w.print(" voxels, finest {d:.3} m, {d} records, {d} bricks, {d} bytes, {d:.3} s\n", .{
        if (m.voxel_levels.len > 0) m.voxel_levels[0].voxel_size else 0, m.voxels.len, m.bricks.len, voxel_bytes, result.voxel_seconds,
    });
    for (m.textures, result.texture_psnr, 0..) |t, p, i| {
        try w.print("  texture {d}: {d}x{d} {t}, PSNR {d:.1} dB colour", .{ i, t.width, t.height, t.format, p.colour });
        if (p.alpha) |a| try w.print(", {d:.1} dB alpha", .{a});
        try w.writeByte('\n');
    }
    for (result.mip_coverage, 0..) |c, k| {
        if (k == 0 or result.mip_coverage[k - 1].texture != c.texture) try w.print("  texture {d}: area its alpha test passes over by mip level against level 0:", .{c.texture});
        try w.print(" {d:.0}%", .{c.share * 100});
        if (k + 1 == result.mip_coverage.len or result.mip_coverage[k + 1].texture != c.texture) try w.writeByte('\n');
    }
    for (result.alpha_shares, 0..) |share, i| if (share) |a| {
        try w.print("  material {d} {s}: its alpha test passes over {d:.2}% of its area, {s}\n", .{
            i, if (i < material_names.len) material_names[i] else "", a * 100, if (m.materials[i].alpha_cutoff <= 0) "baked opaque" else "kept",
        });
    };
    for (result.coverage, 0..) |c, k| {
        const name = if (c.material < material_names.len) material_names[c.material] else "";
        if (k == 0 or result.coverage[k - 1].material != c.material) try w.print("  material {d} {s}: area covered by level against full detail:", .{ c.material, name });
        try w.print(" {d:.0}%", .{c.share * 100});
        if (k + 1 == result.coverage.len or result.coverage[k + 1].material != c.material) try w.writeByte('\n');
    }
    // Warnings go to stdout too: a build reports any stderr output as a failed command.
    for (result.coverage) |c| if (c.share < 0.85) try w.print("  warning: {s}{s}{s} material {d} {s} level {d} covers {d:.0}% of the area its full detail covers\n", .{
        std.fs.path.basename(path),                                              if (options.node != null) " node " else "", options.node orelse "", c.material,
        if (c.material < material_names.len) material_names[c.material] else "", c.level,                                    c.share * 100,
    });
    for (notes) |n| try w.print("  {s}\n", .{n});
    try w.flush();
    return 0;
}

/// `path` as a make rule writes it: spaces escaped.
fn escape(arena: std.mem.Allocator, path: []const u8) []const u8 {
    return std.mem.replaceOwned(u8, arena, path, " ", "\\ ") catch path;
}

test {
    _ = bake;
    _ = @import("bc.zig");
    _ = obj;
    _ = gltf;
    _ = @import("png.zig");
    _ = @import("jpeg.zig");
    _ = @import("voxel.zig");
    _ = @import("ground.zig");
}
