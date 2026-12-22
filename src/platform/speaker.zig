//! The desktop's sound output: SDL's default device pulls from a `Mixer` on a thread of SDL's own.

const std = @import("std");
const sdl = @import("sdl");
const mixer = @import("../audio/mixer.zig");

pub const Speaker = struct {
    stream: *sdl.SDL_AudioStream,

    /// Starts playing `m`, which must outlive the speaker. Null, with a line in the log, where there is no device.
    pub fn open(m: *mixer.Mixer) ?Speaker {
        const spec: sdl.SDL_AudioSpec = .{ .format = sdl.SDL_AUDIO_F32, .channels = 2, .freq = mixer.rate };
        // `Window.close` shuts the subsystem down with the rest of SDL.
        if (sdl.SDL_InitSubSystem(sdl.SDL_INIT_AUDIO)) {
            if (sdl.SDL_OpenAudioDeviceStream(sdl.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, pull, m)) |stream| {
                if (sdl.SDL_ResumeAudioStreamDevice(stream)) return .{ .stream = stream };
                sdl.SDL_DestroyAudioStream(stream);
            }
        }
        std.log.warn("no sound: {s}", .{sdl.SDL_GetError()});
        return null;
    }

    /// Returns once `m` is no longer read.
    pub fn close(s: Speaker) void {
        sdl.SDL_DestroyAudioStream(s.stream);
    }

    fn pull(m: ?*anyopaque, stream: ?*sdl.SDL_AudioStream, more: c_int, _: c_int) callconv(.c) void {
        var buffer: [2 * 256]f32 = undefined;
        var left: usize = @intCast(@max(more, 0));
        while (left > 0) {
            const part = buffer[0..@min(buffer.len, std.mem.alignForward(usize, left, 8) / 4)];
            @as(*mixer.Mixer, @ptrCast(@alignCast(m.?))).mix(part);
            if (!sdl.SDL_PutAudioStreamData(stream, part.ptr, @intCast(part.len * 4))) return;
            left -|= part.len * 4;
        }
    }
};
