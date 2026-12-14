const std = @import("std");

pub const Gpu = enum { metal, vulkan, webgpu };

pub const Game = struct {
    name: []const u8,
    /// The file that declares the game's `init` and `update`.
    root: std.Build.LazyPath,
};

// The engine builds nothing on its own; a project calls `addGame`.
pub fn build(b: *std.Build) void {
    _ = b;
}

/// Call from a project's build.zig. Adds `zig build run` and `zig build web`.
pub fn addGame(b: *std.Build, game: Game) void {
    const engine = b.dependencyFromBuildZig(@This(), .{});
    const optimize = b.standardOptimizeOption(.{});
    addDesktop(b, engine, game, optimize);
    addWeb(b, engine, game, optimize);
}

fn addDesktop(
    b: *std.Build,
    engine: *std.Build.Dependency,
    game: Game,
    optimize: std.builtin.OptimizeMode,
) void {
    const target = b.standardTargetOptions(.{});
    const gpu = b.option(Gpu, "gpu", "Desktop GPU backend (default: metal on macOS, vulkan elsewhere)") orelse
        if (target.result.os.tag == .macos) Gpu.metal else Gpu.vulkan;

    const exe = b.addExecutable(.{
        .name = game.name,
        .root_module = entryModule(b, engine, game, "src/entry/desktop.zig", target, optimize, gpu),
    });
    b.installArtifact(exe);

    // SDL3 built from source, so cross-compiling needs no system install.
    const sdl = engine.builder.dependency("sdl", .{ .target = target, .optimize = optimize });
    const sdl_c = b.addTranslateC(.{
        // SDL.h leaves out SDL_vulkan.h.
        .root_source_file = b.addWriteFiles().add("sdl.h", "#include <SDL3/SDL.h>\n#include <SDL3/SDL_vulkan.h>\n"),
        .target = target,
        .optimize = optimize,
    });
    sdl_c.addIncludePath(sdl.path("include"));
    const bagel = exe.root_module.import_table.get("bagel").?;
    bagel.addImport("sdl", sdl_c.createModule());
    bagel.linkLibrary(sdl.artifact("SDL3"));
    if (gpu == .metal) {
        bagel.linkFramework("Metal", .{});
        bagel.linkFramework("QuartzCore", .{});
        bagel.linkSystemLibrary("objc", .{});
    }
    if (gpu == .vulkan) {
        // SDL ships the Vulkan headers; no prototypes, so nothing links against a loader.
        const vk_c = b.addTranslateC(.{
            .root_source_file = sdl.path("src/video/khronos/vulkan/vulkan.h"),
            .target = target,
            .optimize = optimize,
        });
        vk_c.addIncludePath(sdl.path("src/video/khronos"));
        vk_c.defineCMacro("VK_NO_PROTOTYPES", null);
        bagel.addImport("vk", vk_c.createModule());
    }

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the game").dependOn(&run.step);
}

fn addWeb(
    b: *std.Build,
    engine: *std.Build.Dependency,
    game: Game,
    optimize: std.builtin.OptimizeMode,
) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    const wasm = b.addExecutable(.{
        .name = game.name,
        .root_module = entryModule(b, engine, game, "src/entry/web.zig", target, optimize, .webgpu),
    });
    wasm.entry = .disabled; // the page calls the exports; there is no main
    wasm.rdynamic = true;

    const web = b.step("web", "Build the game for the browser into zig-out/web");
    // A fixed name so the static page in web/ can fetch it.
    web.dependOn(&b.addInstallArtifact(wasm, .{ .dest_dir = .{ .override = .{ .custom = "web" } }, .dest_sub_path = "game.wasm" }).step);
    web.dependOn(&b.addInstallDirectory(.{ .source_dir = engine.path("web"), .install_dir = .{ .custom = "web" }, .install_subdir = "" }).step);
}

/// Compiles shaders/triangle.slang for `gpu` with the build machine's slangc and embeds it as "shaders/triangle".
fn addShader(b: *std.Build, engine: *std.Build.Dependency, bagel: *std.Build.Module, gpu: Gpu) void {
    const host = b.graph.host.result;
    // Null until the build runner has fetched it; it then reruns this script.
    const slang = engine.builder.lazyDependency(b.fmt("slang_{t}_{t}", .{ host.os.tag, host.cpu.arch }), .{}) orelse return;
    const target, const ext = switch (gpu) {
        .vulkan => .{ "spirv", "spv" },
        .metal => .{ "metal", "metal" },
        .webgpu => .{ "wgsl", "wgsl" },
    };
    const slangc = std.Build.Step.Run.create(b, "slangc triangle");
    slangc.addFileArg(slang.path(b.fmt("bin/slangc{s}", .{host.exeFileExt()})));
    slangc.addFileArg(engine.path("shaders/triangle.slang"));
    slangc.addArgs(&.{ "-target", target, "-o" });
    const out = slangc.addOutputFileArg(b.fmt("triangle.{s}", .{ext}));
    bagel.addAnonymousImport("shaders/triangle", .{ .root_source_file = out });
}

/// The engine entry point at `entry`, with the engine and the game wired in.
fn entryModule(
    b: *std.Build,
    engine: *std.Build.Dependency,
    game: Game,
    entry: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    gpu: Gpu,
) *std.Build.Module {
    const options = b.addOptions();
    options.addOption(Gpu, "gpu", gpu);
    options.addOption([]const u8, "name", game.name);

    const bagel = b.createModule(.{
        .root_source_file = engine.path("src/bagel.zig"),
        .target = target,
        .optimize = optimize,
    });
    bagel.addOptions("build_options", options);
    addShader(b, engine, bagel, gpu);

    const game_module = b.createModule(.{
        .root_source_file = game.root,
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "bagel", .module = bagel }},
    });

    return b.createModule(.{
        .root_source_file = engine.path(entry),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "bagel", .module = bagel },
            .{ .name = "game", .module = game_module },
        },
    });
}
