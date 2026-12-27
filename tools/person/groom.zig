//! The file of a head of hair that was grown elsewhere, strand by strand: "BHAR", then 1, how many strands and how many points each
//! has, u32; for each strand its width at the root in metres and how pale it is among the others, 0 to 1, f32; and its points from
//! the root out, three i16 of 1/50 mm from the middle between the eyes. All little-endian.
const std = @import("std");
const vec = @import("material").space;
const hair = @import("hair.zig");
const V = vec.V;

const Strand = extern struct { wide: f32, tone: f32 };

pub const Groom = struct {
    strands: []align(1) const Strand,
    along: u32,
    points: []align(1) const [3]i16,

    pub fn read(bytes: []const u8) error{BadGroom}!Groom {
        if (bytes.len < 16 or !std.mem.eql(u8, bytes[0..8], "BHAR\x01\x00\x00\x00")) return error.BadGroom;
        const n: usize = std.mem.readInt(u32, bytes[8..12], .little);
        const along: usize = std.mem.readInt(u32, bytes[12..16], .little);
        if (along < 2 or along > most or n > 1 << 22 or bytes.len != 16 + n * (@sizeOf(Strand) + 6 * along)) return error.BadGroom;
        const g: Groom = .{ .strands = std.mem.bytesAsSlice(Strand, bytes[16..][0 .. n * @sizeOf(Strand)]), .along = @intCast(along), .points = std.mem.bytesAsSlice([3]i16, bytes[16 + n * @sizeOf(Strand) ..]) };
        for (g.strands) |s| if (!(s.wide > 0 and s.wide < 0.01 and s.tone >= 0 and s.tone <= 1)) return error.BadGroom;
        return g;
    }

    /// shortcut: all of it turns with the head, what lies on the shoulders too, until the file says what each end goes with.
    pub fn grow(g: Groom, to: hair.Grower) !void {
        var room: [most]V = undefined;
        for (g.strands, 0..) |s, i| {
            const points = room[0..g.along];
            for (points, g.points[i * g.along ..][0..g.along]) |*p, q| p.* = to.eyes + V{ @floatFromInt(q[0]), @floatFromInt(q[1]), @floatFromInt(q[2]) } / @as(V, @splat(50_000));
            const root = to.near.vertex(points[0]) orelse continue;
            to.covers(points[0..@min(g.along, 4)], s.wide, 1);
            const low = if (to.s.follows.len > 0) to.s.follows[root].at[0] else 0;
            try to.ribbon(.head, points, s.wide, to.s.normals[root], 0.35, .{ .tone = @min(s.tone, 0.999), .low = low });
        }
    }
};
const most = 64;

test "a groom's file" {
    var bytes: [16 + 8 + 12]u8 = @splat(0);
    bytes[0..8].* = "BHAR\x01\x00\x00\x00".*;
    bytes[8] = 1;
    bytes[12] = 2;
    std.mem.writeInt(u32, bytes[16..20], @bitCast(@as(f32, 0.0001)), .little);
    std.mem.writeInt(i16, bytes[34..36], -50, .little);
    const g: Groom = try .read(&bytes);
    try std.testing.expectEqual(2, g.points.len);
    try std.testing.expectEqual(-50, g.points[1][2]);
    try std.testing.expectError(error.BadGroom, Groom.read(bytes[0..35]));
    bytes[8] = 2;
    try std.testing.expectError(error.BadGroom, Groom.read(&bytes));
}
