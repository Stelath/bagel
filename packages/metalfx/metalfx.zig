//! MetalFX's temporal scaler, as a step of the picture (docs/packages.md).

const std = @import("std");
const bagel = @import("bagel");
const gpu = bagel.gpu;
const msg = gpu.backend.msg;
const Id = gpu.backend.Id;

pub const metalfx: bagel.Step = .{ .name = "metalfx", .open = open, .draw = draw, .close = close };

const rgba16_float: usize = 115;
const rg16_float: usize = 65;
const depth32_float: usize = 252;

fn open(d: *gpu.Device, _: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    // Loaded and not linked: a game may run where the system has none. It stays loaded, as its classes do.
    _ = try std.DynLib.open("/System/Library/Frameworks/MetalFX.framework/MetalFX");
    const kind = gpu.backend.class("MTLFXTemporalScalerDescriptor") orelse return error.NoMetalFx;
    const device = d.raw().device;
    if (!msg(bool, kind, "supportsDevice:", .{device})) return error.NoMetalFx;
    const desc = msg(Id, kind, "new", .{}) orelse return error.NoMetalFx;
    defer msg(void, desc, "release", .{});
    msg(void, desc, "setInputWidth:", .{@as(usize, p.size[0])});
    msg(void, desc, "setInputHeight:", .{@as(usize, p.size[1])});
    msg(void, desc, "setOutputWidth:", .{@as(usize, p.out[0])});
    msg(void, desc, "setOutputHeight:", .{@as(usize, p.out[1])});
    msg(void, desc, "setColorTextureFormat:", .{rgba16_float});
    msg(void, desc, "setOutputTextureFormat:", .{rgba16_float});
    msg(void, desc, "setDepthTextureFormat:", .{depth32_float});
    msg(void, desc, "setMotionTextureFormat:", .{rg16_float});
    msg(void, desc, "setAutoExposureEnabled:", .{true});
    const scaler = msg(Id, desc, "newTemporalScalerWithDevice:", .{device}) orelse return error.NoMetalFx;
    msg(void, scaler, "setDepthReversed:", .{true});
    msg(void, scaler, "setMotionVectorScaleX:", .{@as(f32, 1)});
    msg(void, scaler, "setMotionVectorScaleY:", .{@as(f32, 1)});
    return scaler.?;
}

fn draw(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    const scaler: Id = self;
    var pass = frame.beginRaw();
    defer pass.end();
    msg(void, scaler, "setColorTexture:", .{p.color});
    msg(void, scaler, "setDepthTexture:", .{p.depth});
    msg(void, scaler, "setMotionTexture:", .{p.motion});
    msg(void, scaler, "setOutputTexture:", .{p.output});
    msg(void, scaler, "setJitterOffsetX:", .{p.jitter[0]});
    msg(void, scaler, "setJitterOffsetY:", .{p.jitter[1]});
    msg(void, scaler, "setReset:", .{p.reset});
    msg(void, scaler, "encodeToCommandBuffer:", .{pass.commands});
}

fn close(self: *anyopaque, d: *gpu.Device) void {
    d.wait();
    msg(void, @as(Id, self), "release", .{});
}
