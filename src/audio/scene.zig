const std = @import("std");
const math = @import("math");
const Ground = @import("world_format").Ground;
const mixer = @import("mixer.zig");
const air = @import("air.zig");
const Vec3 = math.Vec3;
const lerp = std.math.lerp;

pub const tick_frames = mixer.ramp;
pub const ticks_per_second = mixer.rate / tick_frames;
pub const level = 5.547 * 0.7;

pub const Conditions = struct { hour: f32, seconds: f64, wind_speed: f32, wind_direction: f32, rain: f32 = 0 };

pub const Wet = struct { depth: f32 = 0, soaked: f32 = 0 };

pub const Now = struct {
    at: u64,
    listener: mixer.Listener,
    height: f32,
    moved: f32,
    speed: f32,
    walking: bool,
    cut: bool,
    hour: f32,
    rain: f32,
    wind_speed: f32,
    along: Vec3,
    scroll: [2]f64,
    seconds: f64,

    pub fn tick(now: Now) u64 {
        return now.at / tick_frames;
    }
};

pub const Scene = struct {
    mixer: *mixer.Mixer,
    ground: Ground,
    now: Now = undefined,
    due: u64 = 0,
    last: ?struct { eye: Vec3, scroll: [2]f64, seconds: f64 } = null,
    speed: f32 = 0,
    prng: std.Random.DefaultPrng = .init(7419),

    pub fn init(m: *mixer.Mixer, ground: Ground) Scene {
        air.tune(m);
        return .{ .mixer = m, .ground = ground };
    }

    pub fn update(s: *Scene, position: Vec3, target: Vec3, at: Conditions, walking: bool, dt: f32, parts: anytype) void {
        const clock = s.mixer.clock.load(.acquire);
        s.due = @max(s.due, clock);
        const count = (clock + s.mixer.lead + tick_frames - 1 -| s.due) / tick_frames;
        if (count == 0) return;
        const blown_by = @as(f64, at.wind_speed) * at.seconds;
        const scroll = [2]f64{ blown_by * @cos(@as(f64, at.wind_direction)), blown_by * @sin(@as(f64, at.wind_direction)) };
        const cut = if (s.last) |l| math.length(position - l.eye) > if (walking) 2 else @max(12, 400 * dt) else true;
        if (cut) s.speed = 0;
        const from = if (cut) @TypeOf(s.last.?){ .eye = position, .scroll = scroll, .seconds = at.seconds } else s.last.?;
        const forward = target - position;
        const right = math.normalize(.{ -forward[2], 0, forward[0] });
        const moved = math.length(position - from.eye) / @as(f32, @floatFromInt(count));
        for (0..count) |i| {
            const t = @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(count));
            const eye = from.eye + (position - from.eye) * @as(Vec3, @splat(t));
            s.speed += 0.1 * (moved * ticks_per_second - s.speed);
            s.now = .{
                .at = s.due,
                .listener = .{ .position = eye, .right = right },
                .height = eye[1] - s.ground.height(eye[0], eye[2]),
                .moved = moved,
                .speed = s.speed,
                .walking = walking,
                .cut = cut,
                .hour = at.hour,
                .rain = at.rain,
                .wind_speed = at.wind_speed,
                .along = .{ @cos(at.wind_direction), 0, @sin(at.wind_direction) },
                .scroll = .{ lerp(from.scroll[0], scroll[0], t), lerp(from.scroll[1], scroll[1], t) },
                .seconds = lerp(from.seconds, at.seconds, t),
            };
            var heard: air.Heard = .{};
            inline for (parts) |part| if (comptime does(@TypeOf(part), "beds")) part.beds(s, &heard);
            s.mixer.levels(s.due, heard.levels(level));
            inline for (parts) |part| if (comptime does(@TypeOf(part), "sounds")) part.sounds(s);
            s.due += tick_frames;
        }
        s.last = .{ .eye = position, .scroll = scroll, .seconds = at.seconds };
    }

    fn does(comptime Part: type, comptime what: []const u8) bool {
        const P = @typeInfo(Part).pointer.child;
        if (!@hasDecl(P, "beds") and !@hasDecl(P, "sounds")) @compileError(@typeName(P) ++ " has neither beds nor sounds for the scene to call");
        return @hasDecl(P, what);
    }

    pub fn play(s: *Scene, sound: mixer.Sound, ears: mixer.Ears) void {
        var x = sound;
        x.noise *= level;
        x.tone *= level;
        s.mixer.play(s.now.at, x, ears);
    }

    pub fn send(s: *Scene, sound: mixer.Sound, at: Vec3, near: f32, hz: f32) void {
        const l = s.now.listener;
        var ears = l.hear(at, near);
        const keep = air.carry(hz, math.length(at - l.position)) * air.muffled(air.detour(s.ground, at, l.position), hz);
        for (&ears.gain) |*g| g.* *= keep;
        s.play(sound, ears);
    }

    pub fn random(s: *Scene) std.Random {
        return s.prng.random();
    }

    pub fn unit(s: *Scene) f32 {
        return s.random().float(f32);
    }

    pub fn between(s: *Scene, a: f32, b: f32) f32 {
        return lerp(a, b, s.unit());
    }

    pub fn seconds(s: *Scene, a: f32, b: f32) u64 {
        return @intFromFloat(s.between(a, b) * mixer.rate);
    }

    pub fn chance(s: *Scene, often: f32) bool {
        return s.unit() * ticks_per_second < often;
    }
};
