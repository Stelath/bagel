const std = @import("std");
const builtin = @import("builtin");

pub const shallow_waves = @import("shallow_waves.zig");
pub const waterfall_paths = @import("waterfall_paths.zig");

comptime {
    std.debug.assert(builtin.cpu.arch.endian() == .little);
}

pub const Error = error{
    BadWorldMagic,
    UnsupportedWorldVersion,
    WorldFileTruncated,
    WorldCountBeyondFile,
    WorldSizeMismatch,
};

pub const Index = struct {
    seed: u32,
    size: f32,
    samples: u32,
    spacing: f32,
    scale: f32,
    offset: f32,
    low: f32,
    high: f32,
    texels: u32,
    map_spacing: f32,
    maps: Names,
    region_side: u32,
    region_size: f32,
    densest: u32,
    kinds: Names,
    kind_totals: []align(1) const u32,
    region_counts: []align(1) const u32 = &.{},

    pub fn grid(x: Index) Grid {
        return .{ .side = x.texels, .spacing = x.map_spacing, .origin = -x.size / 2 };
    }
};

pub const index_magic = "BGWI";
pub const index_version = 3;

pub const Names = struct {
    count: u32,
    bytes: []const u8,

    pub fn of(comptime list: []const []const u8) Names {
        comptime var bytes: []const u8 = "";
        inline for (list) |s| bytes = bytes ++ [1]u8{s.len} ++ s;
        return .{ .count = list.len, .bytes = bytes };
    }

    pub fn get(n: Names, i: usize) []const u8 {
        std.debug.assert(i < n.count);
        var at: usize = 0;
        for (0..i) |_| at += 1 + @as(usize, n.bytes[at]);
        return n.bytes[at + 1 ..][0..n.bytes[at]];
    }
};

pub fn writeIndex(gpa: std.mem.Allocator, x: Index) ![]u8 {
    std.debug.assert(x.kinds.count == x.kind_totals.len);
    var bytes: std.Io.Writer.Allocating = .init(gpa);
    errdefer bytes.deinit();
    const w = &bytes.writer;
    try w.writeAll(index_magic);
    for ([_]u32{ if (x.region_counts.len == 0) 2 else index_version, x.seed, @bitCast(x.size), x.samples }) |v| try w.writeInt(u32, v, .little);
    for ([_]f32{ x.spacing, x.scale, x.offset, x.low, x.high }) |v| try w.writeInt(u32, @bitCast(v), .little);
    for ([_]u32{ x.texels, @bitCast(x.map_spacing), x.maps.count }) |v| try w.writeInt(u32, v, .little);
    try w.writeAll(x.maps.bytes);
    for ([_]u32{ x.region_side, @bitCast(x.region_size), x.densest, x.kinds.count }) |v| try w.writeInt(u32, v, .little);
    try w.writeAll(x.kinds.bytes);
    for (x.kind_totals) |t| try w.writeInt(u32, t, .little);
    if (x.region_counts.len != 0 and x.region_counts.len != @as(u64, x.region_side) * x.region_side) return error.WorldSizeMismatch;
    for (x.region_counts) |t| try w.writeInt(u32, t, .little);
    return bytes.toOwnedSlice();
}

