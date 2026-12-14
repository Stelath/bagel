//! Desktop window, events and timing, on SDL3.

const std = @import("std");
pub const sdl = @import("sdl");

pub const Window = struct {
    handle: *sdl.SDL_Window,

    pub fn open(title: []const u8) !Window {
        var title_z: [256]u8 = undefined;
        const title_c = try std.fmt.bufPrintSentinel(&title_z, "{s}", .{title}, 0);
        if (!sdl.SDL_Init(sdl.SDL_INIT_VIDEO)) return fail("SDL_Init");
        errdefer sdl.SDL_Quit();
        const flags: sdl.SDL_WindowFlags = switch (@import("build_options").gpu) {
            .metal => sdl.SDL_WINDOW_METAL,
            .vulkan => sdl.SDL_WINDOW_VULKAN,
            else => 0,
        };
        const handle = sdl.SDL_CreateWindow(title_c, 1280, 720, flags) orelse return fail("SDL_CreateWindow");
        return .{ .handle = handle };
    }

    pub fn close(self: *Window) void {
        sdl.SDL_DestroyWindow(self.handle);
        sdl.SDL_Quit();
    }

    /// Handles pending events. Returns false once the user closed the window or quit.
    pub fn pump(self: *Window) bool {
        _ = self;
        var open_ = true;
        var event: sdl.SDL_Event = undefined;
        while (sdl.SDL_PollEvent(&event)) switch (event.type) {
            sdl.SDL_EVENT_QUIT, sdl.SDL_EVENT_WINDOW_CLOSE_REQUESTED => open_ = false,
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

fn fail(what: []const u8) error{Sdl} {
    std.log.err("{s}: {s}", .{ what, sdl.SDL_GetError() });
    return error.Sdl;
}
