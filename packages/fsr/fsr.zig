//! FSR's upscaler through AMD's libraries on Windows (fsr.cpp) and built from its sources elsewhere (fsr_source.cpp), as steps
//! of the picture (docs/packages.md).

const std = @import("std");
const vk = @import("vk");
const bagel = @import("bagel");
const gpu = bagel.gpu;

pub const fsr: bagel.Step = .{ .name = "fsr", .open = open, .draw = draw, .close = close };

extern fn fsr_open(instance: vk.VkInstance, physical: vk.VkPhysicalDevice, device: vk.VkDevice, get: *const anyopaque, size: *const [2]u32, out: *const [2]u32) ?*anyopaque;
extern fn fsr_draw(self: *anyopaque, commands: vk.VkCommandBuffer, images: *const [4]vk.VkImage, jitter: *const [2]f32, reset: bool, near: f32, fov_y: f32, milliseconds: f32) bool;
extern fn fsr_close(self: *anyopaque) void;

fn open(d: *gpu.Device, _: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    const raw = d.raw();
    return fsr_open(raw.instance, raw.physical, raw.device, raw.vkGetInstanceProcAddr, &p.size, &p.out) orelse error.NoFsr;
}

fn draw(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    var pass = frame.beginRaw();
    defer pass.end();
    const images = [_]vk.VkImage{ p.color.image, p.depth.image, p.motion.image, p.output.image };
    if (!fsr_draw(self, pass.commands, &images, &p.jitter, p.reset, p.near, p.fov_y, p.seconds * std.time.ms_per_s)) return error.Fsr;
}

fn close(self: *anyopaque, d: *gpu.Device) void {
    d.wait();
    fsr_close(self);
}
