//! DLSS Super Resolution through NGX (dlss.cpp), as a step of the picture (docs/packages.md).

const std = @import("std");
const vk = @import("vk");
const bagel = @import("bagel");
const gpu = bagel.gpu;

pub const dlss: bagel.Step = .{ .name = "dlss", .extensions = extensions, .open = open, .draw = draw, .close = close };

extern fn dlss_extensions(instance: ?*anyopaque, physical: ?*anyopaque, count: *u32) ?[*]const vk.VkExtensionProperties;
extern fn dlss_open(instance: vk.VkInstance, physical: vk.VkPhysicalDevice, device: vk.VkDevice, get: *const anyopaque, commands: vk.VkCommandBuffer, size: *const [2]u32, out: *const [2]u32) ?*anyopaque;
extern fn dlss_draw(self: *anyopaque, commands: vk.VkCommandBuffer, images: *const [5]vk.VkImage, views: *const [5]vk.VkImageView, jitter: *const [2]f32, reset: bool, milliseconds: f32) bool;
extern fn dlss_close(self: *anyopaque) void;

var names: [32][*:0]const u8 = undefined;

fn extensions(instance: ?*anyopaque, physical: ?*anyopaque) ?[]const [*:0]const u8 {
    var count: u32 = 0;
    const list = dlss_extensions(instance, physical, &count) orelse return null;
    if (count > names.len) return null;
    for (list[0..count], names[0..count]) |*e, *n| n.* = @ptrCast(&e.extensionName);
    return names[0..count];
}

fn open(d: *gpu.Device, frame: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    const raw = d.raw();
    var pass = frame.beginRaw();
    defer pass.end();
    return dlss_open(raw.instance, raw.physical, raw.device, raw.vkGetInstanceProcAddr, pass.commands, &p.size, &p.out) orelse error.NoDlss;
}

fn draw(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    var pass = frame.beginRaw();
    defer pass.end();
    if (!dlss_draw(
        self,
        pass.commands,
        &.{ p.color.image, p.depth.image, p.motion.image, p.output.image, p.exposure.image },
        &.{ p.color.view, p.depth.view, p.motion.view, p.output.view, p.exposure.view },
        &p.jitter,
        p.reset,
        p.seconds * std.time.ms_per_s,
    )) return error.Dlss;
}

fn close(self: *anyopaque, d: *gpu.Device) void {
    d.wait();
    dlss_close(self);
}
