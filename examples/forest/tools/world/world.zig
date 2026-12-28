//! The world bake: from a seed and a size, a height map, density maps, a stream and placed
//! instances, and then the files the engine reads, laid out and written as src/world/format.zig
//! defines them; `index.bin` lists the rest.
//!
//! The result depends only on the seed and the size: not on the build mode or the thread count.
//! Only +, -, *, /, sqrt, floor and round reach the outputs, random values are hashes of the seed
//! and a position or index, parallel loops write disjoint rows, and sums are taken row by row in order.

const std = @import("std");
const terrain = @import("terrain.zig");
const erosion = @import("erosion.zig");
const flow = @import("flow.zig");
const valleys = @import("valleys.zig");
const stream = @import("stream.zig");
const ground_ = @import("ground.zig");
const Ground = ground_.Ground;
const density = @import("density.zig");
const cover = @import("cover.zig");
const placement = @import("placement.zig");
const regions = @import("regions.zig");
const canopy = @import("canopy.zig");
const format = @import("world_format");

pub const spacing: f32 = 2.0;
pub const region_size: f32 = 256;
/// Density maps: one texel per two height samples.
const map_factor = 2;
/// Erosion runs on cells this many samples wide.
const coarse_factor = 8;
/// Erosion runs over this many extra cells on every side, so the steep fall to its fixed border lies
/// outside the world.
const coarse_margin = 32;
/// Erosion starts from this height plus the uplift map times the relief. The border keeps that
/// height as the base level, so the world's edge is not one even low rim.
const base_height = 100;
const start_relief = 60;

pub const Params = struct {
    reference: bool = false,
    seed: u32 = 1,
    trees: ?u32 = null,
    /// Side of the world in metres: a multiple of 256 from 512 up.
    size: f32 = placement.full_size,
    targets: density.Targets = .{},
    /// Each kind's voxel form, for the canopy maps (canopy.zig); none without any.
    forms: [placement.kind_count]?canopy.Form = @splat(null),
};

pub const stages = [_][]const u8{ "erosion", "detail", "flow", "stream", "maps", "placement", "regions", "canopy" };

pub const map_names = blk: {
    var names: [density.kinds.len + 1 + cover.layers.len][]const u8 = undefined;
    for (density.kinds, 0..) |k, i| names[i] = "density_" ++ @tagName(k);
    names[density.kinds.len] = "moisture";
    for (cover.layers, density.kinds.len + 1..) |l, i| names[i] = "ground_" ++ @tagName(l);
    break :blk names;
};

pub const World = struct {
    reference: bool,
    requested_trees: usize,
    seed: u32,
    size: f32,
    n: usize,
    samples: []u16,
    ground: Ground,
    stream: stream.Stream,
    water: stream.Index,
    /// The density maps in `map_names` order, then moisture, then the ground layers' weights; m by m.
    maps: [map_names.len][]u8,
    m: usize,
    /// Drainage area in square metres on the map grid, for pictures.
    area: []f32,
    calibration: density.Calibration,
    placed: placement.Placed,
    grid: regions.Grid,
    /// Null when no kind has a voxel form.
    canopy: ?canopy.Maps,
    seconds: [stages.len]f64,

    pub fn deinit(w: World, gpa: std.mem.Allocator) void {
        gpa.free(w.samples);
        w.ground.deinit(gpa);
        w.stream.deinit(gpa);
        w.water.deinit(gpa);
        for (w.maps) |map| gpa.free(map);
        gpa.free(w.area);
        w.placed.deinit(gpa);
        w.grid.deinit(gpa);
        if (w.canopy) |c| c.deinit(gpa);
    }

    /// The density maps as placement reads them, in world coordinates.
    pub fn densityMaps(w: World) placement.Maps {
        var maps: [density.kinds.len][]const u8 = undefined;
        for (&maps, w.maps[0..density.kinds.len]) |*d, src| d.* = src;
        return .{ .m = w.m, .spacing = spacing * map_factor, .origin = -w.size / 2, .maps = maps, .gravel = w.maps[density.kinds.len + 1 + @backingInt(cover.Layer.pebbles)] };
    }

    pub fn regionSide(w: World) usize {
        return @intFromFloat(w.size / region_size);
    }
};

