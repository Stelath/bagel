const std = @import("std");
const audio = @import("audio");
const math = @import("math");
const format = @import("world_format");
const Scene = audio.Scene;
const lerp = std.math.lerp;
const smooth = audio.air.smooth;
const bubble = audio.drops.bubble;
const splats = audio.drops.splats;

pub const Footsteps = struct {
    grid: format.Grid = .{},
    grass: []const u8 = &.{},
    litter: []const u8 = &.{},
    gravel: []const u8 = &.{},
    rock: []const u8 = &.{},
    sand: []const u8 = &.{},
    shrubs: []const u8 = &.{},
    flowers: []const u8 = &.{},
    wet: *const fn (*const Scene) audio.Wet = dryGround,

    walked: f32 = 0,
    left_foot: bool = false,
    tall: [2]f32 = .{ 0, 0 },

    pub fn sounds(n: *Footsteps, s: *Scene) void {
        const now = &s.now;
        const at = now.listener.position;
        const low = std.math.clamp((45 - now.height) / 30, 0, 1);
        const share: f32 = if (now.at == 0) 1 else 0.1;
        for (&n.tall, [_][]const u8{ n.grass, n.flowers }) |*t, map| t.* += (low * n.grid.at(map, at[0], at[2]) - t.*) * share;
        if (now.cut) n.walked = 0;
        if (now.walking) n.walk(s);
        n.brush(s);
    }

    fn brush(n: *const Footsteps, s: *Scene) void {
        const now = &s.now;
        if (now.height >= 2.6 or now.speed <= 0.2) return;
        const p = now.listener.position;
        const shrubs = n.grid.at(n.shrubs, p[0], p[2]);
        const tall = n.tall[0] + n.tall[1];
        const pace = now.speed / 1.55;
        if (s.chance(@min(pace, 3) * (7 * tall + 11 * shrubs))) s.play(.{
            .length = s.between(0.2, 0.38),
            .noise = @sqrt(@min(pace, 3)) * lerp(0.003, 0.006, shrubs / (shrubs + tall + 0.01)) * s.between(0.6, 1.2),
            .band = .of(s.between(700, 1100), s.between(7000, 10_000), -0.4),
            .shape = .{ .swell = 2 },
            .echoes = true,
        }, .at(s.between(-0.8, 0.8), 1));
    }

    fn walk(n: *Footsteps, s: *Scene) void {
        const now = &s.now;
        if (now.moved == 0) {
            n.walked = 0.35;
            return;
        }
        n.walked += now.moved;
        const pace = std.math.clamp((now.speed - 1.55) / 2.85, 0, 1);
        const stride = lerp(0.71, 1.25, pace);
        if (n.walked < stride) return;
        n.walked = @mod(n.walked, stride);
        n.left_foot = !n.left_foot;
        const pan: f32 = if (n.left_foot) -0.16 else 0.16;
        const strength = s.between(0.63, 1.04) * lerp(1, 1.5, pace);
        const p = now.listener.position;
        var part = [5]f32{ n.grid.at(n.grass, p[0], p[2]), n.grid.at(n.litter, p[0], p[2]), n.grid.at(n.gravel, p[0], p[2]), n.grid.at(n.rock, p[0], p[2]), n.grid.at(n.sand, p[0], p[2]) };
        var sum: f32 = 0;
        for (part) |x| sum += x;
        if (sum > 0) {
            for (&part) |*x| x.* /= sum;
        } else part = .{ 1, 0, 0, 0, 0 };
        const grass, const litter, const gravel, const rock, const sand = part;
        const wet = n.wet(s);
        const hard = 1 + 1.2 * rock + 0.5 * sand * wet.soaked;
        const thump = strength * (1 - sand * (0.6 - 0.45 * wet.soaked)) * (1 - 0.6 * smooth(0, 0.12, wet.depth));
        for ([_][5]f32{ .{ 0, 0.048, 65, 160, 0.055 }, .{ 0.031, 0.016, 130, 400, 0.07 }, .{ 0.094, 0.013, 235, 830, 0.06 } }) |b| s.play(.{
            .length = 0.31,
            .after = 0.085 + b[0],
            .noise = b[1] * thump,
            .band = .of(b[2] * hard, b[3] * hard, -0.38),
            .shape = .{ .strike = .{ 0.006 / hard, hard / b[4] } },
            .echoes = true,
        }, .at(pan, 1));
        if (wet.depth > 0.01) return wade(s, pan, strength, wet.depth);
        const dry = 1 - 0.7 * rock - sand;
        if (dry > 0.05) for ([_][5]f32{ .{ 0, 0.245, 650, 7100, 0.012 }, .{ 0.138, 0.21, 940, 8200, 0.009 } }) |b| s.play(.{
            .length = b[1] * s.between(0.82, 1.24),
            .after = b[0],
            .noise = b[4] * strength * dry,
            .band = .of(b[2], b[3], -0.5),
            .shape = .{ .swell = 2 },
            .echoes = true,
        }, .at(pan, 1));
        if (sand > 0.1) tread(s, pan, strength * sand, wet.soaked);
        const cracks: usize = @intFromFloat(33 * (grass + gravel) + 58 * litter + 14 * rock);
        for (0..cracks) |i| {
            const after = 0.085 + s.between(-0.027, 0.195);
            const gain = s.between(0.006, 0.036) * (1 - 0.6 * grass) * strength;
            const ears: audio.Ears = .at(pan + s.between(-0.27, 0.27), 1);
            s.play(.{
                .length = s.between(0.004, 0.021),
                .after = after,
                .noise = gain,
                .band = .of(s.between(400, 2100), s.between(4100, 13_000), -0.33),
                .shape = .{ .strike = .{ 0.0003, s.between(230, 550) } },
                .echoes = true,
            }, ears);
            if (i % 4 == 0 and s.unit() < gravel + 0.5 * rock) s.play(.{
                .length = 0.015,
                .after = after,
                .tone = 1.7 * gain,
                .pitch = @splat(s.between(1100, 3900)),
                .shape = .{ .strike = .{ 0.0003, 600 } },
                .echoes = true,
            }, ears);
        }
    }
};

