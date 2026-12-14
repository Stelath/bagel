//! The public API a game imports as `@import("bagel")`.

pub const gpu = @import("gpu.zig");
/// Desktop only; the browser build never references it.
pub const platform = @import("platform/window.zig");
pub const name: []const u8 = @import("build_options").name;

/// Engine state handed to the game's `init` and `update`.
pub const App = struct {
    quit: bool = false,
};
