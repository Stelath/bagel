const std = @import("std");
const bagel = @import("bagel");

pub fn build(_: *std.Build) void {}

/// AMD's FSR in place of the engine's temporal anti-aliasing: AMD's libraries on Windows, its sources elsewhere (README.md).
pub const upscaler: bagel.Package = .{ .part = .rebuild, .name = "fsr", .module = "fsr", .make = make };

/// FSR's frame generation, a picture between every two drawn ones; not on Windows yet.
pub const frames: bagel.Package = .{ .part = .between, .name = "fsr_frames", .module = "fsr", .make = make };

fn make(b: *std.Build, kit: bagel.Kit) ?*std.Build.Module {
    const root = b.option([]const u8, "fsr-sdk", "Where AMD's FSR SDK is, for the package fsr: 2.4 for Windows, 1.1.4 for Linux; without it the package is left out") orelse return null;
    const target = kit.target.result;
    if (kit.gpu != .vulkan or target.cpu.arch != .x86_64) return null;
    const sdk: std.Build.LazyPath = .{ .cwd_relative = root };
    const here = b.dependencyFromBuildZig(@This(), .{});
    const module = b.createModule(.{ .root_source_file = here.path("fsr.zig"), .target = kit.target, .optimize = kit.optimize, .link_libcpp = true });
    const flags = [_][]const u8{ "-std=c++17", "-fno-exceptions", "-fno-rtti" };
    switch (target.os.tag) {
        .windows => {
            module.addIncludePath(sdk.path(b, "Kits/FidelityFX"));
            module.addCSourceFile(.{ .file = here.path("fsr.cpp"), .flags = &flags });
            for ([_][]const u8{ "amd_fidelityfx_loader_vk.dll", "amd_fidelityfx_upscaler_vk.dll" }) |name|
                b.getInstallStep().dependOn(&b.addInstallBinFile(sdk.path(b, b.fmt("Kits/FidelityFX/signedbin/{s}", .{name})), name).step);
        },
        .linux => {
            for ([_][]const u8{ "include", "src", "src/shared", "src/backends/shared", "src/components" }) |path|
                module.addIncludePath(sdk.path(b, b.fmt("sdk/{s}", .{path})));
            module.addIncludePath(here.path(""));
            module.addIncludePath(shaders(b, sdk));
            module.addCSourceFile(.{ .file = here.path("fsr_source.cpp"), .flags = &flags });
            const amd = b.addWriteFiles();
            for ([_][]const u8{
                "backends/vk/ffx_vk.cpp",
                "components/fsr3upscaler/ffx_fsr3upscaler.cpp",
                "components/opticalflow/ffx_opticalflow.cpp",
                "components/frameinterpolation/ffx_frameinterpolation.cpp",
                "shared/ffx_assert.cpp",
                "shared/ffx_breadcrumbs_list.cpp",
                "shared/ffx_message.cpp",
                "shared/ffx_object_management.cpp",
            }) |file| module.addCSourceFile(.{
                .file = amd.add(std.fs.path.basename(file), b.fmt("#include <fsr_source.h>\n#include <{s}>\n", .{file})),
                .flags = &(flags ++ .{ "-w", "-fno-sanitize=undefined" }),
            });
        },
        else => return null,
    }
    return module;
}

/// AMD's shaders by effect, each in the order of the effect's passes in AMD's headers: all of them, as AMD makes every pipeline.
const effects = [_]struct { name: []const u8, id: []const u8, passes: []const []const u8 }{
    .{ .name = "fsr3upscaler", .id = "FFX_EFFECT_FSR3UPSCALER", .passes = &.{ "prepare_inputs_pass", "luma_pyramid_pass", "shading_change_pyramid_pass", "shading_change_pass", "prepare_reactivity_pass", "luma_instability_pass", "accumulate_pass", sharpened, "rcas_pass", "debug_view_pass", "autogen_reactive_pass" } },
    .{ .name = "opticalflow", .id = "FFX_EFFECT_OPTICALFLOW", .passes = &.{ "prepare_luma_pass", "compute_luminance_pyramid_pass", "generate_scd_histogram_pass", "compute_scd_divergence_pass", "compute_optical_flow_advanced_pass_v5", "filter_optical_flow_pass_v5", "scale_optical_flow_advanced_pass_v5" } },
    .{ .name = "frameinterpolation", .id = "FFX_EFFECT_FRAMEINTERPOLATION", .passes = &.{ "reconstruct_and_dilate_pass", "setup_pass", "reconstruct_previous_depth_pass", "game_motion_vector_field_pass", "optical_flow_vector_field_pass", "disocclusion_mask_pass", "pass", "compute_inpainting_pyramid_pass", "inpainting_pass", "compute_game_vector_field_inpainting_pyramid_pass", "debug_view_pass" } },
};
/// The accumulate pass once more, for a picture that is sharpened after it.
const sharpened = "accumulate_sharpen_pass";

