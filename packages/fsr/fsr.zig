//! FSR's upscaler through AMD's libraries on Windows (fsr.cpp) and built from its sources elsewhere (fsr_source.cpp), as steps
//! of the picture (docs/packages.md).

const std = @import("std");
const windows = @import("builtin").os.tag == .windows;
const vk = @import("vk");
const bagel = @import("bagel");
const gpu = bagel.gpu;

pub const fsr: bagel.Step = .{ .name = "fsr", .open = open, .draw = draw, .close = close };
/// shortcut: not on Windows, where AMD's library for it is one of its own; load that beside the upscaler's once it can be tried there.
pub const fsr_frames: bagel.Step = .{ .name = "fsr_frames", .open = openFrames, .draw = if (windows) undefined else drawFrames, .close = if (windows) undefined else closeFrames };

extern fn fsr_open(instance: vk.VkInstance, physical: vk.VkPhysicalDevice, device: vk.VkDevice, get: *const anyopaque, size: *const [2]u32, out: *const [2]u32) ?*anyopaque;
extern fn fsr_draw(self: *anyopaque, commands: vk.VkCommandBuffer, images: *const [5]vk.VkImage, jitter: *const [2]f32, reset: bool, near: f32, fov_y: f32, milliseconds: f32) bool;
extern fn fsr_close(self: *anyopaque) void;
extern fn fsr_frames_open(instance: vk.VkInstance, physical: vk.VkPhysicalDevice, device: vk.VkDevice, get: *const anyopaque, size: *const [2]u32, out: *const [2]u32, shown: vk.VkFormat) ?*anyopaque;
extern fn fsr_frames_draw(self: *anyopaque, commands: vk.VkCommandBuffer, images: *const [5]vk.VkImage, jitter: *const [2]f32, camera: *const Camera, reset: bool, milliseconds: f32) bool;
extern fn fsr_frames_close(self: *anyopaque) void;

const Camera = extern struct { eye: [3]f32, axes: [3][3]f32, near: f32, fov_y: f32 };

fn open(d: *gpu.Device, _: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    const raw = d.raw();
    return fsr_open(raw.instance, raw.physical, raw.device, raw.vkGetInstanceProcAddr, &p.size, &p.out) orelse error.NoFsr;
}

fn draw(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    var pass = frame.beginRaw();
    defer pass.end();
    // The exposure is for the way through the sources; the other has AMD measure it.
    const images = [_]vk.VkImage{ p.color.image, p.depth.image, p.motion.image, p.output.image, p.exposure.image };
    if (!fsr_draw(self, pass.commands, &images, &p.jitter, p.reset, p.near, p.fov_y, p.seconds * std.time.ms_per_s)) return error.Fsr;
}

fn close(self: *anyopaque, d: *gpu.Device) void {
    d.wait();
    fsr_close(self);
}

fn openFrames(d: *gpu.Device, _: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    if (windows) return error.NoFsrFrames;
    const raw = d.raw();
    return fsr_frames_open(raw.instance, raw.physical, raw.device, raw.vkGetInstanceProcAddr, &p.size, &p.out, switch (p.color.format) {
        .bgra8_unorm => vk.VK_FORMAT_B8G8R8A8_UNORM,
        .rgba8_unorm => vk.VK_FORMAT_R8G8B8A8_UNORM,
        else => return error.UnknownFormat,
    }) orelse error.NoFsrFrames;
}

fn drawFrames(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    var pass = frame.beginRaw();
    defer pass.end();
    const images = [_]vk.VkImage{ p.color.image, p.depth.image, p.motion.image, p.output.image, if (p.bent) |b| b.image else null };
    if (!fsr_frames_draw(self, pass.commands, &images, &p.jitter, &.{ .eye = p.eye, .axes = p.axes, .near = p.near, .fov_y = p.fov_y }, p.reset, p.seconds * std.time.ms_per_s)) return error.Fsr;
}

fn closeFrames(self: *anyopaque, d: *gpu.Device) void {
    d.wait();
    fsr_frames_close(self);
}