pub fn readIndex(bytes: []const u8) Error!Index {
    var r: Cursor = .{ .bytes = bytes };
    const legacy = bytes.len >= 8 and std.mem.readInt(u32, bytes[4..8], .little) == 2;
    try r.header(index_magic, if (legacy) 2 else index_version);
    var x: Index = undefined;
    x.seed = try r.int();
    x.size = try r.float();
    x.samples = try r.int();
    x.spacing = try r.float();
    x.scale = try r.float();
    x.offset = try r.float();
    x.low = try r.float();
    x.high = try r.float();
    x.texels = try r.int();
    x.map_spacing = try r.float();
    x.maps = try r.names();
    x.region_side = try r.int();
    x.region_size = try r.float();
    x.densest = try r.int();
    x.kinds = try r.names();
    x.kind_totals = std.mem.bytesAsSlice(u32, try r.array(x.kinds.count, 4));
    x.region_counts = &.{};
    if (!legacy) {
        const n = std.math.mul(u32, x.region_side, x.region_side) catch return error.WorldCountBeyondFile;
        x.region_counts = std.mem.bytesAsSlice(u32, try r.array(n, 4));
        var total: u64 = 0;
        for (x.region_counts) |count| {
            if (count > x.densest) return error.WorldSizeMismatch;
            total += count;
        }
        for (x.kind_totals) |count| total = std.math.sub(u64, total, count) catch return error.WorldSizeMismatch;
        if (total != 0) return error.WorldSizeMismatch;
    }
    try r.end();
    if (!(x.size > 0 and x.size < std.math.inf(f32)) or x.samples < 2 or x.texels < 2 or x.region_side == 0 or
        @as(f32, @floatFromInt(x.samples)) * x.spacing != x.size or
        @as(f32, @floatFromInt(x.texels)) * x.map_spacing != x.size or
        @as(f32, @floatFromInt(x.region_side)) * x.region_size != x.size or
        !std.math.isFinite(x.scale) or !std.math.isFinite(x.offset)) return error.WorldSizeMismatch;
    return x;
}

pub const Ground = struct {
    n: usize,
    spacing: f32,
    origin: f32,
    h: []f32,

    pub fn fromSamples(gpa: std.mem.Allocator, samples: []const u16, n: usize, spacing: f32, origin: f32, scale: f32, offset: f32) !Ground {
        std.debug.assert(n >= 2 and samples.len == n * n);
        const h = try gpa.alloc(f32, samples.len);
        for (samples, h) |s, *v| v.* = offset + @as(f32, @floatFromInt(s)) * scale;
        return .{ .n = n, .spacing = spacing, .origin = origin, .h = h };
    }

    pub fn read(gpa: std.mem.Allocator, x: Index, bytes: []const u8) (Error || std.mem.Allocator.Error)!Ground {
        const n: usize = x.samples;
        try exactLength(bytes, @as(u64, n) * n * 2);
        const h = try gpa.alloc(f32, n * n);
        for (h, 0..) |*v, i| v.* = x.offset + @as(f32, @floatFromInt(std.mem.readInt(u16, bytes[2 * i ..][0..2], .little))) * x.scale;
        return .{ .n = n, .spacing = x.spacing, .origin = -x.size / 2, .h = h };
    }

    pub fn deinit(g: Ground, gpa: std.mem.Allocator) void {
        gpa.free(g.h);
    }

    const Cell = struct { i: usize, tx: f32, tz: f32 };

    fn cell(g: Ground, x: f32, z: f32) Cell {
        const max: f32 = @floatFromInt(g.n - 1);
        const fx = std.math.clamp((x - g.origin) / g.spacing, 0, max);
        const fz = std.math.clamp((z - g.origin) / g.spacing, 0, max);
        const ix: usize = @min(@as(usize, @intFromFloat(fx)), g.n - 2);
        const iz: usize = @min(@as(usize, @intFromFloat(fz)), g.n - 2);
        return .{ .i = iz * g.n + ix, .tx = fx - @as(f32, @floatFromInt(ix)), .tz = fz - @as(f32, @floatFromInt(iz)) };
    }

    pub fn height(g: Ground, x: f32, z: f32) f32 {
        const c = g.cell(x, z);
        const h = g.h;
        const a = h[c.i] + (h[c.i + 1] - h[c.i]) * c.tx;
        const b = h[c.i + g.n] + (h[c.i + g.n + 1] - h[c.i + g.n]) * c.tx;
        return a + (b - a) * c.tz;
    }

    pub fn triangleHeight(g: Ground, x: f32, z: f32) f32 {
        const c = g.cell(x, z);
        const a = g.h[c.i];
        const b = g.h[c.i + 1];
        const d = g.h[c.i + g.n];
        const e = g.h[c.i + g.n + 1];
        return if (c.tz >= c.tx) a + (e - d) * c.tx + (d - a) * c.tz else a + (b - a) * c.tx + (e - b) * c.tz;
    }

    fn gradient(g: Ground, x: f32, z: f32) [2]f32 {
        const c = g.cell(x, z);
        const h = g.h;
        const dx0 = h[c.i + 1] - h[c.i];
        const dx1 = h[c.i + g.n + 1] - h[c.i + g.n];
        const dz0 = h[c.i + g.n] - h[c.i];
        const dz1 = h[c.i + g.n + 1] - h[c.i + 1];
        return .{ (dx0 + (dx1 - dx0) * c.tz) / g.spacing, (dz0 + (dz1 - dz0) * c.tx) / g.spacing };
    }

    pub fn slope(g: Ground, x: f32, z: f32) f32 {
        const d = g.gradient(x, z);
        return @sqrt(d[0] * d[0] + d[1] * d[1]);
    }

    pub fn normal(g: Ground, x: f32, z: f32) [3]f32 {
        const d = g.gradient(x, z);
        const s = 1 / @sqrt(d[0] * d[0] + 1 + d[1] * d[1]);
        return .{ -d[0] * s, s, -d[1] * s };
    }
};

