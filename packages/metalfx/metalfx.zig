//! MetalFX's temporal scaler and frame interpolator, as steps of the picture (docs/packages.md).

const std = @import("std");
const bagel = @import("bagel");
const gpu = bagel.gpu;
const msg = gpu.backend.msg;
const Id = gpu.backend.Id;

pub const metalfx: bagel.Step = .{ .name = "metalfx", .open = open, .draw = draw, .close = close };
pub const metalfx_frames: bagel.Step = .{ .name = "metalfx_frames", .open = openFrames, .draw = drawFrames, .close = close };

const rgba16_float: usize = 115;
const rg16_float: usize = 65;
const depth32_float: usize = 252;

/// An MTLFX descriptor for pictures like `p`, to be released, or an error where the system or the card has no such thing.
fn descriptor(d: *gpu.Device, p: bagel.Picture, comptime kind_name: [:0]const u8, format: usize) !Id {
    // Loaded and not linked: a game may run where the system has none. It stays loaded, as its classes do.
    _ = try std.DynLib.open("/System/Library/Frameworks/MetalFX.framework/MetalFX");
    const kind = gpu.backend.class(kind_name) orelse return error.NoMetalFx;
    if (!msg(bool, kind, "supportsDevice:", .{d.raw().device})) return error.NoMetalFx;
    const desc = msg(Id, kind, "new", .{}) orelse return error.NoMetalFx;
    msg(void, desc, "setInputWidth:", .{@as(usize, p.size[0])});
    msg(void, desc, "setInputHeight:", .{@as(usize, p.size[1])});
    msg(void, desc, "setOutputWidth:", .{@as(usize, p.out[0])});
    msg(void, desc, "setOutputHeight:", .{@as(usize, p.out[1])});
    msg(void, desc, "setColorTextureFormat:", .{format});
    msg(void, desc, "setOutputTextureFormat:", .{format});
    msg(void, desc, "setDepthTextureFormat:", .{depth32_float});
    msg(void, desc, "setMotionTextureFormat:", .{rg16_float});
    return desc;
}

fn open(d: *gpu.Device, _: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    const desc = try descriptor(d, p, "MTLFXTemporalScalerDescriptor", rgba16_float);
    defer msg(void, desc, "release", .{});
    msg(void, desc, "setAutoExposureEnabled:", .{true});
    const scaler = msg(Id, desc, "newTemporalScalerWithDevice:", .{d.raw().device}) orelse return error.NoMetalFx;
    msg(void, scaler, "setDepthReversed:", .{true});
    msg(void, scaler, "setMotionVectorScaleX:", .{@as(f32, 1)});
    msg(void, scaler, "setMotionVectorScaleY:", .{@as(f32, 1)});
    return scaler;
}

fn draw(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    msg(void, @as(Id, self), "setReset:", .{p.reset});
    encode(self, frame, p);
}

/// Hands over what both take, and has the work done.
fn encode(self: Id, frame: *gpu.Frame, p: bagel.Picture) void {
    var pass = frame.beginRaw();
    defer pass.end();
    msg(void, self, "setColorTexture:", .{p.color});
    msg(void, self, "setDepthTexture:", .{p.depth});
    msg(void, self, "setMotionTexture:", .{p.motion});
    msg(void, self, "setOutputTexture:", .{p.output});
    msg(void, self, "setJitterOffsetX:", .{p.jitter[0]});
    msg(void, self, "setJitterOffsetY:", .{p.jitter[1]});
    msg(void, self, "encodeToCommandBuffer:", .{pass.commands});
}

fn openFrames(d: *gpu.Device, _: *gpu.Frame, p: bagel.Picture) !*anyopaque {
    const desc = try descriptor(d, p, "MTLFXFrameInterpolatorDescriptor", msg(usize, p.color, "pixelFormat", .{}));
    defer msg(void, desc, "release", .{});
    // macOS 27's keeps the last picture itself.
    // shortcut: nothing on macOS 26, whose interpolator wants that picture from us; keep a copy here if games need it there.
    if (!msg(bool, desc, "respondsToSelector:", .{gpu.backend.selector("setRequiresPrevColorTexture:")})) return error.NoMetalFx;
    msg(void, desc, "setRequiresPrevColorTexture:", .{false});
    const maker = msg(Id, desc, "newFrameInterpolatorWithDevice:", .{d.raw().device}) orelse return error.NoMetalFx;
    msg(void, maker, "setDepthReversed:", .{true});
    msg(void, maker, "setMotionVectorScaleX:", .{@as(f32, 1)});
    msg(void, maker, "setMotionVectorScaleY:", .{@as(f32, 1)});
    return maker;
}

fn drawFrames(self: *anyopaque, frame: *gpu.Frame, p: bagel.Picture) !void {
    const maker: Id = self;
    const aspect = @as(f32, @floatFromInt(p.out[0])) / @as(f32, @floatFromInt(p.out[1]));
    msg(void, maker, "setShouldResetHistory:", .{p.reset});
    msg(void, maker, "setDeltaTime:", .{p.seconds});
    msg(void, maker, "setNearPlane:", .{p.near});
    // There is none; as far as a 32-bit depth tells things apart.
    msg(void, maker, "setFarPlane:", .{p.near * 1e7});
    msg(void, maker, "setFieldOfView:", .{std.math.radiansToDegrees(p.fov_y)});
    msg(void, maker, "setAspectRatio:", .{aspect});
    var view: [4]@Vector(4, f32) = undefined;
    for (view[0..3], 0..) |*column, i| column.* = .{ p.axes[0][i], p.axes[1][i], p.axes[2][i], 0 };
    view[3] = .{ 0, 0, 0, 1 };
    for (p.eye, view[0..3]) |e, column| view[3] -= column * @as(@Vector(4, f32), @splat(e));
    const up = 1 / @tan(p.fov_y / 2);
    // A matrix goes in the four registers that four vectors do.
    msg(void, maker, "setWorldToViewMatrix:", .{ view[0], view[1], view[2], view[3] });
    msg(void, maker, "setViewToClipMatrix:", .{
        @Vector(4, f32){ up / aspect, 0, 0, 0 }, @Vector(4, f32){ 0, up, 0, 0 }, @Vector(4, f32){ 0, 0, 0, 1 }, @Vector(4, f32){ 0, 0, p.near, 0 },
    });
    encode(maker, frame, p);
}

fn close(self: *anyopaque, d: *gpu.Device) void {
    d.wait();
    msg(void, @as(Id, self), "release", .{});
}
