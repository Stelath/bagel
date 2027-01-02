const std = @import("std");
const Vec3 = @import("math").Vec3;
const mixer = @import("mixer.zig");
const scene = @import("scene.zig");

pub const Note = struct {
    at: f32,
    length: f32,
    hz: [6]f32,
    pitches: u8,
    gain: f32,
    beat: f32 = 0,

    pub fn of(at: f32, length: f32, comptime hz: []const f32, gain: f32, beat: f32) Note {
        var n: Note = .{ .at = at, .length = length, .hz = @splat(0), .pitches = hz.len, .gain = gain, .beat = beat };
        @memcpy(n.hz[0..hz.len], hz);
        return n;
    }
};

pub const Call = struct {
    notes: []const Note,
    partials: [6]f32 = .{ 0.18, 0.045, 0, 0, 0, 0 },
    shape: mixer.Shape = .{ .swell = 1.4 },
    unsteady: bool = true,
    exact: bool = false,

    fn sound(c: *const Call, n: Note, turn: f32) mixer.Sound {
        var s: mixer.Sound = .{
            .length = n.length,
            .tone = n.gain,
            .pitch = n.hz,
            .pitches = n.pitches,
            .partials = c.partials,
            .unsteady = c.unsteady,
            .shape = c.shape,
            .beat = .{ n.beat, if (n.beat > 0) 0.28 else 0 },
            .echoes = true,
        };
        for (&s.pitch) |*hz| hz.* *= turn;
        return s;
    }
};

pub const Caller = struct {
    at: Vec3,
    turn: f32 = 1,
    note: usize = 0,
    next: u64 = 0,

    pub fn speak(c: *Caller, s: *scene.Scene, call: *const Call, near: f32) bool {
        const note = call.notes[c.note];
        if (c.note == 0 or call.exact or s.unit() > 0.13) {
            var x = call.sound(note, c.turn);
            x.length *= s.between(0.9, 1.15);
            x.tone *= s.between(0.7, 1);
            s.send(x, c.at, near, x.pitch[0]);
        }
        c.note += 1;
        if (c.note == call.notes.len) {
            c.note = 0;
            return true;
        }
        c.next = @max(c.next, s.now.at -| scene.tick_frames) + @as(u64, @intFromFloat((call.notes[c.note].at - note.at) * mixer.rate));
        return false;
    }
};
