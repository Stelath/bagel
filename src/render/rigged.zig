//! What moves somebody made by tools/person: the file `<name>.rig` beside the baked mesh. The mesh goes with the points of the
//! net it was made from, which are few enough to be moved by joints and by the shapes of a face every frame (rig.slang). It
//! all lies as the person was baked, in the mesh's own space.

const std = @import("std");

pub const magic = "BRIG".*;
pub const version: u32 = 2;

/// The model's joints. Arms and legs follow the same order: collar bone, shoulder, elbow, wrist and four for each finger from
/// the thumb on; hip, knee, ankle, ball of the foot.
pub const joints = 64;
pub const Bone = enum(u32) { hips = 0, belly = 1, waist = 2, chest = 3, neck = 4, head = 5, left_eye = 6, right_eye = 7, right_arm = 8, left_arm = 32, right_leg = 56, left_leg = 60, _ };

/// What a face can do, by the names OpenXR gives it, `l` its own left; then the chest's breath. 0 for not at all, 1 for all the way.
pub const Shape = enum(u16) {
    brow_lowerer_l,
    brow_lowerer_r,
    cheek_puff_l,
    cheek_puff_r,
    cheek_raiser_l,
    cheek_raiser_r,
    cheek_suck_l,
    cheek_suck_r,
    chin_raiser_b,
    chin_raiser_t,
    dimpler_l,
    dimpler_r,
    eyes_closed_l,
    eyes_closed_r,
    eyes_look_down_l,
    eyes_look_down_r,
    eyes_look_left_l,
    eyes_look_left_r,
    eyes_look_right_l,
    eyes_look_right_r,
    eyes_look_up_l,
    eyes_look_up_r,
    inner_brow_raiser_l,
    inner_brow_raiser_r,
    jaw_drop,
    jaw_sideways_left,
    jaw_sideways_right,
    jaw_thrust,
    lid_tightener_l,
    lid_tightener_r,
    lip_corner_depressor_l,
    lip_corner_depressor_r,
    lip_corner_puller_l,
    lip_corner_puller_r,
    lip_funneler_lb,
    lip_funneler_lt,
    lip_funneler_rb,
    lip_funneler_rt,
    lip_pressor_l,
    lip_pressor_r,
    lip_pucker_l,
    lip_pucker_r,
    lip_stretcher_l,
    lip_stretcher_r,
    lip_suck_lb,
    lip_suck_lt,
    lip_suck_rb,
    lip_suck_rt,
    lip_tightener_l,
    lip_tightener_r,
    lips_toward,
    lower_lip_depressor_l,
    lower_lip_depressor_r,
    mouth_left,
    mouth_right,
    nose_wrinkler_l,
    nose_wrinkler_r,
    outer_brow_raiser_l,
    outer_brow_raiser_r,
    upper_lid_raiser_l,
    upper_lid_raiser_r,
    upper_lip_raiser_l,
    upper_lip_raiser_r,
    tongue_out,
    tongue_left,
    tongue_right,
    tongue_up,
    tongue_down,
    breath,
};
pub const shapes = std.enums.values(Shape).len;

pub const Header = extern struct {
    magic: [4]u8 = magic,
    version: u32 = version,
    points: u32,
    deltas: u32,
    /// How many of the net's points hairs stand on: those have moves of their own, after the net's and the eyes', that turn a hair and
    /// do not draw it out.
    hairs: u32 = 0,
    joint: [joints]Joint,
    /// Left and right: the middle, then how far the white is from there.
    eyes: [2][4]f32,
};
/// Where it lies, the way he was turned there from standing, as rows, and the joint it hangs on, -1 for none.
pub const Joint = extern struct { place: [3]f32, parent: i32, turn: [9]f32 };

/// One of the net's points; 32 bytes, the layout the shader reads.
pub const Point = extern struct {
    rest: [3]f32,
    /// Of its deltas; they end where the next point's begin.
    first: u32,
    /// Points beside it, two across it one way and two the other.
    beside: [4]u16,
    bones: [4]u8,
    /// Of each bone, 255 together.
    shares: [4]u8,
};
/// Where a shape at 1 takes a point; 8 bytes, the layout the shader reads.
pub const Delta = extern struct { shape: u16, by: [3]f16 };