pub const Grid = struct {
    side: usize = 0,
    spacing: f32 = 1,
    origin: f32 = 0,

    pub fn at(g: Grid, bytes: []const u8, x: f32, z: f32) f32 {
        if (bytes.len == 0) return 0;
        const end = @as(f32, @floatFromInt(g.side - 1)) - 0.001;
        const u = std.math.clamp((x - g.origin) / g.spacing, 0, end);
        const v = std.math.clamp((z - g.origin) / g.spacing, 0, end);
        const i = @as(usize, @intFromFloat(v)) * g.side + @as(usize, @intFromFloat(u));
        const s = u - @floor(u);
        const t = v - @floor(v);
        const b = bytes[i..];
        const top = std.math.lerp(@as(f32, @floatFromInt(b[0])), @as(f32, @floatFromInt(b[1])), s);
        const low = std.math.lerp(@as(f32, @floatFromInt(b[g.side])), @as(f32, @floatFromInt(b[g.side + 1])), s);
        return std.math.lerp(top, low, t) / 255;
    }

    pub fn nearest(g: Grid, x: f32, z: f32) ?usize {
        const i = @round((x - g.origin) / g.spacing);
        const k = @round((z - g.origin) / g.spacing);
        const end: f32 = @floatFromInt(g.side - 1);
        if (!(i >= 0 and k >= 0 and i <= end and k <= end)) return null;
        return @as(usize, @intFromFloat(k)) * g.side + @as(usize, @intFromFloat(i));
    }
};

pub fn readMap(x: Index, bytes: []const u8) Error![]const u8 {
    const m = @as(u64, x.texels) * x.texels;
    if (bytes.len != 4 * m and bytes.len != 16 * m) try exactLength(bytes, m);
    return bytes;
}

pub fn canopyCover(shape: []const u8, side: usize, i: usize) u8 {
    const stride = side * 8;
    const k = 8 * (i % side) + 2 * stride * (i / side) + 1;
    return @intCast((@as(u32, shape[k]) + shape[k + 4] + shape[k + stride] + shape[k + stride + 4]) / 4);
}

pub const canopy_height_unit = 0.25;

pub const Stream = struct {
    count: u32,
    bytes: []const u8,

    pub fn lines(s: Stream) Lines {
        return .{ .rest = s.bytes, .left = s.count };
    }

    pub const Lines = struct {
        rest: []const u8,
        left: u32,

        pub fn next(it: *Lines) ?StreamLine {
            if (it.left == 0) return null;
            it.left -= 1;
            const n = std.mem.readInt(u32, it.rest[0..4], .little);
            defer it.rest = it.rest[8 + n * @sizeOf(StreamPoint) ..];
            return .{
                .source_reach = @bitCast(std.mem.readInt(u32, it.rest[4..8], .little)),
                .points = std.mem.bytesAsSlice(StreamPoint, it.rest[8..][0 .. n * @sizeOf(StreamPoint)]),
            };
        }
    };
};

