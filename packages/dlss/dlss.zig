//! DLSS Super Resolution, Ray Reconstruction and Frame Generation through NGX (dlss.cpp), as steps of the picture (docs/packages.md).

const std = @import("std");
const vk = @import("vk");
const bagel = @import("bagel");
const gpu = bagel.gpu;

pub const dlss: bagel.Step = .{ .name = "dlss", .extensions = extensions(.super_resolution), .open = open, .draw = draw, .close = close };
pub const dlss_rays: bagel.Step = .{ .name = "dlss_rays", .raw = true, .extensions = extensions(.ray_reconstruction), .open = openRays, .draw = drawRays, .close = close };
pub const dlss_frames: bagel.Step = .{ .name = "dlss_frames", .extensions = extensions(.frame_generation), .open = openFrames, .draw = drawFrames, .close = close };

/// As dlss.cpp has it.
const Kind = enum(c_uint) { super_resolution, ray_reconstruction, frame_generation };

extern fn dlss_extensions(instance: ?*anyopaque, physical: ?*anyopaque, kind: Kind, count: *u32) ?[*]const vk.VkExtensionProperties;
extern fn dlss_open(instance: vk.VkInstance, physical: vk.VkPhysicalDevice, device: vk.VkDevice, get: *const anyopaque, kind: Kind, commands: vk.VkCommandBuffer, size: *const [2]u32, out: *const [2]u32, shown: vk.VkFormat) ?*anyopaque;
extern fn dlss_draw(self: *anyopaque, commands: vk.VkCommandBuffer, images: *const [5]vk.VkImage, views: *const [5]vk.VkImageView, jitter: *const [2]f32, reset: bool, milliseconds: f32) bool;
extern fn dlss_rays_draw(self: *anyopaque, commands: vk.VkCommandBuffer, images: *const [8]vk.VkImage, views: *const [8]vk.VkImageView, jitter: *const [2]f32, reset: bool, milliseconds: f32) bool;
extern fn dlss_frames_draw(self: *anyopaque, commands: vk.VkCommandBuffer, images: *const [5]vk.VkImage, views: *const [5]vk.VkImageView, camera: *const Camera, reset: bool) bool;
extern fn dlss_close(self: *anyopaque) void;

const Camera = extern struct { eye: [3]f32, axes: [3][3]f32, to_last: [4][4]f32, from_last: [4][4]f32, near: f32, fov_y: f32 };

fn extensions(comptime kind: Kind) *const fn (?*anyopaque, ?*anyopaque) ?[]const [*:0]const u8 {
    return struct {
        var names: [32][*:0]const u8 = undefined;

        fn list(instance: ?*anyopaque, physical: ?*anyopaque) ?[]const [*:0]const u8 {
            var count: u32 = 0;
            const all = dlss_extensions(instance, physical, kind, &count) orelse return null;
            if (count > names.len) return null;
            for (all[0..count], names[0..count]) |*e, *n| n.* = @ptrCast(&e.extensionName);
            return names[0..count];
        }
    }.list;
}

fn open(d: *gpu.Device, frame: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    return begin(d, frame, p, .super_resolution, vk.VK_FORMAT_UNDEFINED);
}

fn openRays(d: *gpu.Device, frame: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    return begin(d, frame, p, .ray_reconstruction, vk.VK_FORMAT_UNDEFINED);
}

fn openFrames(d: *gpu.Device, frame: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    return begin(d, frame, p, .frame_generation, switch (p.color.format) {
        .bgra8_unorm => vk.VK_FORMAT_B8G8R8A8_UNORM,
        .rgba8_unorm => vk.VK_FORMAT_R8G8B8A8_UNORM,
        else => return error.UnknownFormat,
    });
}

fn begin(d: *gpu.Device, frame: *gpu.Frame, p: bagel.Picture, kind: Kind, shown: vk.VkFormat) !*anyopaque {
    const raw = d.raw();
    var pass = frame.beginRaw();
    defer pass.end();
    return dlss_open(raw.instance, raw.physical, raw.device, raw.vkGetInstanceProcAddr, kind, pass.commands, &p.size, &p.out, shown) orelse error.NoDlss;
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

fn drawRays(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    var pass = frame.beginRaw();
    defer pass.end();
    const g = p.guides.?;
    if (!dlss_rays_draw(
        self,
        pass.commands,
        &.{ p.color.image, p.depth.image, p.motion.image, p.output.image, p.exposure.image, g.diffuse.image, g.specular.image, g.normal.image },
        &.{ p.color.view, p.depth.view, p.motion.view, p.output.view, p.exposure.view, g.diffuse.view, g.specular.view, g.normal.view },
        &p.jitter,
        p.reset,
        p.seconds * std.time.ms_per_s,
    )) return error.Dlss;
}

fn drawFrames(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    var pass = frame.beginRaw();
    defer pass.end();
    if (!dlss_frames_draw(
        self,
        pass.commands,
        &.{ p.color.image, p.depth.image, p.motion.image, p.output.image, if (p.bent) |b| b.image else null },
        &.{ p.color.view, p.depth.view, p.motion.view, p.output.view, if (p.bent) |b| b.view else null },
        &.{ .eye = p.eye, .axes = p.axes, .to_last = p.to_last, .from_last = p.from_last, .near = p.near, .fov_y = p.fov_y },
        p.reset,
    )) return error.Dlss;
}

fn close(self: *anyopaque, d: *gpu.Device) void {
    d.wait();
    dlss_close(self);
}
