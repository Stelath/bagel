//! The birds: whose voice, what it sings, when and where it sits. Notes are pitches in time; nature.zig sings them.

const std = @import("std");
const mixer = @import("mixer.zig");
const smooth = @import("air.zig").smooth;

pub const Note = struct {
    /// Seconds from the phrase's start.
    at: f32,
    length: f32,
    hz: [6]f32,
    pitches: u8,
    gain: f32,
    beat: f32 = 0,

    fn of(at: f32, length: f32, comptime hz: []const f32, gain: f32, beat: f32) Note {
        var n: Note = .{ .at = at, .length = length, .hz = @splat(0), .pitches = hz.len, .gain = gain, .beat = beat };
        @memcpy(n.hz[0..hz.len], hz);
        return n;
    }
};

/// Where a bird sings from.
pub const Seat = enum { crown, sky, water, beach };

/// The first six stand for a warbler, a wren, a tit, a chaffinch, a wood pigeon and an owl; then a blackbird, a cuckoo
/// and a woodpecker; a lark; and by the sea a gull's long call and its mew, an oystercatcher and a sandpiper.
pub const Call = enum {
    song,
    trill,
    seesaw,
    tumble,
    dove,
    owl,
    flute,
    cuckoo,
    drum,
    lark,
    gull,
    mew,
    piper,
    sandpiper,

    pub const wood = [_]Call{ .song, .trill, .seesaw, .tumble, .dove, .owl };

    pub fn seat(c: Call) Seat {
        return switch (c) {
            .lark => .sky,
            .gull, .mew => .water,
            .piper, .sandpiper => .beach,
            else => .crown,
        };
    }

    /// Whether every one of them has nearly the same voice.
    pub fn steady(c: Call) bool {
        return switch (c) {
            .dove, .owl, .cuckoo, .drum => true,
            else => false,
        };
    }

    /// `n` as it sounds, `turn` times as high.
    pub fn sound(c: Call, n: Note, turn: f32) mixer.Sound {
        var s: mixer.Sound = .{
            .length = n.length,
            .tone = n.gain,
            .pitch = n.hz,
            .pitches = n.pitches,
            .partials = switch (c) {
                // Most of a gull's voice lies in its harmonics around 2 and 3 kHz.
                .gull, .mew => .{ 1.1, 0.9, 0.5, 0.22, 0.12, 0.05 },
                .piper => .{ 0.3, 0.12, 0, 0, 0, 0 },
                .cuckoo => .{ 0.05, 0, 0, 0, 0, 0 },
                .drum => .{ 0.5, 0.3, 0, 0, 0, 0 },
                else => .{ 0.18, 0.045, 0, 0, 0, 0 },
            },
            .unsteady = c != .cuckoo and c != .drum,
            .shape = if (c == .drum) .{ .strike = .{ 0.0008, 130 } } else .{ .swell = if (c == .gull or c == .mew) 0.6 else 1.4 },
            .beat = .{ n.beat, if (n.beat > 0) 0.28 else 0 },
            .echoes = true,
        };
        for (&s.pitch) |*hz| hz.* *= turn;
        return s;
    }

    pub fn notes(c: Call) []const Note {
        // Comptime, so that the slices outlive the call.
        return switch (c) {
            .song => &comptime [_]Note{ .of(0, 0.14, &.{ 2490, 2920, 3830, 3290 }, 0.022, 0), .of(0.2, 0.09, &.{ 3200, 2990, 2390 }, 0.022, 0), .of(0.37, 0.235, &.{ 2660, 3270, 2880, 2280, 3100, 2470 }, 0.022, 21) },
            .trill => &comptime repeated(4, 0.107, 0.066, &.{&.{ 4450, 5100, 4700, 3950 }}, 0.011),
            .seesaw => &comptime repeated(8, 0.17, 0.11, &.{ &.{ 5250, 5350, 5200 }, &.{ 3950, 4020, 3900 } }, 0.012),
            .tumble => &comptime tumbling(),
            .dove => &comptime [_]Note{ .of(0, 0.19, &.{ 425, 512, 486, 451 }, 0.012, 6), .of(0.24, 0.40, &.{ 486, 585, 556, 515 }, 0.017, 6), .of(0.72, 0.265, &.{ 383, 461, 438, 406 }, 0.012, 6), .of(1.08, 0.22, &.{ 383, 461, 438, 406 }, 0.011, 6) },
            .owl => &comptime [_]Note{ .of(0, 0.62, &.{ 700, 800, 815, 770 }, 0.017, 0), .of(2.4, 0.13, &.{ 690, 740, 700 }, 0.009, 0), .of(2.75, 1.25, &.{ 760, 790, 805, 800, 780, 700 }, 0.016, 13) },
            // Slow round notes, then a thin squeaky end.
            .flute => &comptime [_]Note{ .of(0, 0.27, &.{ 1900, 2050, 2040, 1980 }, 0.020, 0), .of(0.33, 0.20, &.{ 2320, 2480, 2300 }, 0.019, 0), .of(0.58, 0.34, &.{ 1680, 1720, 2110, 2080, 1790 }, 0.021, 0), .of(1.02, 0.16, &.{ 2600, 2350, 2050 }, 0.018, 0), .of(1.24, 0.24, &.{ 1850, 2240, 2210, 1960 }, 0.018, 0), .of(1.56, 0.07, &.{ 4300, 5600, 4700 }, 0.006, 0), .of(1.66, 0.10, &.{ 6100, 4800, 6400, 5200 }, 0.005, 0) },
            .cuckoo => &comptime cuckoos(),
            .drum => &comptime repeated(15, 0.052, 0.045, &.{&.{ 1150, 1080 }}, 0.02),
            .lark => &comptime running(),
            .gull => &comptime long(),
            .mew => &comptime [_]Note{.of(0, 0.95, &.{ 620, 840, 900, 860, 790, 640 }, 0.010, 0)},
            .piper => &comptime piping(),
            .sandpiper => &comptime [_]Note{ .of(0, 0.13, &.{ 5300, 6100, 5700, 5000 }, 0.012, 0), .of(0.19, 0.09, &.{ 5700, 5500, 4800 }, 0.011, 0), .of(0.33, 0.085, &.{ 5600, 5300, 4700 }, 0.010, 0), .of(0.47, 0.08, &.{ 5450, 5200, 4600 }, 0.008, 0), .of(0.62, 0.08, &.{ 5300, 5050, 4500 }, 0.006, 0) },
        };
    }

    fn repeated(comptime count: usize, comptime gap: f32, comptime length: f32, comptime hz: []const []const f32, comptime gain: f32) [count]Note {
        var out: [count]Note = undefined;
        for (&out, 0..) |*n, i| n.* = .of(gap * @as(f32, @floatFromInt(i)), length, hz[i % hz.len], gain, 0);
        return out;
    }

    /// Down in quickening steps to a flourish.
    fn tumbling() [10]Note {
        var out: [10]Note = undefined;
        var at: f32 = 0;
        for (&out, 0..) |*n, i| {
            const hz = 4900 - 235 * @as(f32, @floatFromInt(i));
            n.* = .{ .at = at, .length = 0.075, .hz = .{ hz * 1.12, hz, hz * 0.86, 0, 0, 0 }, .pitches = 3, .gain = 0.015 };
            at += 0.135 - 0.006 * @as(f32, @floatFromInt(i));
        }
        out[9] = .{ .at = at, .length = 0.19, .hz = .{ 2700, 3900, 4300, 3100, 2500, 0 }, .pitches = 5, .gain = 0.018 };
        return out;
    }

    /// Its name, a falling third, four times.
    fn cuckoos() [8]Note {
        var out: [8]Note = undefined;
        for (&out, 0..) |*n, i| {
            const at = 1.25 * @as(f32, @floatFromInt(i / 2));
            n.* = if (i % 2 == 0) .of(at, 0.16, &.{ 640, 672, 668, 650 }, 0.016, 0) else .of(at + 0.34, 0.26, &.{ 520, 538, 536, 525 }, 0.014, 0);
        }
        return out;
    }

    /// Notes without a pause, no two groups alike.
    fn running() [56]Note {
        @setEvalBranchQuota(10_000);
        var rng: std.Random.SplitMix64 = .init(5);
        var out: [56]Note = undefined;
        var at: f32 = 0;
        var i: usize = 0;
        while (i < out.len) {
            // A group: one short figure over and over.
            const base = 2300 + 2700 * share(&rng);
            const bend = 0.75 + 0.6 * share(&rng);
            const length = 0.04 + 0.07 * share(&rng);
            const times = 2 + @as(usize, @intFromFloat(5 * share(&rng)));
            for (0..times) |_| {
                if (i == out.len) break;
                out[i] = .{ .at = at, .length = length, .hz = .{ base, base * (1 + bend) / 2, base * bend, 0, 0, 0 }, .pitches = 3, .gain = 0.010 };
                at += length * 1.25;
                i += 1;
            }
        }
        return out;
    }

    fn share(rng: *std.Random.SplitMix64) f32 {
        return @as(f32, @floatFromInt(rng.next() >> 40)) / (1 << 24);
    }

    /// Two drawn out, then a run of yelps that slow down again.
    fn long() [12]Note {
        var out: [12]Note = undefined;
        out[0] = .of(0, 0.34, &.{ 560, 760, 820, 700 }, 0.008, 0);
        out[1] = .of(0.52, 0.62, &.{ 700, 1080, 1120, 1060, 820 }, 0.012, 0);
        var at: f32 = 1.3;
        for (out[2..], 0..) |*n, i| {
            const k: f32 = @floatFromInt(i);
            const hz = 1130 - 22 * k;
            n.* = .{ .at = at, .length = 0.2, .hz = .{ hz * 0.66, hz, hz * 0.97, hz * 0.68, 0, 0 }, .pitches = 4, .gain = 0.013 - 0.0006 * k };
            at += 0.27 + 0.010 * k;
        }
        return out;
    }

    /// Sharp whistles that run together.
    fn piping() [9]Note {
        var out: [9]Note = undefined;
        var at: f32 = 0;
        for (&out, 0..) |*n, i| {
            const k: f32 = @floatFromInt(i);
            n.* = .of(at, 0.13 - 0.007 * k, &.{ 2350, 3250, 3100, 2300 }, 0.012, 0);
            at += 0.36 - 0.026 * k;
        }
        return out;
    }

    /// How much it is heard at an hour of the day, 0 to 1: most at dawn, least at midday, the owl by night.
    pub fn about(c: Call, hour: f32) f32 {
        const light = smooth(4, 5, hour) * (1 - smooth(19.3, 20.6, hour));
        const early = 1 - 0.45 * smooth(8, 12, hour) + 0.25 * smooth(16, 18.5, hour);
        return switch (c) {
            .song, .tumble => light * early * (1 - 0.7 * smooth(18.7, 19.6, hour)),
            .trill, .seesaw => 0.8 * light * early * (1 - smooth(18.3, 19.2, hour)),
            .dove => 0.35 * light * (1 + smooth(16.5, 18.5, hour)),
            .owl => 0.8 * @max(smooth(18.7, 19.7, hour), 1 - smooth(4, 5, hour)),
            // Sings into the dusk.
            .flute => light * early,
            .cuckoo, .drum => 0.25 * light * early,
            .lark => 0.9 * light * (1 - smooth(18, 19, hour)),
            .gull => 0.35 * light,
            .mew => 0.6 * light,
            .piper => 0.5 * light,
            .sandpiper => 0.45 * light,
        };
    }
};

test "someone sings by day, the owl at night" {
    const testing = std.testing;
    try testing.expect(Call.song.about(6) > 0.9 and Call.song.about(13) > 0.4 and Call.song.about(23) == 0);
    try testing.expect(Call.owl.about(13) == 0 and Call.owl.about(23) > 0.5);
    for (std.enums.values(Call)) |c| {
        var last: f32 = -1;
        for (c.notes()) |n| {
            try testing.expect(n.at > last);
            last = n.at;
            for (n.hz[0..n.pitches]) |hz| try testing.expect(hz > 300 and hz < 6500);
        }
    }
}