pub const StreamLine = struct {
    source_reach: f32,
    points: []align(1) const StreamPoint,
};

pub const StreamLevels = std.AutoHashMapUnmanaged([2]i32, f32);
pub const stream_level_side = 4;

pub const StreamPoint = extern struct {
    x: f32,
    z: f32,
    bed: f32,
    half_width: f32,
    level: f32 = 0,
    left: f32 = 0,
    right: f32 = 0,
};

comptime {
    std.debug.assert(@sizeOf(StreamPoint) == 28);
}

pub fn across(line: []align(1) const StreamPoint, k: usize) [2]f32 {
    const a = line[k -| 4];
    const b = line[@min(k + 4, line.len - 1)];
    const dx = b.x - a.x;
    const dz = b.z - a.z;
    const len = @sqrt(dx * dx + dz * dz);
    if (len == 0) return .{ 1, 0 };
    return .{ -dz / len, dx / len };
}

pub const stream_magic = "BGST";
pub const stream_version = 2;

pub fn writeStream(gpa: std.mem.Allocator, lines: []const []const StreamPoint, source_reaches: []const f32) ![]u8 {
    std.debug.assert(lines.len == source_reaches.len);
    var bytes: std.Io.Writer.Allocating = .init(gpa);
    errdefer bytes.deinit();
    const w = &bytes.writer;
    try w.writeAll(stream_magic);
    try w.writeInt(u32, stream_version, .little);
    try w.writeInt(u32, @intCast(lines.len), .little);
    for (lines, source_reaches) |line, reach| {
        try w.writeInt(u32, @intCast(line.len), .little);
        try w.writeInt(u32, @bitCast(reach), .little);
        for (line) |p| for ([7]f32{ p.x, p.z, p.bed, p.half_width, p.level, p.left, p.right }) |v| try w.writeInt(u32, @bitCast(v), .little);
    }
    return bytes.toOwnedSlice();
}

pub fn readStream(bytes: []const u8) Error!Stream {
    var r: Cursor = .{ .bytes = bytes };
    try r.header(stream_magic, stream_version);
    const count = try r.int();
    if (@as(u64, count) * 8 > bytes.len) return error.WorldCountBeyondFile;
    const start = r.at;
    for (0..count) |_| {
        const n = try r.int();
        _ = try r.float();
        _ = try r.array(n, @sizeOf(StreamPoint));
    }
    try r.end();
    return .{ .count = count, .bytes = bytes[start..] };
}

pub const Region = struct {
    x: u32,
    z: u32,
    min: [3]f32,
    max: [3]f32,
    counts: []align(1) const u32,
    instances: []align(1) const Instance,
};

pub const Instance = extern struct {
    position: [3]f32,
    scale: f32,
    rotation: [4]f32,
};

pub const region_magic = "BGRN";
pub const region_version = 2;
pub const region_header_size = 48;

comptime {
    std.debug.assert(@sizeOf(Instance) == 32);
}

pub fn regionFileName(buffer: []u8, x: usize, z: usize) ![]u8 {
    return std.fmt.bufPrint(buffer, region_file, .{ z, x });
}

pub const region_file = "r{d:0>2}_{d:0>2}.bin";

fn tableLen(kinds: u64) u64 {
    return (kinds + 3) / 4 * 4;
}

pub fn regionFileSize(kinds: u64, count: u64) u64 {
    return region_header_size + 4 * tableLen(kinds) + count * @sizeOf(Instance);
}