pub fn generate(gpa: std.mem.Allocator, io: std.Io, p: Params) !World {
    if (p.size < 512 or @rem(p.size, region_size) != 0) return error.BadSize;
    if (p.reference and (p.size != 8192 or p.seed != 1 or p.trees != null)) return error.ReferenceRequiresDefaultWorld;
    const n: usize = @intFromFloat(p.size / spacing);
    const seed = p.seed;
    var out: World = undefined;
    out.seed = seed;
    out.reference = p.reference;
    out.requested_trees = p.trees orelse if (p.reference) placement.reference_tree_count else placement.treeCount(p.size);
    out.size = p.size;
    out.n = n;
    var clock = std.Io.Timestamp.now(io, .awake);
    const Lap = struct {
        fn lap(o: *World, io_: std.Io, c: *std.Io.Timestamp, stage: usize) void {
            o.seconds[stage] = @as(f64, @floatFromInt(c.untilNow(io_, .awake).toNanoseconds())) / 1e9;
            c.* = std.Io.Timestamp.now(io_, .awake);
        }
    };

    // 1. Erosion on coarse cells: uplift from noise against water, from a low start.
    const m_coarse = n / coarse_factor + 2 * coarse_margin;
    const coarse_spacing = spacing * coarse_factor;
    // Coarse cell centres sit between fine samples; see terrain.addUpsampled.
    const coarse_offset = 0.5 - 0.5 / @as(f32, coarse_factor) - coarse_margin;
    const eroded = try gpa.alloc(f32, m_coarse * m_coarse);
    defer gpa.free(eroded);
    {
        const uplift = try gpa.alloc(f32, m_coarse * m_coarse);
        defer gpa.free(uplift);
        @memset(uplift, 0);
        // A smaller world gets smaller hills, so it still holds several of them and a valley network:
        // the noise is read at stretched coordinates.
        const feature = @sqrt(placement.full_size / p.size);
        terrain.field(uplift, m_coarse, coarse_spacing * feature, coarse_offset, seed, terrain.uplift);
        const hardness = try gpa.alloc(f32, m_coarse * m_coarse);
        defer gpa.free(hardness);
        @memset(hardness, 0);
        terrain.field(hardness, m_coarse, coarse_spacing * feature, coarse_offset, seed, terrain.hardness);
        for (eroded, uplift) |*e, u| e.* = base_height + start_relief * u;
        try erosion.erode(gpa, eroded, uplift, hardness, m_coarse, coarse_spacing, .{});
    }
    Lap.lap(&out, io, &clock, 0);

    // 2. The eroded shape on the 2 m grid, with small noise and rock the coarse grid cannot hold.
    const m = n / map_factor;
    const area_m = try gpa.alloc(f32, m * m);
    errdefer gpa.free(area_m);
    const hand_m = try gpa.alloc(f32, m * m);
    defer gpa.free(hand_m);
    const valley_m = try gpa.alloc(f32, m * m);
    defer gpa.free(valley_m);
    var s: stream.Stream = undefined;
    // The full-resolution arrays live in this block only, so they are gone before placement.
    {
        const h = try gpa.alloc(f32, n * n);
        defer gpa.free(h);
        const filled = try gpa.alloc(f32, n * n);
        defer gpa.free(filled);
        @memset(h, 0);
        terrain.field(h, n, spacing, 0, seed, terrain.detail);
        terrain.addUpsampled(h, n, eroded, m_coarse, coarse_factor, coarse_margin);
        terrain.crags(h, filled, n, spacing, seed);
        Lap.lap(&out, io, &clock, 1);

        // 3. Water flow, then flat floors in the larger valleys.
        const water_params: stream.Params = .{};
        {
            const order = try gpa.alloc(u32, n * n);
            defer gpa.free(order);
            const rcv = try gpa.alloc(u32, n * n);
            defer gpa.free(rcv);
            const area = try gpa.alloc(f32, n * n);
            defer gpa.free(area);
            try flow.fill(gpa, h, n, filled, order);
            flow.receivers(filled, n, 0, rcv);
            flow.accumulate(order, rcv, area);
            {
                const spread = try gpa.alloc(f32, n * n);
                defer gpa.free(spread);
                flow.accumulateSpread(order, filled, n, spread);
                for (0..m) |k| for (0..m) |i| {
                    var most: f32 = 0;
                    for (0..3) |dk| for (0..3) |di| {
                        most = @max(most, spread[@min(n - 1, (2 * k + dk) -| 1) * n + @min(n - 1, (2 * i + di) -| 1)]);
                    };
                    area_m[k * m + i] = most * spacing * spacing;
                };
            }
            const chan = try gpa.alloc(u32, n * n);
            defer gpa.free(chan);
            const dist = try gpa.alloc(f32, n * n);
            defer gpa.free(dist);
            const vp: valleys.Params = .{};
            valleys.channels(order, rcv, area, n, spacing, vp, chan, dist);
            valleys.flatten(h, filled, chan, dist, area, n, spacing, vp);
            for (0..m) |k| for (0..m) |i| {
                const c = (2 * k) * n + 2 * i;
                hand_m[k * m + i] = if (chan[c] == valleys.none) 1e9 else h[c] - filled[chan[c]];
                valley_m[k * m + i] = if (chan[c] == valleys.none) 1e9 else dist[c];
            };
            Lap.lap(&out, io, &clock, 2);

            // 4. The stream, carved in.
            s = try stream.extract(gpa, h, n, spacing, rcv, area, water_params);
        }
        // The banks blend back to the terrain as it was before carving; `filled` is free to hold that copy.
        if (p.reference) {
            const site = @import("reserve.zig");
            stream.edgeDistance(filled, n, spacing, s, 420, 421);
            const extent: usize = @intFromFloat((site.centre[0] + 900 + p.size / 2) / spacing);
            const north: usize = @intFromFloat((site.centre[1] - 990 + p.size / 2) / spacing);
            const south: usize = @intFromFloat((site.centre[1] + 1580 + p.size / 2) / spacing);
            for (north..south) |z| for (0..extent) |x| {
                const wx = @as(f32, @floatFromInt(x)) * spacing - p.size / 2;
                const wz = @as(f32, @floatFromInt(z)) * spacing - p.size / 2;
                const j = z * n + x;
                h[j] = site.shape(h[j], wx, wz, filled[j]);
            };
            const original = try gpa.dupe(f32, h);
            defer gpa.free(original);
            site.weather(h, filled, n, spacing, original);
            try @import("overlook.zig").terrain(gpa, h, n, spacing);
        }
        @memcpy(filled, h);
        stream.carve(h, filled, n, spacing, s, water_params);
        // The water is levelled on the heights as the map stores them, so it holds on the ground the engine reads.
        for (h) |*v| v.* = ground_.stored(v.*);
        stream.water(h, n, spacing, -p.size / 2, s, water_params);
        out.samples = try gpa.alloc(u16, n * n);
        for (h, out.samples) |v, *q| q.* = ground_.encode(v);
    }
    errdefer s.deinit(gpa);
    errdefer gpa.free(out.samples);
    out.ground = try Ground.fromSamples(gpa, out.samples, n, spacing, -p.size / 2, ground_.scale, ground_.offset);
    errdefer out.ground.deinit(gpa);
    out.stream = s;
    out.water = try stream.Index.init(gpa, s, p.size, -p.size / 2);
    errdefer out.water.deinit(gpa);
    Lap.lap(&out, io, &clock, 3);

    // 5. Moisture and density maps.
    out.m = m;
    out.area = area_m;
    {
        var in = try density.Inputs.init(gpa, out.ground, area_m, hand_m, valley_m, s, seed);
        defer in.deinit(gpa);
        in.reference = p.reference;
        for (&out.maps) |*map| map.* = try gpa.alloc(u8, m * m);
        out.calibration = try density.build(gpa, in, p.targets, out.maps[density.kinds.len], out.maps[0..density.kinds.len]);
        cover.build(in, out.maps[0..density.kinds.len], out.maps[density.kinds.len], out.maps[density.kinds.len + 1 ..]);
    }

    Lap.lap(&out, io, &clock, 4);

    // 6. Placement.
    out.placed = try placement.place(gpa, .{ .size = p.size, .seed = seed, .ground = out.ground, .water = out.water, .maps = out.densityMaps(), .trees = out.requested_trees, .reference = p.reference, .mixed = p.forms[@backingInt(placement.Kind.beech)] != null, .tall = p.forms[@backingInt(placement.Kind.tall_tree)] != null });
    errdefer out.placed.deinit(gpa);
    Lap.lap(&out, io, &clock, 5);

    // 7. Regions.
    out.grid = try regions.group(gpa, out.placed, p.size, out.regionSide());
    errdefer out.grid.deinit(gpa);
    Lap.lap(&out, io, &clock, 6);

    // 8. The canopy, from the placement and the kinds' voxel forms.
    out.canopy = null;
    for (p.forms) |f| if (f != null) {
        out.canopy = try canopy.build(gpa, out.placed, out.ground, p.forms, m, spacing * map_factor, -p.size / 2);
        break;
    };
    Lap.lap(&out, io, &clock, 7);
    return out;
}

