//! The parts of `@import("bagel")` that need no GPU, window or build options, for a game's own tests to import as it.

pub const audio = @import("audio/mixer.zig");
pub const math = @import("math/math.zig");
pub const world_format = @import("world_format");
pub const Environment = @import("render/environment.zig").Environment;
