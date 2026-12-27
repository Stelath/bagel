const std = @import("std");
const bagel = @import("bagel");

pub fn build(_: *std.Build) void {}

/// NVIDIA's DLSS in place of the engine's temporal anti-aliasing, on RTX cards (README.md).
pub const upscaler: bagel.Package = .{ .part = .rebuild, .name = "dlss", .module = "dlss", .make = make };

/// DLSS Ray Reconstruction, which also takes the grain out of light by rays, where the engine then does not.
pub const denoiser: bagel.Package = .{ .part = .rebuild, .name = "dlss_rays", .module = "dlss", .make = make, .raw = true };

/// DLSS Frame Generation: a picture between every two drawn ones, on RTX 40 cards and newer.
pub const frames: bagel.Package = .{ .part = .between, .name = "dlss_frames", .module = "dlss", .make = make };

fn make(b: *std.Build, kit: bagel.Kit) ?*std.Build.Module {
    const root = b.option([]const u8, "dlss-sdk", "Where NVIDIA's DLSS SDK is, for the package dlss; without it the package is left out") orelse return null;
    const target = kit.target.result;
    if (kit.gpu != .vulkan or target.cpu.arch != .x86_64) return null;
    const sdk: std.Build.LazyPath = .{ .cwd_relative = root };
    const here = b.dependencyFromBuildZig(@This(), .{});
    const module = b.createModule(.{ .root_source_file = here.path("dlss.zig"), .target = kit.target, .optimize = kit.optimize, .link_libcpp = true });
    module.addIncludePath(sdk.path(b, "include"));
    module.addCSourceFile(.{ .file = here.path("dlss.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    const runtime = switch (target.os.tag) {
        .linux => runtime: {
            module.addObjectFile(sdk.path(b, "lib/Linux_x86_64/libnvsdk_ngx.a"));
            // NGX is built with GNU's C++ library, whatever the game has.
            module.addObjectFile(.{ .cwd_relative = b.option([]const u8, "dlss-cxx", "The target's libstdc++.so.6, for DLSS") orelse "/usr/lib/x86_64-linux-gnu/libstdc++.so.6" });
            break :runtime "lib/Linux_x86_64/rel";
        },
        .windows => runtime: {
            module.addObjectFile(sdk.path(b, "lib/Windows_x86_64/x64/nvsdk_ngx_s.lib"));
            break :runtime "lib/Windows_x86_64/rel";
        },
        else => return null,
    };
    // The networks, which NGX looks for beside the game.
    b.installDirectory(.{ .source_dir = sdk.path(b, runtime), .install_dir = .bin, .install_subdir = "" });
    return module;
}
