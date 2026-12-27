const std = @import("std");
const bagel = @import("bagel");

pub fn build(_: *std.Build) void {}

/// AMD's FSR in place of the engine's temporal anti-aliasing, on Windows (README.md).
pub const upscaler: bagel.Package = .{ .part = .rebuild, .name = "fsr", .module = "fsr", .make = make };

fn make(b: *std.Build, kit: bagel.Kit) ?*std.Build.Module {
    const root = b.option([]const u8, "fsr-sdk", "Where AMD's FSR SDK is, for the package fsr; without it the package is left out") orelse return null;
    if (kit.gpu != .vulkan or kit.target.result.os.tag != .windows or kit.target.result.cpu.arch != .x86_64) return null;
    const sdk: std.Build.LazyPath = .{ .cwd_relative = root };
    const here = b.dependencyFromBuildZig(@This(), .{});
    const module = b.createModule(.{ .root_source_file = here.path("fsr.zig"), .target = kit.target, .optimize = kit.optimize, .link_libcpp = true });
    module.addIncludePath(sdk.path(b, "Kits/FidelityFX"));
    module.addCSourceFile(.{ .file = here.path("fsr.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "amd_fidelityfx_loader_vk.dll", "amd_fidelityfx_upscaler_vk.dll" }) |name|
        b.getInstallStep().dependOn(&b.addInstallBinFile(sdk.path(b, b.fmt("Kits/FidelityFX/signedbin/{s}", .{name})), name).step);
    return module;
}
