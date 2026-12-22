//! `world <output folder> <water file> [kind[=baked mesh]]...`: writes the sample's world, one island of 1024 m with three places on it, each laid
//! out in the frame of the camera that looks at it (sites/). `kind`s are the meshes the build found; the rest of what the
//! places ask for is left out. The falls' water is traced against the kinds given with a mesh (pour.zig). The files are the engine's (src/world/format.zig).

const std = @import("std");
const format = @import("world_format");
const noise = @import("noise");
const site = @import("site.zig");
const sites = .{ @import("sites/beach.zig"), @import("sites/headland.zig"), @import("sites/falls.zig") };

const size = 1024;
const samples = 2048;
const texels = 1024;
const region_side = 16;
const low = -14;
const high = 60;

/// How much of each ground layer a texel holds; the names are the maps' and the ground sets'.
pub const Cover = struct {
    sand: f32 = 0,
    crust: f32 = 0,
    meadow: f32 = 0,
    /// The headland's long grass, where it is green and where it is dry.
    turf: f32 = 0,
    straw: f32 = 0,
    litter: f32 = 0,
    moss: f32 = 0,
    rock: f32 = 0,
};
const layers = @typeInfo(Cover).@"struct".field_names;

/// What a site places its objects through.
pub const Scene = struct {
    gpa: std.mem.Allocator,
    kinds: []const []const u8,
    ground: format.Ground,
    placed: std.ArrayList(Placed) = .empty,
    frame: site.Frame = undefined,
    random: std.Random,

    pub const Placed = struct { kind: u32, instance: format.Instance };
    pub const Options = struct {
        scale: f32 = 1,
        /// Radians about the vertical.
        turn: f32 = 0,
        /// Metres over the ground, or with `level` over the still sea.
        lift: f32 = 0,
        level: bool = false,
        /// Lean with the ground, 0 upright to 1 square to it.
        lean: f32 = 0,
        /// A rotation in place of `turn` and `lean`, in the frame's axes: right, up, back.
        rotation: ?[4]f32 = null,
    };

    pub fn has(s: *const Scene, kind: []const u8) bool {
        return s.index(kind) != null;
    }

    fn index(s: *const Scene, kind: []const u8) ?u32 {
        for (s.kinds, 0..) |k, i| if (std.mem.eql(u8, k, kind)) return @intCast(i);
        return null;
    }

    pub fn height(s: *const Scene, right: f32, ahead: f32) f32 {
        const w = s.frame.world(right, ahead);
        return s.ground.height(w[0], w[1]);
    }

    /// Puts one `kind` at a place in the site's frame; nothing if the build has no such mesh.
    pub fn add(s: *Scene, kind: []const u8, right: f32, ahead: f32, o: Options) !void {
        const k = s.index(kind) orelse return;
        const w = s.frame.world(right, ahead);
        if (@max(@abs(w[0]), @abs(w[1])) >= size / 2) return error.PlacedOutsideTheWorld;
        // The frame's right, up and back are x, y and z turned by this about the vertical.
        const facing = aboutUp(-s.frame.yaw - std.math.pi / 2.0);
        var q = if (o.rotation) |r| multiply(facing, r) else multiply(facing, aboutUp(o.turn));
        if (o.lean > 0) {
            const n = s.ground.normal(w[0], w[1]);
            // Halfway between up and the leaned normal gives the rotation from one to the other.
            const l = [3]f32{ n[0] * o.lean, 1 + (n[1] - 1) * o.lean, n[2] * o.lean };
            const len = @sqrt(l[0] * l[0] + l[1] * l[1] + l[2] * l[2]);
            const h = [3]f32{ l[0] / len, l[1] / len + 1, l[2] / len };
            const hl = @sqrt(h[0] * h[0] + h[1] * h[1] + h[2] * h[2]);
            q = multiply(.{ h[2] / hl, 0, -h[0] / hl, h[1] / hl }, q);
        }
        try s.placed.append(s.gpa, .{ .kind = k, .instance = .{
            .position = .{ w[0], o.lift + if (o.level) 0 else s.ground.height(w[0], w[1]), w[1] },
            .scale = o.scale,
            .rotation = q,
        } });
    }

    pub fn between(s: *Scene, lo: f32, hi: f32) f32 {
        return lo + (hi - lo) * s.random.float(f32);
    }
};