/// Bytes written per output, and one SHA-256 over every file's name, length and bytes in the order
/// written.
pub const Written = struct {
    digest: [32]u8,
    index: usize,
    height: usize,
    maps: [map_names.len]usize,
    /// Both canopy maps', 0 without them.
    canopy: usize,
    stream: usize,
    regions: usize,
};

pub fn write(gpa: std.mem.Allocator, io: std.Io, w: World, dir: std.Io.Dir) !Written {
    var result: Written = undefined;
    var sha: std.crypto.hash.sha2.Sha256 = .init(.{});
    const Out = struct {
        fn file(sha_: *std.crypto.hash.sha2.Sha256, io_: std.Io, d: std.Io.Dir, name: []const u8, bytes: []const u8) !usize {
            try d.writeFile(io_, .{ .sub_path = name, .data = bytes });
            sha_.update(name);
            var len: [8]u8 = undefined;
            std.mem.writeInt(u64, &len, bytes.len, .little);
            sha_.update(&len);
            sha_.update(bytes);
            return bytes.len;
        }
    };

    var totals: [placement.kind_count]u32 = @splat(0);
    for (w.placed.kinds) |k| totals[@backingInt(k)] += 1;
    var lo = std.math.inf(f32);
    var hi = -std.math.inf(f32);
    for (w.ground.h) |v| {
        lo = @min(lo, v);
        hi = @max(hi, v);
    }
    const kind_names = comptime blk: {
        var names: [placement.kind_count][]const u8 = undefined;
        for (std.enums.values(placement.Kind), 0..) |k, i| names[i] = @tagName(k);
        break :blk names;
    };
    var densest: u32 = 0;
    const k = placement.kind_count;
    const sizes = try gpa.alloc(u32, w.grid.side * w.grid.side);
    defer gpa.free(sizes);
    for (sizes, 0..) |*size, i| {
        size.* = w.grid.starts[(i + 1) * k] - w.grid.starts[i * k];
        densest = @max(densest, size.*);
    }
    const index_bytes = try format.writeIndex(gpa, .{
        .seed = w.seed,
        .size = w.size,
        .samples = @intCast(w.n),
        .spacing = spacing,
        .scale = ground_.scale,
        .offset = ground_.offset,
        .low = lo,
        .high = hi,
        .texels = @intCast(w.m),
        .map_spacing = spacing * map_factor,
        .maps = if (w.canopy == null) .of(&map_names) else .of(&(map_names ++ canopy.names)),
        .region_side = @intCast(w.regionSide()),
        .region_size = region_size,
        .densest = densest,
        .kinds = .of(&kind_names),
        .kind_totals = &totals,
        .region_counts = sizes,
    });
    defer gpa.free(index_bytes);
    result.index = try Out.file(&sha, io, dir, "index.bin", index_bytes);
    result.height = try Out.file(&sha, io, dir, "height.r16", std.mem.sliceAsBytes(w.samples));
    for (map_names, w.maps, &result.maps) |name, map, *bytes| {
        var buffer: [64]u8 = undefined;
        bytes.* = try Out.file(&sha, io, dir, try std.fmt.bufPrint(&buffer, "{s}.r8", .{name}), map);
    }
    result.canopy = 0;
    if (w.canopy) |c| for (canopy.names, [_][]const u8{ c.shape, c.look }) |name, map| {
        var buffer: [64]u8 = undefined;
        result.canopy += try Out.file(&sha, io, dir, try std.fmt.bufPrint(&buffer, "{s}.r8", .{name}), map);
    };
    const stream_bytes = try stream.encode(gpa, w.stream, -w.size / 2);
    defer gpa.free(stream_bytes);
    result.stream = try Out.file(&sha, io, dir, "stream.bin", stream_bytes);

    try dir.createDirPath(io, "regions");
    const region_dir = try dir.openDir(io, "regions", .{});
    defer region_dir.close(io);
    result.regions = 0;
    const side = w.regionSide();
    for (0..side * side) |i| {
        var counts: [placement.kind_count]u32 = undefined;
        const bytes = try format.writeRegion(gpa, w.grid.region(w.ground, i, &counts));
        defer gpa.free(bytes);
        var buffer: [32]u8 = undefined;
        result.regions += try Out.file(&sha, io, region_dir, try format.regionFileName(&buffer, i % side, i / side), bytes);
    }
    result.digest = sha.finalResult();
    return result;
}