/// What AMD's build gives its shaders, for the one kind of picture the engine has: HDR or finished, motion of the scene's size
/// without jitter, reversed depth.
///
/// shortcut: 32-bit floats and any width of waves; AMD's own cards may be faster with its 16-bit and wide ones, so time those on one.
const defines = [_][]const u8{
    "-DFFX_GLSL=1",
    "-DFFX_GPU=1",
    "-DFFX_HALF=0",
    "-DFFX_FSR3UPSCALER_OPTION_UPSAMPLE_SAMPLERS_USE_DATA_HALF=0",
    "-DFFX_FSR3UPSCALER_OPTION_ACCUMULATE_SAMPLERS_USE_DATA_HALF=0",
    "-DFFX_FSR3UPSCALER_OPTION_REPROJECT_SAMPLERS_USE_DATA_HALF=1",
    "-DFFX_FSR3UPSCALER_OPTION_POSTPROCESSLOCKSTATUS_SAMPLERS_USE_DATA_HALF=0",
    "-DFFX_FSR3UPSCALER_OPTION_UPSAMPLE_USE_LANCZOS_TYPE=2",
    "-DFFX_FSR3UPSCALER_OPTION_REPROJECT_USE_LANCZOS_TYPE=0",
    "-DFFX_FSR3UPSCALER_OPTION_HDR_COLOR_INPUT=1",
    "-DFFX_FSR3UPSCALER_OPTION_LOW_RESOLUTION_MOTION_VECTORS=1",
    "-DFFX_FSR3UPSCALER_OPTION_JITTERED_MOTION_VECTORS=0",
    "-DFFX_FSR3UPSCALER_OPTION_INVERTED_DEPTH=1",
    "-DFFX_FRAMEINTERPOLATION_OPTION_UPSAMPLE_SAMPLERS_USE_DATA_HALF=0",
    "-DFFX_FRAMEINTERPOLATION_OPTION_ACCUMULATE_SAMPLERS_USE_DATA_HALF=0",
    "-DFFX_FRAMEINTERPOLATION_OPTION_REPROJECT_SAMPLERS_USE_DATA_HALF=1",
    "-DFFX_FRAMEINTERPOLATION_OPTION_POSTPROCESSLOCKSTATUS_SAMPLERS_USE_DATA_HALF=0",
    "-DFFX_FRAMEINTERPOLATION_OPTION_UPSAMPLE_USE_LANCZOS_TYPE=2",
    "-DFFX_FRAMEINTERPOLATION_OPTION_LOW_RES_MOTION_VECTORS=1",
    "-DFFX_FRAMEINTERPOLATION_OPTION_JITTER_MOTION_VECTORS=0",
    "-DFFX_FRAMEINTERPOLATION_OPTION_INVERTED_DEPTH=1",
};

/// A folder with fsr_shaders.h: AMD's shaders as SPIR-V words, and a list of them for fsr_source.cpp.
fn shaders(b: *std.Build, sdk: std.Build.LazyPath) std.Build.LazyPath {
    const files = b.addWriteFiles();
    var includes: std.ArrayList(u8) = .empty;
    var list: std.ArrayList(u8) = .empty;
    for (effects) |effect| for (effect.passes, 0..) |pass, n| {
        const name = b.fmt("{s}_{d}", .{ effect.name, n });
        const run = b.addSystemCommand(&.{ "glslangValidator", "--quiet", "--target-env", "vulkan1.2", "-S", "comp", "-Os" });
        run.addArgs(&defines);
        run.addArg(b.fmt("-DFFX_FSR3UPSCALER_OPTION_APPLY_SHARPENING={d}", .{@intFromBool(pass.ptr == sharpened)}));
        run.addPrefixedDirectoryArg("-I", sdk.path(b, "sdk/include/FidelityFX/gpu"));
        run.addPrefixedDirectoryArg("-I", sdk.path(b, b.fmt("sdk/include/FidelityFX/gpu/{s}", .{effect.name})));
        run.addArgs(&.{ "--vn", name, "-o" });
        const words = run.addOutputFileArg(b.fmt("{s}.h", .{name}));
        run.addFileArg(sdk.path(b, b.fmt("sdk/src/backends/vk/shaders/{s}/ffx_{s}_{s}.glsl", .{ effect.name, effect.name, if (pass.ptr == sharpened) "accumulate_pass" else pass })));
        _ = files.addCopyFile(words, b.fmt("{s}.h", .{name}));
        includes.print(b.allocator, "#include \"{s}.h\"\n", .{name}) catch @panic("OOM");
        list.print(b.allocator, "    {{{s}, {d}, {s}, sizeof {s}}},\n", .{ effect.id, n, name, name }) catch @panic("OOM");
    };
    _ = files.add("fsr_shaders.h", b.fmt("{s}static const struct {{ int effect; uint32_t pass; const uint32_t *words; uint32_t size; }} shaders[] = {{\n{s}}};\n", .{ includes.items, list.items }));
    return files.getDirectory();
}
