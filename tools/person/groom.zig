//! The file of a head of hair that was grown elsewhere, strand by strand: "BHAR", then version, how many strands and how many points each
//! has, u32; for each strand its width at the root in metres and how pale it is among the others, 0 to 1, f32; and its points from
//! the root out, three i16 of 1/50 mm from the middle between the eyes. All little-endian.
//! Version 1 stores a single tone. Version 2 uses those four bytes for tones at 0, 60, 120 and 180 mm, each a u8.
//! Version 3 spans -0.5 to 1.5 in the same four bytes for darker roots and lighter highlights.
const std = @import("std");
const vec = @import("material").space;
const hair = @import("hair.zig");
const V = vec.V;

const Strand = extern struct {
    wide: f32,
    tones: [4]u8,

    fn tone(s: Strand) f32 {
        return @bitCast(s.tones);
    }
};

pub const Groom = struct {
    graded: bool,
    strands: []align(1) const Strand,
    along: u32,
    points: []align(1) const [3]i16,

    pub fn version(bytes: []const u8) error{BadGroom}!u32 {
        if (bytes.len < 16 or !std.mem.eql(u8, bytes[0..4], "BHAR")) return error.BadGroom;
        const v = std.mem.readInt(u32, bytes[4..8], .little);
        if (v < 1 or v > 3) return error.BadGroom;
        return v;
    }

    pub fn read(bytes: []const u8) error{BadGroom}!Groom {
        const v = try version(bytes);
        const n: usize = std.mem.readInt(u32, bytes[8..12], .little);
        const along: usize = std.mem.readInt(u32, bytes[12..16], .little);
        if (along < 2 or along > most or n > 1 << 22 or bytes.len != 16 + n * (@sizeOf(Strand) + 6 * along)) return error.BadGroom;
        const g: Groom = .{ .graded = v >= 2, .strands = std.mem.bytesAsSlice(Strand, bytes[16..][0 .. n * @sizeOf(Strand)]), .along = @intCast(along), .points = std.mem.bytesAsSlice([3]i16, bytes[16 + n * @sizeOf(Strand) ..]) };
        for (g.strands) |s| if (!(s.wide > 0 and s.wide < 0.01 and (g.graded or (s.tone() >= 0 and s.tone() <= 1)))) return error.BadGroom;
        return g;
    }

    pub fn grow(g: Groom, to: hair.Grower, body: @import("surface.zig").Surface) !void {
        const shoulders = try hair.Near.of(to.mesh.gpa, body, 0.035);
        const style = to.look.hair;
        var room: [most]V = undefined;
        for (g.strands, 0..) |s, i| {
            const points = room[0..g.along];
            for (points, g.points[i * g.along ..][0..g.along]) |*p, q| p.* = to.eyes + V{ @floatFromInt(q[0]), @floatFromInt(q[1]), @floatFromInt(q[2]) } / @as(V, @splat(50_000));
            const root = to.near.vertex(points[0]) orelse continue;
            const normal = to.s.normals[root];
            const from = points[0];
            const lock = vec.noise((from - to.eyes) * vec.splat(42), @truncate(to.look.seed));
            // Older files start at the smoothed shell. Ease the strand down to the local scalp plane.
            const gap = vec.dot(from - to.s.points[root], normal);
            // A partial tuck leaves the locks nearest the forehead in front of the ear.
            const ahead = vec.smooth(-0.052, 0, from[2] - to.eyes[2] + 0.007 * lock);
            const tucked = style.tucks(from[0] - to.eyes[0], 2 * ahead - 1);
            const loose = !tucked and style.tucks(from[0] - to.eyes[0], -1);
            // At the leading edge of the parting some fine locks slip free of the sweep.
            const fringe = vec.smooth(0.0005, 0.005, from[2] - to.eyes[2] + 0.0015 * lock);
            const temple = tucked and from[1] < to.eyes[1] + 0.006 and from[2] > to.eyes[2] - 0.086;
            var low = to.s.follows[root].at[0];
            var held = false;
            const path = if (temple) points[0..@min(5, points.len)] else points;
            for (path, 0..) |*p, k| {
                const away = vec.length(p.* - from);
                if (@abs(gap) > 0.00004) p.* -= normal * vec.splat(gap * vec.smooth(0.012, 0, away));
                if (temple and k > 0) {
                    // Short hairs at the temple lie towards the ear, never across the lobe.
                    const down = V{ 0, -1, -0.2 + lock };
                    const tangent = vec.unit(down - normal * vec.splat(vec.dot(down, normal)));
                    const length = (0.004 + 0.003 * lock) * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(path.len - 1));
                    p.* = points[0] + (tangent + normal * vec.splat(0.10)) * vec.splat(length);
                } else if (k > 0) {
                    if (tucked) p.* = to.eyes + tuck(p.* - to.eyes, away, lock);
                    if (loose) {
                        const q = p.* - to.eyes;
                        p.* = to.eyes + vec.mix(sweep(q, away, lock), q, fringe);
                    }
                    const falls = vec.smooth(0.012, -0.12, p.*[1] - to.eyes[1]);
                    p.*[0] += style.wave * falls * 0.008 * @sin(44 * (p.*[1] - to.eyes[1]) + 6 * lock);
                }
                if (!held and p.*[1] < to.eyes[1] - 0.14) {
                    if (shoulders.vertex(p.*)) |anchor| {
                        low = @intCast(anchor);
                        held = true;
                    }
                }
            }
            // The scalp takes its shade from the actual roots, including gaps at the parting.
            to.painted[root] += s.wide * @min(vec.length(path[path.len - 1] - path[0]), 0.007);
            try to.ribbon(.head, path, s.wide, normal, 0.35, .{ .tone = if (g.graded) 0 else @min(s.tone(), 0.999), .low = low, .round = true, .tones = if (g.graded) s.tones else null });
        }
    }
};
const most = 64;