pub fn writeRegion(gpa: std.mem.Allocator, r: Region) ![]u8 {
    const bytes = try gpa.alloc(u8, @intCast(regionFileSize(r.counts.len, r.instances.len)));
    var w: std.Io.Writer = .fixed(bytes);
    try w.writeAll(region_magic);
    for ([_]u32{ region_version, r.x, r.z, @intCast(r.counts.len), @intCast(r.instances.len) }) |v| try w.writeInt(u32, v, .little);
    for (r.min ++ r.max) |v| try w.writeInt(u32, @bitCast(v), .little);
    for (0..tableLen(r.counts.len)) |k| try w.writeInt(u32, if (k < r.counts.len) r.counts[k] else 0, .little);
    for (r.instances) |inst| {
        for (inst.position ++ [1]f32{inst.scale} ++ inst.rotation) |v| try w.writeInt(u32, @bitCast(v), .little);
    }
    return bytes;
}

pub fn readRegion(bytes: []const u8) Error!Region {
    var r: Cursor = .{ .bytes = bytes };
    try r.header(region_magic, region_version);
    var out: Region = undefined;
    out.x = try r.int();
    out.z = try r.int();
    const kinds = try r.int();
    const total = try r.int();
    for (&out.min) |*v| v.* = try r.float();
    for (&out.max) |*v| v.* = try r.float();
    const table = std.mem.bytesAsSlice(u32, try r.array(tableLen(kinds), 4));
    out.instances = std.mem.bytesAsSlice(Instance, try r.array(total, @sizeOf(Instance)));
    try r.end();
    var sum: u64 = 0;
    for (table, 0..) |c, k| {
        if (k >= kinds and c != 0) return error.WorldSizeMismatch;
        sum += c;
    }
    if (sum != total) return error.WorldSizeMismatch;
    out.counts = table[0..kinds];
    return out;
}

fn exactLength(bytes: []const u8, want: u64) Error!void {
    if (bytes.len < want) return error.WorldFileTruncated;
    if (bytes.len > want) return error.WorldSizeMismatch;
}

const Cursor = struct {
    bytes: []const u8,
    at: usize = 0,

    fn take(r: *Cursor, n: u64) Error![]const u8 {
        if (n > r.bytes.len - r.at) return error.WorldFileTruncated;
        defer r.at += @intCast(n);
        return r.bytes[r.at..][0..@intCast(n)];
    }

    fn int(r: *Cursor) Error!u32 {
        return std.mem.readInt(u32, (try r.take(4))[0..4], .little);
    }

    fn float(r: *Cursor) Error!f32 {
        return @bitCast(try r.int());
    }

    fn array(r: *Cursor, count: u64, size: u64) Error![]const u8 {
        if (count * size > r.bytes.len) return error.WorldCountBeyondFile;
        return r.take(count * size);
    }

    fn header(r: *Cursor, magic: *const [4]u8, version: u32) Error!void {
        if (!std.mem.eql(u8, try r.take(4), magic)) return error.BadWorldMagic;
        if (try r.int() != version) return error.UnsupportedWorldVersion;
    }

    fn names(r: *Cursor) Error!Names {
        const count = try r.int();
        if (count > r.bytes.len) return error.WorldCountBeyondFile;
        const start = r.at;
        for (0..count) |_| _ = try r.take((try r.take(1))[0]);
        return .{ .count = count, .bytes = r.bytes[start..r.at] };
    }

    fn end(r: *Cursor) Error!void {
        if (r.at != r.bytes.len) return error.WorldSizeMismatch;
    }
};

const testing = std.testing;

fn expectCorruptions(read: anytype, good: []const u8, comptime corruptions: anytype) !void {
    const bad = try testing.allocator.dupe(u8, good);
    defer testing.allocator.free(bad);
    inline for (corruptions) |c| {
        @memcpy(bad, good);
        std.mem.writeInt(u32, bad[c[0]..][0..4], c[1], .little);
        try testing.expectError(c[2], read(bad));
    }
}

