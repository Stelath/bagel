//! The world's index file, `index.bin`: everything a reader needs to find and interpret the other
//! files, so nothing about a world is hard-coded in the engine. Little-endian:
//!
//! | Field | Type | Meaning |
//! |---|---|---|
//! | magic | 4 bytes | "BGWI" |
//! | version | u32 | 1 |
//! | seed | u32 | the seed the world was generated from |
//! | size | f32 | side of the square world in metres; it spans -size/2 to +size/2 on x and z, y up, north is -z |
//! | samples | u32 | height samples per side, n (height.r16, see ground.zig) |
//! | spacing | f32 | metres between height samples |
//! | scale, offset | f32, f32 | height in metres = offset + stored value * scale |
//! | low, high | f32, f32 | lowest and highest height in the map, metres |
//! | texels | u32 | texels per side of every map, m (see density.zig) |
//! | map spacing | f32 | metres between map texels |
//! | map count | u32 | then that many names; map `name` is the file `name.r8` |
//! | region side | u32 | regions per side (see regions.zig) |
//! | region size | f32 | metres per region side |
//! | kind count | u32 | then that many names, then that many u32: instances of each kind in the whole world |
//!
//! A name is a u8 length and that many bytes of UTF-8. A region file's kind k is the k-th name here,
//! so new kinds need no engine change. The stream is in `stream.bin` (see stream.zig).

const std = @import("std");

pub const magic = "BGWI";
pub const version = 1;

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
    maps: []const []const u8,
    region_side: u32,
    region_size: f32,
    kinds: []const []const u8,
    kind_totals: []const u32,
};

pub fn encode(gpa: std.mem.Allocator, x: Index) ![]u8 {
    std.debug.assert(x.kinds.len == x.kind_totals.len);
    var bytes: std.Io.Writer.Allocating = .init(gpa);
    errdefer bytes.deinit();
    const w = &bytes.writer;
    try w.writeAll(magic);
    try w.writeInt(u32, version, .little);
    try w.writeInt(u32, x.seed, .little);
    try float(w, x.size);
    try w.writeInt(u32, x.samples, .little);
    for ([_]f32{ x.spacing, x.scale, x.offset, x.low, x.high }) |v| try float(w, v);
    try w.writeInt(u32, x.texels, .little);
    try float(w, x.map_spacing);
    try names(w, x.maps);
    try w.writeInt(u32, x.region_side, .little);
    try float(w, x.region_size);
    try names(w, x.kinds);
    for (x.kind_totals) |t| try w.writeInt(u32, t, .little);
    return bytes.toOwnedSlice();
}

fn float(w: *std.Io.Writer, v: f32) !void {
    try w.writeInt(u32, @bitCast(v), .little);
}

fn names(w: *std.Io.Writer, list: []const []const u8) !void {
    try w.writeInt(u32, @intCast(list.len), .little);
    for (list) |s| {
        try w.writeInt(u8, @intCast(s.len), .little);
        try w.writeAll(s);
    }
}

/// Every slice in the result points into `arena`'s memory or `bytes`; free them with the arena.
pub fn decode(arena: std.mem.Allocator, bytes: []const u8) !Index {
    var r: std.Io.Reader = .fixed(bytes);
    if (!std.mem.eql(u8, try r.take(4), magic)) return error.BadIndex;
    if (try r.takeInt(u32, .little) != version) return error.BadIndex;
    var x: Index = undefined;
    x.seed = try r.takeInt(u32, .little);
    x.size = try takeFloat(&r);
    x.samples = try r.takeInt(u32, .little);
    x.spacing = try takeFloat(&r);
    x.scale = try takeFloat(&r);
    x.offset = try takeFloat(&r);
    x.low = try takeFloat(&r);
    x.high = try takeFloat(&r);
    x.texels = try r.takeInt(u32, .little);
    x.map_spacing = try takeFloat(&r);
    x.maps = try takeNames(arena, &r);
    x.region_side = try r.takeInt(u32, .little);
    x.region_size = try takeFloat(&r);
    x.kinds = try takeNames(arena, &r);
    const totals = try arena.alloc(u32, x.kinds.len);
    for (totals) |*t| t.* = try r.takeInt(u32, .little);
    x.kind_totals = totals;
    if (r.seek != bytes.len) return error.BadIndex;
    return x;
}

fn takeFloat(r: *std.Io.Reader) !f32 {
    return @bitCast(try r.takeInt(u32, .little));
}

fn takeNames(arena: std.mem.Allocator, r: *std.Io.Reader) ![]const []const u8 {
    const count = try r.takeInt(u32, .little);
    if (count > 256) return error.BadIndex;
    const out = try arena.alloc([]const u8, count);
    for (out) |*s| s.* = try r.take(try r.takeInt(u8, .little));
    return out;
}

test "index round trip" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const x: Index = .{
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
        .maps = &.{ "density_grass", "moisture" },
        .region_side = 8,
        .region_size = 256,
        .kinds = &.{ "broadleaf", "conifer", "rock" },
        .kind_totals = &.{ 10, 0, 3 },
    };
    const bytes = try encode(a, x);
    const back = try decode(a, bytes);
    try std.testing.expectEqualDeep(x, back);
    try std.testing.expectError(error.EndOfStream, decode(a, bytes[0 .. bytes.len - 1]));
}