// Loose locks fan across the outside of the ear. Keep their depth order through the bend.
fn sweep(q: V, away: f32, lock: f32) V {
    const side = @abs(q[0]);
    const roll = vec.smooth(0.046, -0.025, q[1]) * vec.smooth(-0.194, -0.058, q[1]) * vec.smooth(0, 0.065, away);
    // Past the lobe the outer locks fall forward onto the neck.
    const drop = vec.smooth(-0.030, -0.087, q[1]);
    const z = std.math.lerp(q[2], -0.083 + 0.18 * q[2] + 0.008 * lock + drop * (0.034 + 0.010 * lock), roll);
    const ear = roll * vec.smooth(-0.038, -0.061, z) * vec.smooth(-0.09, -0.048, q[1]);
    // Locks outside the helix travel the longer arc.
    const outside = 0.004 * roll * vec.smooth(0.085, 0.108, side);
    return .{ q[0] + std.math.sign(q[0]) * (ear * @max(0.091 - side, 0) + outside), q[1], z };
}

fn tuck(q: V, away: f32, lock: f32) V {
    // Sweep back above the ear, then release the lock below the lobe.
    const weight = vec.smooth(0, 0.033, away) * vec.smooth(0.057, -0.012, q[1]) * vec.smooth(-0.17, -0.047, q[1]) * vec.smooth(0.038, 0.061, @abs(q[0]));
    const behind = -0.098 + 0.14 * q[2] + 0.006 * lock;
    const moved = @max(q[2] - behind, 0) * weight;
    const over = vec.smooth(0, 0.04, moved);
    const side = @abs(q[0]);
    const roll = vec.smooth(0.046, 0.002, q[1]) * vec.smooth(-0.085, -0.030, q[1]);
    const edge = 0.098 + 0.004 * lock;
    const across = @max(0, 0.081 - side) * over - 0.8 * weight * roll * @max(side - edge, 0);
    return q + V{ std.math.sign(q[0]) * across, 0.009 * over, -moved };
}

test "the tuck leaves roots and tips alone and passes behind the ear" {
    const style: @import("person.zig").Look.Hair = .{ .tucked = 1, .tuck_side = .left };
    try std.testing.expect(style.tucks(1, 0.2) and !style.tucks(-1, 0.2));
    const ear: V = .{ 0.078, -0.018, -0.062 };
    try std.testing.expectEqual(ear, tuck(ear, 0, 0));
    try std.testing.expect(tuck(ear, 0.1, 0)[2] < -0.1);
    const tip: V = .{ 0.095, -0.23, 0.01 };
    try std.testing.expectEqual(tip, tuck(tip, 0.4, 0));
    try std.testing.expectEqual(ear, sweep(ear, 0, 0));
    try std.testing.expectEqual(tip, sweep(tip, 0.4, 0));
    const lock = sweep(ear, 0.1, 0);
    try std.testing.expect(lock[0] >= 0.09 and lock[2] < sweep(.{ 0.078, -0.018, -0.04 }, 0.1, 0)[2]);
    try std.testing.expect(sweep(.{ 0.09, -0.087, -0.062 }, 0.14, 0)[2] > lock[2] + 0.02);
}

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
    bytes[4] = 2;
    bytes[20..24].* = @splat(255);
    try std.testing.expect((try Groom.read(&bytes)).graded);
    bytes[4] = 3;
    try std.testing.expect((try Groom.read(&bytes)).graded);
    bytes[4] = 4;
    try std.testing.expectError(error.BadGroom, Groom.read(&bytes));
    bytes[4] = 1;
    try std.testing.expectError(error.BadGroom, Groom.read(&bytes));
    bytes[20..24].* = @splat(0);
    bytes[8] = 2;
    try std.testing.expectError(error.BadGroom, Groom.read(&bytes));
}