fn expectLengthChecks(read: anytype, good: []const u8) !void {
    for (0..good.len) |len| if (read(good[0..len])) |_| return error.TestUnexpectedResult else |err| switch (err) {
        error.WorldFileTruncated, error.WorldCountBeyondFile => {},
        else => return err,
    };
    try testing.expectError(error.WorldFileTruncated, read(good[0 .. good.len - 1]));
    const long = try std.mem.concat(testing.allocator, u8, &.{ good, &.{0} });
    defer testing.allocator.free(long);
    try testing.expectError(error.WorldSizeMismatch, read(long));
}

const test_index: Index = .{
    .seed = 7,
    .size = 2048,
    .samples = 1024,
    .spacing = 2,
    .scale = 0.01,
    .offset = 0,
    .low = 101.5,
    .high = 230.25,
    .texels = 512,
    .map_spacing = 4,
    .maps = .of(&.{ "density_grass", "moisture" }),
    .region_side = 8,
    .region_size = 256,
    .densest = 12,
    .kinds = .of(&.{ "broadleaf", "conifer", "rock" }),
    .kind_totals = &[_]u32{ 10, 0, 3 },
};

test "index round trip and corruptions" {
    const bytes = try writeIndex(testing.allocator, test_index);
    defer testing.allocator.free(bytes);
    const back = try readIndex(bytes);
    try testing.expectEqualDeep(test_index, back);
    try testing.expectEqualStrings("conifer", back.kinds.get(1));
    try testing.expectEqualStrings("moisture", back.maps.get(1));
    try expectLengthChecks(readIndex, bytes);
    const kinds_at = 4 * 13 + 1 + 13 + 1 + 8 + 4 * 3;
    try expectCorruptions(readIndex, bytes, .{
        .{ 0, 0x12345678, error.BadWorldMagic },
        .{ 4, 1, error.UnsupportedWorldVersion },
        .{ 4, 4, error.UnsupportedWorldVersion },
        .{ 4 * 12, 0xffff_ffff, error.WorldCountBeyondFile },
        .{ kinds_at, 0xffff_ffff, error.WorldCountBeyondFile },
        .{ 4 * 4, 1000, error.WorldSizeMismatch },
        .{ 4 * 3, @as(u32, @bitCast(std.math.nan(f32))), error.WorldSizeMismatch },
        .{ 4 * 10, 0, error.WorldSizeMismatch },
        .{ kinds_at - 12, 9, error.WorldSizeMismatch },
    });
}

test "readIndex at compile time, as the browser build's embedding runs it" {
    comptime {
        const bytes = "BGWI" ++ "\x02\x00\x00\x00" ++ "\x00\x00\x00\x00" ++ "\x00\x00\x00\x45" ++
            "\x02\x00\x00\x00" ++ "\x00\x00\x80\x44" ++
            "\x00\x00\x80\x3f" ++ "\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" ++
            "\x02\x00\x00\x00" ++ "\x00\x00\x80\x44" ++ "\x00\x00\x00\x00" ++
            "\x01\x00\x00\x00" ++ "\x00\x00\x00\x45" ++ "\x00\x00\x00\x00" ++
            "\x01\x00\x00\x00" ++ "\x01k" ++ "\x00\x00\x00\x00";
        const x = readIndex(bytes) catch unreachable;
        std.debug.assert(x.region_side == 1 and std.mem.eql(u8, x.kinds.get(0), "k"));
    }
}

test "small props follow both rendered triangles of a twisted quad" {
    const g = try Ground.fromSamples(testing.allocator, &.{ 0, 2, 4, 0 }, 2, 1, 0, 1, 0);
    defer g.deinit(testing.allocator);
    try testing.expectEqual(0, g.triangleHeight(0.5, 0.5));
    try testing.expectEqual(1, g.triangleHeight(0.75, 0.25));
    try testing.expectEqual(2, g.triangleHeight(0.25, 0.75));
    try testing.expectEqual(4, g.triangleHeight(-1, 2));
}

