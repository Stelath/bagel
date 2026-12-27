//! Desktop window, events and timing, on SDL3.

const std = @import("std");
pub const sdl = @import("sdl");
const Input = @import("input.zig").Input;

pub const Window = struct {
    /// Null without a window.
    handle: ?*sdl.SDL_Window,

    /// `size` is in window coordinates (points on macOS), not pixels. With a null `size` no window is made and
    /// SDL runs its offscreen video driver, so nothing reaches the screen or the window system and `pump`
    /// sees no events; for an offscreen `gpu.Device`.
    pub fn open(title: []const u8, size: ?[2]u32) !Window {
        var title_z: [256]u8 = undefined;
        const title_c = try std.fmt.bufPrintSentinel(&title_z, "{s}", .{title}, 0);
        if (size == null and !sdl.SDL_SetHint(sdl.SDL_HINT_VIDEO_DRIVER, "offscreen")) return fail("SDL_SetHint");
        if (!sdl.SDL_Init(sdl.SDL_INIT_VIDEO)) return fail("SDL_Init");
        errdefer sdl.SDL_Quit();
        const s = size orelse return .{ .handle = null };
        const flags: sdl.SDL_WindowFlags = sdl.SDL_WINDOW_RESIZABLE | switch (@import("build_options").gpu) {
            .metal => sdl.SDL_WINDOW_METAL,
            .vulkan => sdl.SDL_WINDOW_VULKAN,
            else => 0,
        };
        const handle = sdl.SDL_CreateWindow(title_c, @intCast(s[0]), @intCast(s[1]), flags) orelse return fail("SDL_CreateWindow");
        return .{ .handle = handle };
    }

    pub fn close(self: *Window) void {
        if (self.handle) |h| sdl.SDL_DestroyWindow(h);
        sdl.SDL_Quit();
    }

    /// Starts a frame of `input` and handles pending events into it. Returns false once the user closed the window or quit.
    pub fn pump(self: *Window, input: *Input) bool {
        _ = self;
        input.nextFrame();
        var open_ = true;
        var event: sdl.SDL_Event = undefined;
        while (sdl.SDL_PollEvent(&event)) switch (event.type) {
            sdl.SDL_EVENT_QUIT, sdl.SDL_EVENT_WINDOW_CLOSE_REQUESTED => open_ = false,
            // SDL releases held keys itself when the window loses focus.
            sdl.SDL_EVENT_KEY_DOWN, sdl.SDL_EVENT_KEY_UP => input.setKey(event.key.scancode, event.type == sdl.SDL_EVENT_KEY_DOWN),
            sdl.SDL_EVENT_MOUSE_BUTTON_DOWN, sdl.SDL_EVENT_MOUSE_BUTTON_UP => switch (event.button.button) {
                sdl.SDL_BUTTON_LEFT => input.setButton(.left, event.button.down),
                sdl.SDL_BUTTON_MIDDLE => input.setButton(.middle, event.button.down),
                sdl.SDL_BUTTON_RIGHT => input.setButton(.right, event.button.down),
                else => {},
            },
            sdl.SDL_EVENT_MOUSE_MOTION => input.moveMouse(event.motion.xrel, event.motion.yrel),
            sdl.SDL_EVENT_MOUSE_WHEEL => input.scroll(if (event.wheel.direction == sdl.SDL_MOUSEWHEEL_FLIPPED) -event.wheel.y else event.wheel.y),
            else => {},
        };
        return open_;
    }

    /// Size of the drawable area in pixels (larger than the window size on high-density screens).
    pub fn pixelSize(self: *const Window) [2]u32 {
        var w: c_int = 0;
        var h: c_int = 0;
        _ = sdl.SDL_GetWindowSizeInPixels(self.handle, &w, &h);
        return .{ @intCast(w), @intCast(h) };
    }
};

/// Monotonic time in nanoseconds.
pub fn now() u64 {
    return sdl.SDL_GetTicksNS();
}

/// Returns at once if `time` of `now` has passed.
pub fn sleepUntil(time: u64) void {
    sdl.SDL_DelayPrecise(time -| now());
}

fn fail(what: []const u8) error{Sdl} {
    std.log.err("{s}: {s}", .{ what, sdl.SDL_GetError() });
    return error.Sdl;
}
