const std = @import("std");
const bagel = @import("bagel");

pub fn build(_: *std.Build) void {}

/// Apple's MetalFX in place of the engine's temporal anti-aliasing, on Apple's own graphics (README.md).
pub const upscaler: bagel.Package = .{ .part = .rebuild, .name = "metalfx", .module = "metalfx", .make = make };

/// MetalFX Frame Interpolation: a picture between every two drawn ones, on macOS 27 or newer.
pub const frames: bagel.Package = .{ .part = .between, .name = "metalfx_frames", .module = "metalfx", .make = make };

fn make(b: *std.Build, kit: bagel.Kit) ?*std.Build.Module {
    if (kit.gpu != .metal) return null;
    return b.createModule(.{ .root_source_file = b.dependencyFromBuildZig(@This(), .{}).path("metalfx.zig"), .target = kit.target, .optimize = kit.optimize });
}