/// Quaternions, xyz then w.
fn aboutUp(a: f32) [4]f32 {
    return .{ 0, @sin(a / 2), 0, @cos(a / 2) };
}

fn multiply(a: [4]f32, b: [4]f32) [4]f32 {
    return .{
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    };
}

/// The island away from the three places: low land in grass and a shelving shore.
fn island(x: f32, z: f32) f32 {
    const wander = 22 * noise.fbm(x / 160, z / 160, 1, 3, 0.5);
    const d = 385 - std.math.hypot(@max(@abs(x) - 250, 0), @max(@abs(z) - 250, 0)) * 2.6 - 0 * x + wander - 130;
    if (d < 0) return @max(low + 1, 0.07 * d);
    return 6 * (1 - @exp(-d / 45)) + 1.2 * noise.fbm(x / 60, z / 60, 2, 4, 0.5) * noise.smoothstep(10, 60, d);
}

fn heightAt(x: f32, z: f32) f32 {
    var h = island(x, z);
    inline for (sites) |s| {
        const p = s.frame.local(x, z);
        const t = s.share(p);
        if (t > 0) h += (s.height(p) - h) * t;
    }
    return std.math.clamp(h, low, high);
}

fn coverAt(x: f32, z: f32, h: f32, slope: f32) Cover {
    const shore = 1 - noise.smoothstep(0.8, 2.2, h);
    var c: Cover = .{ .sand = shore, .meadow = 1 - shore };
    inline for (sites) |s| {
        const p = s.frame.local(x, z);
        const t = s.share(p);
        if (t > 0) {
            const own: Cover = s.cover(p, h, slope);
            inline for (layers) |name| @field(c, name) += (@field(own, name) - @field(c, name)) * t;
        }
    }
    return c;
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 3) {
        std.debug.print("usage: world <output folder> <water file> [kind[=baked mesh]]...\n", .{});
        return 2;
    }
    const gpa = init.arena.allocator();
    const io = init.io;
    try std.Io.Dir.cwd().createDirPath(io, args[1]);
    const dir = try std.Io.Dir.cwd().openDir(io, args[1], .{});
    defer dir.close(io);
    const kinds = try gpa.alloc([]const u8, args.len - 3);
    const files = try gpa.alloc(?[]const u8, kinds.len);
    for (kinds, files, args[3..]) |*k, *file, a| {
        k.* = std.mem.sliceTo(a, '=');
        file.* = if (k.len < a.len) a[k.len + 1 ..] else null;
    }

    const spacing = @as(f32, size) / samples;
    const scale = @as(f32, high - low) / 65535;
    const heights = try gpa.alloc(u16, samples * samples);
    var lowest: u16 = 65535;
    var highest: u16 = 0;
    for (0..samples) |k| for (0..samples) |i| {
        const h = heightAt(-size / 2 + spacing * @as(f32, @floatFromInt(i)), -size / 2 + spacing * @as(f32, @floatFromInt(k)));
        const v: u16 = @intFromFloat(@round((h - low) / scale));
        heights[k * samples + i] = v;
        lowest = @min(lowest, v);
        highest = @max(highest, v);
    };
    try dir.writeFile(io, .{ .sub_path = "height.r16", .data = std.mem.sliceAsBytes(heights) });
    const ground: format.Ground = try .fromSamples(gpa, heights, samples, spacing, -size / 2, scale, low);

    const maps = try gpa.alloc([texels * texels]u8, layers.len);
    for (0..texels) |k| for (0..texels) |i| {
        const x = -size / 2 + @as(f32, size) / texels * @as(f32, @floatFromInt(i));
        const z = -size / 2 + @as(f32, size) / texels * @as(f32, @floatFromInt(k));
        const c = coverAt(x, z, ground.height(x, z), ground.slope(x, z));
        inline for (layers, maps) |name, *map| map[k * texels + i] = @intFromFloat(@round(255 * std.math.clamp(@field(c, name), 0, 1)));
    };
    comptime var map_names: []const []const u8 = &.{};
    inline for (layers, maps) |name, *map| {
        map_names = map_names ++ .{"ground_" ++ name};
        try dir.writeFile(io, .{ .sub_path = "ground_" ++ name ++ ".r8", .data = map });
    }
    try dir.writeFile(io, .{ .sub_path = "stream.bin", .data = try format.writeStream(gpa, &.{}, &.{}) });

    var rng = std.Random.DefaultPrng.init(1);
    var scene: Scene = .{ .gpa = gpa, .kinds = kinds, .ground = ground, .random = rng.random() };
    inline for (sites) |s| {
        scene.frame = s.frame;
        try s.place(&scene);
    }
    try @import("pour.zig").write(gpa, io, &scene, files, sites[2].frame, args[2]);

    try dir.createDirPath(io, "regions");
    const extent = @as(f32, size) / region_side;
    const totals = try gpa.alloc(u32, kinds.len);
    @memset(totals, 0);
    const region_counts = try gpa.alloc(u32, region_side * region_side);
    var densest: u32 = 0;
    for (0..region_side) |rz| for (0..region_side) |rx| {
        const x0 = -size / 2 + extent * @as(f32, @floatFromInt(rx));
        const z0 = -size / 2 + extent * @as(f32, @floatFromInt(rz));
        const counts = try gpa.alloc(u32, kinds.len);
        var instances: std.ArrayList(format.Instance) = .empty;
        for (counts, 0..) |*count, k| {
            const before = instances.items.len;
            for (scene.placed.items) |p| {
                const at = p.instance.position;
                if (p.kind == k and at[0] >= x0 and at[0] < x0 + extent and at[2] >= z0 and at[2] < z0 + extent) try instances.append(gpa, p.instance);
            }
            count.* = @intCast(instances.items.len - before);
            totals[k] += count.*;
        }
        var bottom = std.math.inf(f32);
        var top = -std.math.inf(f32);
        const per = samples / region_side;
        for (rz * per..@min((rz + 1) * per + 1, samples)) |k| for (rx * per..@min((rx + 1) * per + 1, samples)) |i| {
            bottom = @min(bottom, ground.h[k * samples + i]);
            top = @max(top, ground.h[k * samples + i]);
        };
        const total: u32 = @intCast(instances.items.len);
        region_counts[rz * region_side + rx] = total;
        densest = @max(densest, total);
        var name: [64]u8 = undefined;
        const file = try format.regionFileName(&name, rx, rz);
        try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "regions/{s}", .{file}), .data = try format.writeRegion(gpa, .{
            .x = @intCast(rx),
            .z = @intCast(rz),
            .min = .{ x0, bottom, z0 },
            .max = .{ x0 + extent, top, z0 + extent },
            .counts = counts,
            .instances = instances.items,
        }) });
    };
    var kind_bytes: std.ArrayList(u8) = .empty;
    for (kinds) |k| {
        try kind_bytes.append(gpa, @intCast(k.len));
        try kind_bytes.appendSlice(gpa, k);
    }
    try dir.writeFile(io, .{ .sub_path = "index.bin", .data = try format.writeIndex(gpa, .{
        .seed = 1,
        .size = size,
        .samples = samples,
        .spacing = spacing,
        .scale = scale,
        .offset = low,
        .low = low + scale * @as(f32, @floatFromInt(lowest)),
        .high = low + scale * @as(f32, @floatFromInt(highest)),
        .texels = texels,
        .map_spacing = @as(f32, size) / texels,
        .maps = .of(map_names),
        .region_side = region_side,
        .region_size = extent,
        .densest = densest,
        .kinds = .{ .count = @intCast(kinds.len), .bytes = kind_bytes.items },
        .kind_totals = totals,
        .region_counts = region_counts,
    }) });
    return 0;
}

test {
    _ = @import("pour.zig");
    _ = @import("surface.zig");
    _ = @import("sites/headland_meadow.zig");
    _ = site;
    _ = @import("sites/falls_wood.zig");
}

test "each camera stands on dry ground, and the beach meets the sea on its left" {
    inline for (sites) |s| {
        const eye = s.frame.world(0, 0);
        try std.testing.expect(heightAt(eye[0], eye[1]) > 0.5);
    }
    const beach = sites[0].frame;
    const sea = beach.world(-40, 60);
    try std.testing.expect(heightAt(sea[0], sea[1]) < -0.5);
}
