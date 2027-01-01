const std = @import("std");
const audio = @import("audio");
const math = @import("math");
const canopy_height_unit = @import("world_format").canopy_height_unit;
const Land = @import("land.zig").Land;
const Species = @import("birds.zig").Species;
const Seat = @import("birds.zig").Seat;
const wood = @import("birds.zig").wood;
const Scene = audio.Scene;
const Vec3 = math.Vec3;
const lerp = std.math.lerp;
const smooth = audio.air.smooth;
const tau = std.math.tau;

pub const Life = struct {
    land: *const Land,
    species: []const Species = &wood,
    pools: []const Vec3 = &.{},
    cicadas: bool = false,

    birds: [6]Bird = @splat(.{}),
    crickets: [4]Singer = @splat(.{}),
    drones: [3]Singer = @splat(.{}),
    frogs: [3]Singer = @splat(.{}),
    bees: [3]Singer = @splat(.{}),

    const Bird = struct { caller: ?audio.Caller = null, species: *const Species = undefined, voice: f32 = 1 };
    const Singer = struct { at: ?Vec3 = null, hz: f32 = 0, gap: f32 = 0, next: u64 = 0, left: u8 = 0 };

    pub fn sounds(n: *Life, s: *Scene) void {
        for (&n.birds, 0..) |*b, i| n.sing(s, b, i);
        for (&n.crickets, 0..) |*c, i| n.chirp(s, c, i);
        if (n.cicadas) for (&n.drones, 0..) |*c, i| n.drone(s, c, i);
        if (n.pools.len > 0) for (&n.frogs) |*c| n.croak(s, c);
        if (n.land.flowers.len > 0) for (&n.bees, 0..) |*c, i| n.buzz(s, c, i);
    }

    fn sing(n: *Life, s: *Scene, b: *Bird, i: usize) void {
        const now = &s.now;
        if (b.caller) |c| {
            const to = c.at - now.listener.position;
            if (to[0] * to[0] + to[2] * to[2] > 190 * 190) b.caller = null;
        }
        if (b.caller == null) {
            if (now.tick() % n.birds.len != i) return;
            const species = n.pick(s, null) orelse return;
            const at = n.seat(s, species.seat) orelse return;
            b.* = .{ .species = species, .voice = s.between(0.86, 1.16), .caller = .{ .at = at, .next = now.at + s.seconds(0.5, 9) } };
        }
        const c = &b.caller.?;
        if (now.at < c.next) return;
        if (c.note == 0) {
            if (now.rain > 8) {
                c.next = now.at + s.seconds(3, 8);
                return;
            }
            if (b.species.about(now.hour) < 0.05) b.species = n.pick(s, b.species.seat) orelse {
                c.next = now.at + s.seconds(3, 8);
                return;
            };
            c.turn = b.voice * s.between(0.96, 1.05);
            if (b.species.call.exact) c.turn = 1 + 0.4 * (c.turn - 1);
        }
        if (!c.speak(s, &b.species.call, 45)) return;
        c.next = now.at + @as(u64, @intFromFloat(s.between(3, 11) / @max(0.3, b.species.about(now.hour)) * audio.rate));
        if (s.unit() < 0.35) for (&n.birds) |*o| {
            if (o == b) continue;
            const other = if (o.caller) |*x| x else continue;
            if (o.species != b.species or other.note != 0) continue;
            other.next = now.at + s.seconds(0.7, 1.8);
            break;
        };
        if (s.unit() < 0.12) b.caller = null;
    }

    fn pick(n: *const Life, s: *Scene, from: ?Seat) ?*const Species {
        const hour = s.now.hour;
        var sum: f32 = 0;
        for (n.species) |*c| if (from == null or c.seat == from) {
            sum += c.about(hour);
        };
        if (sum < 0.05) return null;
        var left = s.unit() * sum;
        for (n.species) |*c| if (from == null or c.seat == from) {
            left -= c.about(hour);
            if (left < 0) return c;
        };
        return null;
    }

    fn seat(n: *const Life, s: *Scene, where: Seat) ?Vec3 {
        const eye = s.now.listener.position;
        switch (where) {
            .crown => return n.crown(s, eye, 15, 170),
            .sky => {
                const x = eye[0] + s.between(-120, 120);
                const z = eye[2] + s.between(-120, 120);
                if (n.land.grid.at(n.land.grass, x, z) < 0.5) return null;
                return .{ x, s.ground.height(x, z) + s.between(30, 70), z };
            },
            .water, .beach => {
                const sea = n.land.sea orelse return null;
                if (n.land.shore.len == 0) return null;
                for (0..12) |_| {
                    const c = &n.land.shore[s.random().uintLessThan(usize, n.land.shore.len)];
                    if (std.math.hypot(c.at[0] - eye[0], c.at[1] - eye[2]) > 150) continue;
                    if (where == .beach) return .{ c.at[0] - c.out[0] * 2, s.ground.height(c.at[0] - c.out[0] * 2, c.at[1] - c.out[1] * 2) + 0.3, c.at[1] - c.out[1] * 2 };
                    const out = s.between(-10, 70);
                    return .{ c.at[0] + c.out[0] * out, sea.level + s.between(6, 30), c.at[1] + c.out[1] * out };
                }
                return null;
            },
        }
    }

    fn crown(n: *const Life, s: *Scene, eye: Vec3, from: f32, to: f32) ?Vec3 {
        const land = n.land;
        if (land.cover.len == 0) return null;
        for (0..10) |_| {
            const a = tau * s.unit();
            const d = lerp(from, to, s.unit());
            const x = eye[0] + d * @cos(a);
            const z = eye[2] + d * @sin(a);
            const i = land.grid.nearest(x, z) orelse continue;
            const top = @as(f32, @floatFromInt(land.crowns[i])) * canopy_height_unit;
            if (land.cover[i] < 110 or top < 4) continue;
            return .{ x, s.ground.height(x, z) + 0.8 * top, z };
        }
        return null;
    }

    fn chirp(n: *const Life, s: *Scene, c: *Singer, i: usize) void {
        const now = &s.now;
        const dark = night(now.hour);
        const p = now.listener.position;
        if (c.at) |at| if (math.length(at - p) > 40) {
            c.at = null;
        };
        if (dark == 0 or now.height > 30 or now.rain > 1) return;
        const at = c.at orelse {
            if (now.tick() % 8 != i) return;
            const spot = n.growing(s, p, 6, 26, n.land.grass, 0.1) orelse return;
            c.* = .{ .at = spot, .hz = s.between(4200, 4900), .gap = s.between(0.36, 0.6), .next = now.at + s.seconds(0, 2) };
            return;
        };
        if (now.at < c.next) return;
        s.send(.{ .length = 0.115, .tone = 0.02 * dark, .pitch = @splat(c.hz), .shape = .{ .swell = 0.7 }, .beat = .{ 31, 0.5 } }, at, 7, c.hz);
        c.next = now.at + @as(u64, @intFromFloat(c.gap * s.between(0.96, 1.04) * audio.rate)) + if (s.unit() < 0.05) s.seconds(1, 5) else 0;
    }

    fn drone(n: *const Life, s: *Scene, c: *Singer, i: usize) void {
        const now = &s.now;
        const heat = smooth(10, 12, now.hour) * (1 - smooth(18, 19.5, now.hour));
        if (heat < 0.1 or now.rain > 0.5 or now.at < c.next or now.tick() % 8 != i) return;
        const at = n.crown(s, now.listener.position, 6, 70) orelse return;
        if (n.land.grid.at(n.land.conifer, at[0], at[2]) > 0.5) return;
        const length = s.between(5, 12);
        s.send(.{ .length = length, .noise = 0.014 * heat, .band = .of(s.between(3900, 4700), s.between(6500, 8500), 0), .shape = .{ .swell = 0.35 }, .beat = .{ s.between(80, 150), 0.45 } }, at, 14, 5500);
        c.next = now.at + @as(u64, @intFromFloat(length * s.between(0.7, 1.6) * audio.rate));
    }

    fn croak(n: *const Life, s: *Scene, c: *Singer) void {
        const now = &s.now;
        const dark = night(now.hour);
        if (dark < 0.3 or now.at < c.next) return;
        if (c.left == 0) {
            const pool = n.pools[s.random().uintLessThan(usize, n.pools.len)];
            c.next = now.at + s.seconds(0.1, 1);
            if (math.length(pool - now.listener.position) > 90) return;
            c.* = .{ .at = pool + Vec3{ s.between(-2, 2), 0.1, s.between(-2, 2) }, .hz = s.between(950, 1450), .gap = s.between(0.21, 0.3), .next = now.at + s.seconds(0.5, 6), .left = s.random().intRangeAtMost(u8, 5, 16) };
            return;
        }
        s.send(.{
            .length = 0.62 * c.gap,
            .tone = 0.022 * dark * s.between(0.8, 1),
            .pitch = .{ 0.88 * c.hz, c.hz, 0.97 * c.hz, 0, 0, 0 },
            .pitches = 3,
            .partials = .{ 0.55, 0.12, 0.05, 0, 0, 0 },
            .shape = .{ .swell = 0.8 },
            .beat = .{ 9.0 / c.gap, 0.48 },
            .echoes = true,
        }, c.at.?, 10, c.hz);
        c.left -= 1;
        c.next = now.at + if (c.left > 0) @as(u64, @intFromFloat(c.gap * s.between(0.97, 1.03) * audio.rate)) else s.seconds(2, 11);
    }

    fn buzz(n: *const Life, s: *Scene, c: *Singer, i: usize) void {
        const now = &s.now;
        if (now.at < c.next or now.height > 5 or now.rain > 0.2 or now.wind_speed > 10) return;
        if (now.hour < 7 or now.hour > 19) return;
        const l = now.listener;
        if (c.at) |at| if (math.length(at - l.position) > 9) {
            c.at = null;
        };
        const flowers = n.land.flowers;
        const from = c.at orelse {
            if (now.tick() % 8 != i) return;
            c.* = .{ .at = n.growing(s, l.position, 1.5, 6, flowers, 0.9) orelse return, .hz = if (s.unit() < 0.6) s.between(150, 195) else s.between(215, 250), .next = now.at + s.seconds(0, 5) };
            return;
        };
        const to = n.growing(s, from, 0.4, 3, flowers, 0.9) orelse return;
        const length = math.length(to - from) / s.between(0.8, 1.6) + 0.35;
        var x: audio.Sound = .{ .length = length, .tone = 0.011, .pitches = 6, .partials = .{ 0.75, 0.5, 0.34, 0.24, 0.15, 0.1 }, .shape = .{ .swell = 0.5 }, .beat = .{ s.between(9, 17), 0.12 } };
        for (&x.pitch, [_]f32{ 0.86, 1.03, 1, 0.98, 1.01, 0.88 }) |*hz, bend| hz.* = c.hz * bend * s.between(0.97, 1.03);
        var ears = l.hear(from, 1);
        ears.end = l.hear(to, 1).gain;
        s.play(x, ears);
        c.at = to;
        c.next = now.at + @as(u64, @intFromFloat(length * audio.rate)) + s.seconds(0.4, 3.5) + if (s.unit() < 0.2) s.seconds(3, 12) else 0;
    }

    fn growing(n: *const Life, s: *Scene, p: Vec3, from: f32, to: f32, what: []const u8, above: f32) ?Vec3 {
        const a = tau * s.unit();
        const d = s.between(from, to);
        const x = p[0] + d * @cos(a);
        const z = p[2] + d * @sin(a);
        if (n.land.grid.at(what, x, z) < 0.5) return null;
        return .{ x, s.ground.height(x, z) + above, z };
    }
};

fn night(hour: f32) f32 {
    return @max(smooth(18.6, 19.6, hour), 1 - smooth(4, 5, hour));
}
