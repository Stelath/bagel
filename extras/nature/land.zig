const std = @import("std");
const audio = @import("audio");
const format = @import("world_format");
const Vec3 = @import("math").Vec3;
const shore = @import("shore.zig");
const smooth = audio.air.smooth;

pub const Run = struct {
    at: Vec3,
    strength: f32,
    riffle: f32,
    width: f32 = 0,
};

pub const Fall = struct {
    foot: Vec3,
    height: f32,
    flow: f32,
    pool: f32 = 0,
};

pub const Land = struct {
    grid: format.Grid = .{},
    grass: []const u8 = &.{},
    sand: []const u8 = &.{},
    flowers: []const u8 = &.{},
    cover: []const u8 = &.{},
    conifer: []const u8 = &.{},
    crowns: []const u8 = &.{},
    runs: []const Run = &.{},
    falls: []const Fall = &.{},
    shore: []const shore.Shore = &.{},
    sea: ?shore.Sea = null,

    pub fn wetness(l: *const Land, s: *const audio.Scene) audio.Wet {
        const p = s.now.listener.position;
        const ground = s.ground.height(p[0], p[2]);
        for (l.runs) |r| {
            if (std.math.hypot(r.at[0] - p[0], r.at[2] - p[2]) < r.width / 2 and r.at[1] > ground) return .{ .depth = r.at[1] - ground, .soaked = 1 };
        }
        const sea = l.sea orelse return .{};
        const over = ground - sea.level;
        const wave = shore.wash(sea, s.now.seconds, p[0], p[2]);
        return .{ .depth = @max(0, wave.edge - over), .soaked = 1 - smooth(1.1 * wave.high, 1.1 * wave.high + 0.12, over) };
    }
};

pub fn streams(allocator: std.mem.Allocator, lines: []const format.StreamLine) !std.ArrayList(Run) {
    var out: std.ArrayList(Run) = .empty;
    errdefer out.deinit(allocator);
    const stride = 8;
    for (lines) |line| {
        var k: usize = stride;
        while (k < line.points.len) : (k += stride) {
            const p = line.points[k - stride];
            const q = line.points[k];
            const dx = q.x - p.x;
            const dz = q.z - p.z;
            const length = @sqrt(dx * dx + dz * dz);
            const riffle = smooth(0.02, 0.09, (p.level - q.level) / @max(length, 0.1));
            try out.append(allocator, .{ .at = .{ (p.x + q.x) / 2, (p.level + q.level) / 2, (p.z + q.z) / 2 }, .strength = length * @sqrt(q.half_width / 2) * (1.5 + 2.5 * riffle), .riffle = riffle, .width = 2 * q.half_width });
        }
    }
    return out;
}

