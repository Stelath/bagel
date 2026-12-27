//! The last steps of the picture, which a package may do in the engine's place (docs/packages.md). The other packages are
//! chosen by the build; these are chosen as the game starts, since one game runs on many graphics cards: the first in the game's
//! list that runs on the one there is. A game that lists none has none of this in it.

const std = @import("std");
const gpu = @import("gpu.zig");
const packages = @import("packages");

/// For `rebuild`: the picture as drawn, smaller than the surface or as large, becomes a steady one of the surface's size, in
/// place of the engine's temporal anti-aliasing (src/render/taa.zig).
pub const rebuild: []const Step = packages.rebuild;

/// For `between`: a picture to show between the last one drawn and this one (src/render/between.zig).
pub const between: []const Step = packages.between;

/// Every package that does a step.
pub const all: []const Step = rebuild ++ between;

/// Whether one of them takes raw light. Without, none of what follows from that is in the game.
pub const raw = for (rebuild) |s| {
    if (s.raw) break true;
} else false;

/// What a package exports, under its own name, for the step it does.
pub const Step = struct {
    /// `Package.name`, for the log and the command line.
    name: []const u8,
    /// For `rebuild`: takes the grain out of light by rays itself, as `Package.raw` says too. While it is the first of the
    /// game's list, that light comes as the rays find it, hardly shared between frames and not at all between pixels, and
    /// `Picture.guides` with it. Where the engine finds light without rays the grain is out of it already.
    raw: bool = false,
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
    /// For `rebuild` light, linear and not yet exposed, `rgba16_float`, as large as `size`; its alpha is the engine's own.
    /// For `between` the finished picture as it is shown, as large as `out`, before any interface is drawn over it.
    color: gpu.Texture,
    /// 1 at the near plane, 0 at the sky, `depth32_float`.
    depth: gpu.Texture,
    /// From each pixel to where its surface was in the last frame, in pixels, y down, without the jitter, `rg16_float`.
    motion: gpu.Texture,
    /// For `between`, if the glass bends `color`, which `depth` and `motion` are not: shaders/bent.slang's map, `rgba16_float`.
    bent: ?gpu.Texture = null,
    /// As large as `out`: `rgba16_float` for `rebuild`, `color`'s format for `between`.
    output: gpu.Texture,
    /// For a step with `raw`, and never null then.
    guides: ?Guides = null,
    size: [2]u32,
    out: [2]u32,
    /// Where the scene has gone from the pixels' centres this frame, in pixels, y down.
    jitter: [2]f32,
    /// Nothing before this frame counts: the camera has jumped.
    reset: bool,
    /// What the light is multiplied with before the tone curve: one pixel, `r32_float`. For `rebuild` alone.
    exposure: gpu.Texture,
    /// Metres. There is no far plane.
    near: f32,
    /// Radians, from top to bottom.
    fov_y: f32,
    /// Since the last frame.
    seconds: f32,
    /// Metres, in the world; then the camera's right, up and forward, each of length 1.
    eye: [3]f32,
    axes: [3][3]f32,
    /// From this frame's clip space to the last one's and back, without the jitter, one column after the other. y is up.
    to_last: [4][4]f32,
    from_last: [4][4]f32,
};

/// What the surface at each pixel makes of light, `rgba16_float` and as large as `color`. Water, falls, glass and panes have
/// none of their own: there it is what lies behind them.
pub const Guides = struct {
    /// rgb the share of light it scatters; 0.5 for the sky.
    diffuse: gpu.Texture,
    /// rgb the share it mirrors towards the eye, on average over all ways light comes; 0 for the sky.
    specular: gpu.Texture,
    /// xyz which way it faces in the world, of length 1 with its bumps, w how rough it is, from 0 to 1, whose square is GGX's
    /// alpha; 0 for the sky.
    normal: gpu.Texture,

    /// To draw them beside the scene.
    pub fn targets(g: Guides) [3]gpu.ColorTarget {
        return .{ .{ .texture = g.diffuse }, .{ .texture = g.specular }, .{ .texture = g.normal } };
    }
};

/// A package at work on pictures of one size.
pub const Open = struct {
    step: Step,
    self: *anyopaque,
    size: [2]u32,
    out: [2]u32,
    output: gpu.Texture,

    /// The first of `list` that runs here, ready for pictures like `picture`, whose `output` is made for it. Those that cannot
    /// run leave the list.
    pub fn first(list: *[]const Step, d: *gpu.Device, frame: *gpu.Frame, picture: *Picture, format: gpu.TextureFormat) !?Open {
        while (list.len > 0) : (list.* = list.*[1..]) {
            const step = list.*[0];
            // Drawn for another package, which has just turned out not to run: the next picture is for this one.
            if (step.raw and picture.guides == null) return null;
            if (@hasDecl(gpu.Device, "grants") and !d.grants(step.name)) continue;
            picture.output = try d.createTexture(.{ .width = picture.out[0], .height = picture.out[1], .format = format, .usage = .{ .storage = true, .sampled = true, .render_target = true, .copy_src = true } });
            const self = step.open(d, frame, picture.*) catch |err| {
                std.log.info("{s} does not run here: {t}", .{ step.name, err });
                d.destroyTexture(picture.output);
                continue;
            };
            std.log.info("{s}: {d}x{d} drawn, {d}x{d} shown", .{ step.name, picture.size[0], picture.size[1], picture.out[0], picture.out[1] });
            return .{ .step = step, .self = self, .size = picture.size, .out = picture.out, .output = picture.output };
        }
        return null;
    }

    /// Whether it is still the first of `list` and made for pictures like `picture`.
    pub fn suits(o: Open, list: []const Step, picture: Picture) bool {
        return list.len > 0 and o.step.open == list[0].open and (!o.step.raw or picture.guides != null) and std.meta.eql(o.size, picture.size) and std.meta.eql(o.out, picture.out);
    }

    pub fn close(o: Open, d: *gpu.Device) void {
        o.step.close(o.self, d);
        d.destroyTexture(o.output);
    }
};