test "ground queries against stored values" {
    const samples = [_]u16{ 0, 100, 200, 300, 400, 500, 600, 700, 800 };
    const g = try Ground.fromSamples(testing.allocator, &samples, 3, 2, -3, 0.01, 0);
    defer g.deinit(testing.allocator);
    const Case = struct { x: f32, z: f32, h: f32 };
    for ([_]Case{
        .{ .x = -3, .z = -3, .h = 0 },
        .{ .x = 1, .z = 1, .h = 8 },
        .{ .x = -1, .z = 1, .h = 7 },
        .{ .x = -2, .z = -3, .h = 0.5 },
        .{ .x = 0, .z = 0, .h = 6 },
        .{ .x = -2.5, .z = -1.5, .h = 2.5 },
        .{ .x = 2, .z = 3, .h = 8 },
        .{ .x = -10, .z = 0.5, .h = 5.25 },
        .{ .x = 0.5, .z = -9, .h = 1.75 },
    }) |c| try testing.expectEqual(c.h, g.height(c.x, c.z));
    try testing.expectApproxEqAbs(@sqrt(@as(f32, 0.25 + 2.25)), g.slope(0, 0), 1e-6);
    const n = g.normal(0, 0);
    try testing.expectApproxEqAbs(@as(f32, 1), n[0] * n[0] + n[1] * n[1] + n[2] * n[2], 1e-6);
    try testing.expect(n[0] < 0 and n[2] < 0 and n[1] > 0);

    var x = test_index;
    x.samples = 3;
    x.spacing = 2048.0 / 3.0;
    const bytes = std.mem.sliceAsBytes(&samples);
    const shifted = try testing.allocator.alloc(u8, bytes.len + 1);
    defer testing.allocator.free(shifted);
    @memcpy(shifted[1..], bytes);
    const r = try Ground.read(testing.allocator, x, shifted[1..]);
    defer r.deinit(testing.allocator);
    try testing.expectEqualSlices(f32, g.h, r.h);
    try testing.expectError(error.WorldFileTruncated, Ground.read(testing.allocator, x, bytes[0 .. bytes.len - 1]));
    try testing.expectError(error.WorldSizeMismatch, Ground.read(testing.allocator, x, shifted));
}

test "map length" {
    var x = test_index;
    x.texels = 2;
    try testing.expectEqual(@as(usize, 4), (try readMap(x, "abcd")).len);
    try testing.expectEqual(@as(usize, 64), (try readMap(x, &(@as([64]u8, @splat(0))))).len);
    try testing.expectError(error.WorldFileTruncated, readMap(x, "abc"));
    try testing.expectError(error.WorldSizeMismatch, readMap(x, "abcde"));
}

test "stream round trip and corruptions" {
    const a = [_]StreamPoint{ .{ .x = 1, .z = 2, .bed = 3, .half_width = 0.5, .level = 3.3, .left = 1.5, .right = 2.25 }, .{ .x = 1.5, .z = 2, .bed = 2.9, .half_width = 0.6, .level = 3.2, .left = 9, .right = 0.75 } };
    const b = [_]StreamPoint{.{ .x = -4, .z = 0, .bed = 5, .half_width = 1, .level = 5.25, .left = 2, .right = 3 }};
    const reaches = [_]f32{ 3.5, 0, 9 };
    const bytes = try writeStream(testing.allocator, &.{ &a, &b, &.{} }, &reaches);
    defer testing.allocator.free(bytes);
    const s = try readStream(bytes);
    try testing.expectEqual(@as(usize, 120), bytes.len);
    try testing.expectEqual(@as(u32, 3), s.count);
    var lines = s.lines();
    for ([_][]const StreamPoint{ &a, &b, &.{} }, reaches) |want, reach| {
        const line = lines.next().?;
        try testing.expectEqual(reach, line.source_reach);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want), std.mem.sliceAsBytes(line.points));
    }
    try testing.expectEqual(null, lines.next());
    try expectLengthChecks(readStream, bytes);
    try expectCorruptions(readStream, bytes, .{
        .{ 0, 0, error.BadWorldMagic },
        .{ 4, 1, error.UnsupportedWorldVersion },
        .{ 4, 3, error.UnsupportedWorldVersion },
        .{ 8, 0xffff_ffff, error.WorldCountBeyondFile },
        .{ 8, 4, error.WorldFileTruncated },
        .{ 8, 2, error.WorldSizeMismatch },
        .{ 112, 0x1000_0000, error.WorldCountBeyondFile },
        .{ 112, 1, error.WorldFileTruncated },
    });
}

