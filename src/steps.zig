//! The last steps of the picture, which a package may do in the engine's place (docs/packages.md). The other packages are
//! chosen by the build; these are chosen as the game starts, since one game runs on many graphics cards: the first in the game's
//! list that runs on the one there is. A game that lists none has none of this in it.

const gpu = @import("gpu.zig");
const packages = @import("packages");

/// For `rebuild`: the picture as drawn, smaller than the surface or as large, becomes a steady one of the surface's size, in
/// place of the engine's temporal anti-aliasing (src/render/taa.zig).
pub const rebuild: []const Step = packages.rebuild;

/// Every package that does a step.
pub const all: []const Step = rebuild;

/// What a package exports, under its own name, for the step it does.
pub const Step = struct {
    /// `Package.name`, for the log and `--upscaler`.
    name: []const u8,
    /// Vulkan: the extensions it cannot do without. Asked before there is an instance, with null for both, and again for the
    /// device's own before there is a device. Null if it cannot run. It is not opened where the driver lacks one.
    extensions: ?*const fn (instance: ?*anyopaque, physical: ?*anyopaque) ?[]const [*:0]const u8 = null,
    /// Makes ready to draw pictures like `picture`, within `frame`, or fails where it cannot run. Closed and opened again when
    /// the picture's sizes change.
    open: *const fn (device: *gpu.Device, frame: *gpu.Frame, picture: Picture) anyerror!*anyopaque,
    /// Writes `picture.output`.
    draw: *const fn (self: *anyopaque, frame: *gpu.Frame, picture: Picture) anyerror!void,
    /// The graphics card may still be at work on earlier frames: `Device.wait`.
    close: *const fn (self: *anyopaque, device: *gpu.Device) void,
};

/// A frame, as a step finds it. What it reads is sampled, what it writes is storage.
pub const Picture = struct {
    /// Light, linear and not yet exposed, `rgba16_float`, as large as `size`. Its alpha is the engine's own.
    color: gpu.Texture,
    /// 1 at the near plane, 0 at the sky, `depth32_float`.
    depth: gpu.Texture,
    /// From each pixel to where its surface was in the last frame, in pixels, y down, without the jitter, `rg16_float`.
    motion: gpu.Texture,
    /// `rgba16_float`, as large as `out`.
    output: gpu.Texture,
    size: [2]u32,
    out: [2]u32,
    /// Where the scene has gone from the pixels' centres this frame, in pixels, y down.
    jitter: [2]f32,
    /// Nothing before this frame counts: the camera has jumped.
    reset: bool,
    /// What the light is multiplied with before the tone curve: one pixel, `r32_float`.
    exposure: gpu.Texture,
    /// Metres. There is no far plane.
    near: f32,
    /// Radians, from top to bottom.
    fov_y: f32,
    /// Since the last frame.
    seconds: f32,
};