/// Slices into the file's bytes. `points` has one more than the header counts, which only ends the last one's deltas, and after it
/// one for each that hairs stand on, whose `first` is its number.
pub const Rig = struct {
    header: Header,
    points: []align(1) const Point,
    deltas: []align(1) const Delta,

    pub fn read(bytes: []const u8) error{InvalidRig}!Rig {
        if (bytes.len < @sizeOf(Header)) return error.InvalidRig;
        const h = std.mem.bytesToValue(Header, bytes[0..@sizeOf(Header)]);
        if (!std.mem.eql(u8, &h.magic, &magic) or h.version != version or h.points == 0 or @as(u64, h.points) + h.hairs > std.math.maxInt(u16) - 2) return error.InvalidRig;
        const points_end = @sizeOf(Header) + (@as(u64, h.points) + 1 + h.hairs) * @sizeOf(Point);
        if (bytes.len != points_end + @as(u64, h.deltas) * @sizeOf(Delta)) return error.InvalidRig;
        const rig: Rig = .{
            .header = h,
            .points = std.mem.bytesAsSlice(Point, bytes[@sizeOf(Header)..@intCast(points_end)]),
            .deltas = std.mem.bytesAsSlice(Delta, bytes[@intCast(points_end)..]),
        };
        for (h.joint, 0..) |j, i| if (j.parent < -1 or j.parent >= @as(i32, @intCast(i))) return error.InvalidRig;
        for (rig.points[0..h.points], rig.points[1..][0..h.points]) |p, next| {
            if (p.first > next.first) return error.InvalidRig;
            for (p.beside, p.bones) |b, bone| if (b >= h.points or bone >= joints) return error.InvalidRig;
        }
        if (rig.points[0].first != 0 or rig.points[h.points].first != h.deltas) return error.InvalidRig;
        for (rig.points[h.points + 1 ..]) |p| if (p.first >= h.points) return error.InvalidRig;
        for (rig.deltas) |d| if (d.shape >= shapes) return error.InvalidRig;
        return rig;
    }

    pub fn write(rig: Rig, gpa: std.mem.Allocator) ![]u8 {
        return std.mem.concat(gpa, u8, &.{ std.mem.asBytes(&rig.header), std.mem.sliceAsBytes(rig.points), std.mem.sliceAsBytes(rig.deltas) });
    }
};

/// A small one for tests: two points on two joints, the second a metre over the first, and one shape that moves the second.
pub const tiny: Rig = .{
    .header = .{ .points = 2, .deltas = 1, .eyes = @splat(.{ 0, 9, 0, 0.0146 }), .joint = blk: {
        var all: [joints]Joint = @splat(.{ .place = .{ 0, 1, 0 }, .parent = 0, .turn = .{ 1, 0, 0, 0, 1, 0, 0, 0, 1 } });
        all[0] = .{ .place = @splat(0), .parent = -1, .turn = .{ 1, 0, 0, 0, 1, 0, 0, 0, 1 } };
        break :blk all;
    } },
    .points = &.{
        .{ .rest = @splat(0), .first = 0, .beside = .{ 0, 1, 0, 1 }, .bones = @splat(0), .shares = .{ 255, 0, 0, 0 } },
        .{ .rest = .{ 0, 1, 0 }, .first = 0, .beside = .{ 0, 1, 0, 1 }, .bones = .{ 1, 0, 0, 0 }, .shares = .{ 255, 0, 0, 0 } },
        std.mem.zeroInit(Point, .{ .first = 1 }),
    },
    .deltas = &.{.{ .shape = @backingInt(Shape.jaw_drop), .by = .{ 0, -0.03, 0 } }},
};

test "a rig is read as it was written, and one cut short or out of bounds is refused" {
    const gpa = std.testing.allocator;
    const bytes = try tiny.write(gpa);
    defer gpa.free(bytes);
    const back = try Rig.read(bytes);
    try std.testing.expectEqual(tiny.header, back.header);
    try std.testing.expectEqual(tiny.deltas[0], back.deltas[0]);
    try std.testing.expectError(error.InvalidRig, Rig.read(bytes[0 .. bytes.len - 1]));
    // The first point's first bone.
    bytes[@sizeOf(Header) + @offsetOf(Point, "bones")] = joints;
    try std.testing.expectError(error.InvalidRig, Rig.read(bytes));
}