test "a stream point's section lies square to the line, to its right looking downstream" {
    var line: [12]StreamPoint = undefined;
    for (&line, 0..) |*p, i| p.* = if (i < 6) .{ .x = @floatFromInt(i), .z = 0, .bed = 0, .half_width = 1 } else .{ .x = 5, .z = @floatFromInt(i - 5), .bed = 0, .half_width = 1 };
    try testing.expectEqual([2]f32{ 0, 1 }, across(&line, 0));
    try testing.expectEqual([2]f32{ -1, 0 }, across(&line, 11));
    const mid = across(&line, 5);
    try testing.expectApproxEqAbs(@as(f32, -std.math.sqrt1_2), mid[0], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, std.math.sqrt1_2), mid[1], 1e-6);
    try testing.expectEqual([2]f32{ 1, 0 }, across(line[0..1], 0));
}

test "region round trip and corruptions" {
    const insts = [_]Instance{
        .{ .position = .{ 1, 2, 3 }, .scale = 1.5, .rotation = .{ 0, 0.6, 0, 0.8 } },
        .{ .position = .{ -4, 5, -6 }, .scale = 0.5, .rotation = .{ 0, -1, 0, 0 } },
    };
    const counts = [_]u32{ 1, 0, 1, 0, 0 };
    const r: Region = .{ .x = 3, .z = 17, .min = .{ -1, 0, -1 }, .max = .{ 1, 9, 1 }, .counts = &counts, .instances = &insts };
    const bytes = try writeRegion(testing.allocator, r);
    defer testing.allocator.free(bytes);
    try testing.expectEqual(region_header_size + 32 + 64, bytes.len);
    try testing.expectEqual(@as(u64, bytes.len), regionFileSize(5, 2));
    const back = try readRegion(bytes);
    try testing.expectEqualDeep(r, back);
    var name: [16]u8 = undefined;
    try testing.expectEqualStrings("r17_03.bin", try regionFileName(&name, 3, 17));
    try expectLengthChecks(readRegion, bytes);
    try expectCorruptions(readRegion, bytes, .{
        .{ 0, 0x4e524742 + 1, error.BadWorldMagic },
        .{ 4, 1, error.UnsupportedWorldVersion },
        .{ 16, 0xffff_ffff, error.WorldCountBeyondFile },
        .{ 16, 9, error.WorldFileTruncated },
        .{ 20, 0xffff_ffff, error.WorldCountBeyondFile },
        .{ 20, 3, error.WorldFileTruncated },
        .{ 20, 1, error.WorldSizeMismatch },
        .{ 48, 2, error.WorldSizeMismatch },
        .{ 48 + 4 * 6, 1, error.WorldSizeMismatch },
    });
}

test "per-region counts agree with the kind totals" {
    var x = test_index;
    var counts: [64]u32 = @splat(0);
    counts[0] = 12;
    counts[1] = 1;
    x.region_counts = &counts;
    const bytes = try writeIndex(testing.allocator, x);
    defer testing.allocator.free(bytes);
    try testing.expectEqualDeep(x, try readIndex(bytes));
    bytes[bytes.len - 4] = 1;
    try testing.expectError(error.WorldSizeMismatch, readIndex(bytes));
}

test {
    _ = waterfall_paths;
}