fn dryGround(_: *const Scene) audio.Wet {
    return .{};
}

fn tread(s: *Scene, pan: f32, strength: f32, soaked: f32) void {
    const dry = strength * (1 - soaked);
    if (dry > 0.05) {
        for ([_][5]f32{ .{ 0.05, 0.21, 500, 4200, 0.011 }, .{ 0.24, 0.26, 800, 6000, 0.010 } }) |b| s.play(.{
            .length = b[1] * s.between(0.85, 1.2),
            .after = b[0],
            .noise = b[4] * dry,
            .band = .of(b[2], b[3], -0.7),
            .shape = .{ .swell = 1.5 },
        }, .at(pan, 1));
        for (0..22) |_| s.play(.{
            .length = 0.006,
            .after = 0.06 + s.between(0, 0.36),
            .noise = s.between(0.002, 0.010) * dry,
            .band = splats[s.random().uintLessThan(usize, splats.len)],
            .shape = .{ .strike = .{ 0.0004, s.between(500, 900) } },
        }, .at(pan + s.between(-0.15, 0.15), 1));
    }
    const wet = strength * soaked;
    if (wet > 0.05) {
        s.play(.{ .length = 0.09, .after = 0.085, .noise = 0.040 * wet, .band = .of(260, 2600, -0.5), .shape = .{ .strike = .{ 0.002, s.between(45, 70) } } }, .at(pan, 1));
        s.play(.{ .length = 0.13, .after = 0.36, .noise = 0.010 * wet, .band = .of(900, 5200, -0.4), .shape = .{ .swell = 1.5 } }, .at(pan, 1));
        for (0..5) |_| {
            var x = bubble(s.between(700, 2400), s.between(0.004, 0.012) * wet);
            x.after = 0.34 + s.between(0, 0.12);
            s.play(x, .at(pan, 1));
        }
    }
}

fn wade(s: *Scene, pan: f32, strength: f32, depth: f32) void {
    const deep = smooth(0, 0.25, depth);
    s.play(.{ .length = 0.16, .after = 0.08, .noise = 0.05 * strength, .band = .of(lerp(700, 260, deep), 6000, -0.4), .shape = .{ .strike = .{ 0.003, lerp(45, 24, deep) } }, .echoes = true }, .at(pan, 1));
    s.play(.{ .length = s.between(0.3, 0.42), .after = 0.17, .noise = lerp(0.008, 0.02, deep) * strength, .band = .of(600, 7000, -0.4), .shape = .{ .swell = 1.4 }, .echoes = true }, .at(pan, 1));
    for (0..12 + @as(usize, @intFromFloat(20 * deep))) |i| {
        const under = i % 3 != 0;
        var x = bubble(if (under) lerp(s.between(700, 2600), s.between(300, 1300), deep) else s.between(1500, 5000), s.between(0.008, if (under) 0.045 else 0.02) * strength);
        x.after = if (under) 0.1 + s.between(0, 0.25) else 0.22 + s.between(0, 0.35);
        s.play(x, .at(pan + s.between(-0.3, 0.3), 1));
    }
}

const testing = std.testing;

test "as many steps are walked at any frame rate, and none in flight" {
    const m = try testing.allocator.create(audio.Mixer);
    defer testing.allocator.destroy(m);
    var heights: [4]f32 = @splat(0);
    const grass: [4]u8 = @splat(255);
    var out: [2 * audio.rate / 15]f32 = undefined;
    for ([_]usize{ 60, 15, 30, 120 }) |fps| for ([_]bool{ true, false }) |walking| {
        m.init();
        var s: Scene = .init(m, .{ .n = 2, .spacing = 1024, .origin = -512, .h = &heights });
        var steps: Footsteps = .{ .grid = .{ .side = 2, .spacing = 1024, .origin = -512 }, .grass = &grass };
        const frames = audio.rate / fps;
        const dt = 1 / @as(f32, @floatFromInt(fps));
        m.lead = @intCast(frames);
        for (0..3 * fps) |i| {
            const eye: math.Vec3 = .{ 1.5 * dt * @as(f32, @floatFromInt(i)) - 300, 1.7, 0 };
            s.update(eye, eye + math.Vec3{ 0, 0, -1 }, .{ .hour = 7, .seconds = 0, .wind_speed = 3, .wind_direction = 0 }, walking, dt, .{&steps});
            m.mix(out[0 .. 2 * frames]);
            for (out[0 .. 2 * frames]) |x| try testing.expect(std.math.isFinite(x));
        }
        const walked: f32 = if (walking) @mod(0.35 + 1.5 * (3 - dt), 0.71) else 0;
        try testing.expectApproxEqAbs(walked, steps.walked, 0.01);
        try testing.expectEqual(0, m.dropped.raw);
    };
}
