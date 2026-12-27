//! The file of a face that is known, as match/solve.py writes it: "BFAC", 1 as a u32, the model's `model.face_numbers` f32 of who
//! somebody is and how the face is held, for each point of the head's net how far it lies from where these put it, three i16 of
//! 1/256 mm, and for each `Fold`, left and right, eight places in the model's image that it goes through, two f32 each, or none of
//! them a number where it was not seen. All little-endian.
const std = @import("std");
const model = @import("model.zig");
const V = @import("material").space.V;

/// Folds finer than the net, whose way over the face is this one's own, and the lower and upper edge of a brow.
pub const Fold = enum { crease, wing, lip_up, lip_low, corner, groove, ridge, brow_low, brow_up };
const Way = [8][2]f32;
const folds = std.enums.values(Fold).len;

pub const Face = struct {
    numbers: [model.face_numbers]f32,
    shifts: []align(1) const [3]i16,
    ways: [folds][2]Way,

    pub fn read(bytes: []const u8) error{BadFace}!Face {
        const numbers_end = 8 + 4 * model.face_numbers;
        const shifts_end = numbers_end + 6 * model.head_vertices;
        if (bytes.len != shifts_end + @sizeOf([folds][2]Way) or !std.mem.eql(u8, bytes[0..8], "BFAC\x01\x00\x00\x00")) return error.BadFace;
        var f: Face = .{ .numbers = undefined, .shifts = std.mem.bytesAsSlice([3]i16, bytes[numbers_end..shifts_end]), .ways = undefined };
        @memcpy(std.mem.sliceAsBytes(&f.numbers), bytes[8..numbers_end]);
        @memcpy(std.mem.asBytes(&f.ways), bytes[shifts_end..]);
        for (f.numbers) |n| if (!(@abs(n) < 20)) return error.BadFace;
        return f;
    }

    /// Metres.
    pub fn shift(f: Face, vertex: usize) V {
        const s = f.shifts[vertex];
        return V{ @floatFromInt(s[0]), @floatFromInt(s[1]), @floatFromInt(s[2]) } / @as(V, @splat(256_000));
    }

    /// `side` is 0 for the left.
    pub fn way(f: *const Face, fold: Fold, side: usize) ?*const Way {
        const w = &f.ways[@backingInt(fold)][side];
        for (w) |spot| for (spot) |x| if (!(x >= 0 and x <= 1)) return null;
        return w;
    }
};

test "a face's file" {
    const shifts_end = 8 + 4 * model.face_numbers + 6 * model.head_vertices;
    const size = shifts_end + folds * 2 * 8 * 2 * 4;
    var bytes: [size]u8 = @splat(0);
    bytes[0..8].* = "BFAC\x01\x00\x00\x00".*;
    std.mem.writeInt(u32, bytes[8..12], @bitCast(@as(f32, -1.5)), .little);
    std.mem.writeInt(i16, bytes[shifts_end - 2 ..][0..2], -256, .little);
    const f: Face = try .read(&bytes);
    try std.testing.expectEqual(-1.5, f.numbers[0]);
    try std.testing.expectEqual(V{ 0, 0, -0.001 }, f.shift(model.head_vertices - 1));
    try std.testing.expect(f.way(.brow_up, 0) != null);
    std.mem.writeInt(u32, bytes[size - 4 ..][0..4], @bitCast(std.math.nan(f32)), .little);
    const g: Face = try .read(&bytes);
    try std.testing.expect(g.way(.brow_up, 1) == null and g.way(.brow_up, 0) != null);
    try std.testing.expectError(error.BadFace, Face.read(bytes[0 .. size - 1]));
    bytes[4] = 2;
    try std.testing.expectError(error.BadFace, Face.read(&bytes));
}
