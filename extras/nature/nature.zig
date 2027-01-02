const std = @import("std");
const land = @import("land.zig");
const elements = @import("elements.zig");
const shore = @import("shore.zig");

pub const Land = land.Land;
pub const Run = land.Run;
pub const Fall = land.Fall;
pub const streams = land.streams;
pub const Sea = shore.Sea;
pub const shores = shore.shores;

pub const Elements = elements.Elements;
pub const thunder = elements.thunder;

pub const birds = @import("birds.zig");
pub const Life = @import("life.zig").Life;

const audio = @import("audio");
const Vec3 = @import("math").Vec3;
const testing = std.testing;

const Plain = struct {
    const side = 256;
    grass: [side * side]u8,
    wood: [side * side]u8,
    crowns: [side * side]u8,
    heights: [side * side]f32,
    stream: [251]Run,
    breeze: f32,
    rain: f32,
    spare: [4096]u8,
    m: audio.Mixer,
    s: audio.Scene,
    land: Land,
    elements: Elements,
    life: Life,

    fn init(p: *Plain) !void {
        for (0..side * side) |i| p.grass[i] = if (i % side < side / 2) 255 else 0;
        for (&p.wood, p.grass) |*w, g| w.* = 255 - g;
        @memset(&p.crowns, 40);
        @memset(&p.heights, 0);
        for (&p.stream, 0..) |*r, i| r.* = .{ .at = .{ 0, 0, 4 * @as(f32, @floatFromInt(i)) - 500 }, .strength = 4, .riffle = 0.5 };
        p.breeze = 3;
        p.rain = 0;
        p.m.init();
        p.s = .init(&p.m, .{ .n = side, .spacing = 4, .origin = -512, .h = &p.heights });
        try p.lie(.{ .grid = .{ .side = side, .spacing = 4, .origin = -512 }, .grass = &p.grass, .cover = &p.wood, .crowns = &p.crowns, .runs = &p.stream });
    }

    fn lie(p: *Plain, around: Land) !void {
        p.land = around;
        var fixed: std.heap.FixedBufferAllocator = .init(&p.spare);
        p.elements = try .init(fixed.allocator(), &p.land);
        p.life = .{ .land = &p.land };
    }

    fn run(p: *Plain, out: []f32, fps: usize, from: Vec3, speed: f32) void {
        const frames = audio.rate / fps;
        p.m.lead = @intCast(frames);
        for (0..out.len / (2 * frames)) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(fps));
            const eye = from + Vec3{ speed * t, 0, 0 };
            p.s.update(eye, eye + Vec3{ 0, 0, -1 }, .{ .hour = 7, .seconds = t, .wind_speed = p.breeze, .wind_direction = 0, .rain = p.rain }, true, 1 / @as(f32, @floatFromInt(fps)), .{ &p.elements, &p.life });
            p.m.mix(out[2 * frames * i ..][0 .. 2 * frames]);
        }
    }
};

fn loudness(x: []const f32) [2]f32 {
    var e: [2]f32 = .{ 0, 0 };
    for (x, 0..) |v, i| e[i % 2] += v * v;
    return .{ @sqrt(2 * e[0] / @as(f32, @floatFromInt(x.len))), @sqrt(2 * e[1] / @as(f32, @floatFromInt(x.len))) };
}

test {
    _ = birds;
    _ = shore;
}

test "the frame rate changes nothing for a listener who stands still" {
    const p = try testing.allocator.create(Plain);
    defer testing.allocator.destroy(p);
    var first: [2 * 3 * audio.rate]f32 = undefined;
    var other: [first.len]f32 = undefined;
    for ([_]usize{ 60, 15, 30, 120 }) |fps| {
        try p.init();
        p.run(&other, fps, .{ -40, 1.7, 0 }, 0);
        if (fps == 60) first = other;
        var apart: f32 = 0;
        for (first, other) |a, b| apart = @max(apart, @abs(a - b));
        try testing.expect(apart < 0.01);

        try p.init();
        p.run(&other, fps, .{ -300, 1.7, 0 }, 1.5);
        for (other) |x| try testing.expect(std.math.isFinite(x));
        try testing.expectEqual(0, p.m.dropped.raw);
    }
}

test "the stream is on the side it is on and fades with distance" {
    const p = try testing.allocator.create(Plain);
    defer testing.allocator.destroy(p);
    var out: [3][2 * audio.rate]f32 = undefined;
    for (&out, [_]f32{ -6, 6, -200 }) |*o, x| {
        try p.init();
        p.breeze = 0;
        p.life.birds = @splat(.{ .caller = .{ .at = .{ x, 5, 0 }, .next = 1 << 60 } });
        p.run(o, 60, .{ x, 1.7, 0 }, 0);
    }
    const west = loudness(&out[0]);
    const east = loudness(&out[1]);
    try testing.expect(west[1] > 1.3 * west[0] and east[0] > 1.3 * east[1]);
    try testing.expect(west[1] > 2 * loudness(&out[2])[1]);
}

test "a fall to the right, the sea to the left, then rain and thunder: each is heard where and when it should be" {
    const p = try testing.allocator.create(Plain);
    defer testing.allocator.destroy(p);
    var out: [2 * audio.rate]f32 = undefined;
    const falls = [_]Fall{.{ .foot = .{ 10, 0, 0 }, .height = 8, .flow = 1 }};
    try p.init();
    for (&p.heights, 0..) |*h, i| h.* = 0.03 * (4 * @as(f32, @floatFromInt(i % Plain.side)) - 512 + 20);
    const edge = try shores(testing.allocator, p.s.ground, 0, 4);
    defer testing.allocator.free(edge);
    p.breeze = 0;
    try p.lie(.{ .falls = &falls, .shore = edge });
    p.run(&out, 60, .{ 0, 2.3, 0 }, 0);
    const fall = loudness(&out);
    try testing.expect(fall[1] > 1.5 * fall[0] and fall[0] > 1e-3);

    p.land.falls = &.{};
    p.land.sea = .{ .swell = 0.3 };
    p.run(&out, 60, .{ -14, 1.9, 0 }, 0);
    p.run(&out, 60, .{ -14, 1.9, 0 }, 0);
    const surf = loudness(&out);
    try testing.expect(surf[0] > 1.3 * surf[1] and surf[1] > 1e-3);
    p.s.now.seconds = 1;
    for ([_][3]f32{ .{ -25, 0.15, 1 }, .{ 0, 0, 0 } }) |want| {
        p.s.now.listener.position = .{ want[0], 2, 0 };
        const wet = p.land.wetness(&p.s);
        try testing.expect(wet.depth >= want[1] and (wet.depth > 0) == (want[0] < -19) and wet.soaked == want[2]);
    }

    p.land.sea = null;
    p.rain = 5;
    p.run(&out, 60, .{ 100, 5, 0 }, 0);
    const drizzle = loudness(&out);
    p.rain = 40;
    p.run(&out, 60, .{ 100, 5, 0 }, 0);
    try testing.expect(loudness(&out)[0] > 1.5 * drizzle[0]);

    p.rain = 0;
    p.run(&out, 60, .{ 100, 5, 0 }, 0);
    thunder(&p.s, .{ 100 + 340 * 2, 0, 0 });
    p.run(&out, 60, .{ 100, 5, 0 }, 0);
    const before = loudness(&out)[0];
    p.run(&out, 60, .{ 100, 5, 0 }, 0);
    p.run(&out, 60, .{ 100, 5, 0 }, 0);
    try testing.expect(loudness(&out)[0] > 10 * before);
    try testing.expectEqual(0, p.m.dropped.raw);
}
