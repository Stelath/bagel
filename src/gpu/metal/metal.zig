//! Metal backend, called through the Objective-C runtime.

const std = @import("std");
const sdl = @import("sdl");

const Id = ?*anyopaque;

extern fn objc_getClass(name: [*:0]const u8) Id;
extern fn sel_registerName(name: [*:0]const u8) Id;
extern fn objc_msgSend() void;
extern fn objc_autoreleasePoolPush() Id;
extern fn objc_autoreleasePoolPop(pool: Id) void;
extern fn MTLCreateSystemDefaultDevice() Id;

// shortcut: arm64 only (no objc_msgSend_stret/_fpret variants), add them if Intel Macs matter.
fn msg(comptime R: type, obj: Id, sel: [*:0]const u8, args: anytype) R {
    const arg_types = @typeInfo(@TypeOf(args)).@"struct".field_types;
    const params = [_]type{ Id, Id } ++ arg_types[0..arg_types.len].*;
    const attrs: [params.len]std.lang.Type.Fn.ParamAttributes = @splat(.{});
    const F = @Fn(&params, &attrs, R, .{ .@"callconv" = .c });
    const f: *const F = @ptrCast(&objc_msgSend);
    return @call(.auto, f, .{ obj, sel_registerName(sel) } ++ args);
}

fn class(name: [*:0]const u8) Id {
    return objc_getClass(name);
}

const MTLClearColor = extern struct { r: f64, g: f64, b: f64, a: f64 };
const MTLOrigin = extern struct { x: usize, y: usize, z: usize };
const MTLSize = extern struct { w: usize, h: usize, d: usize };

const bgra8_unorm: usize = 80;
const load_clear: usize = 2;
const store_store: usize = 1;
const primitive_triangle: usize = 3;
const storage_shared: usize = 0;

const shader =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Out { float4 pos [[position]]; float4 color; };
    \\constant float2 positions[3] = { float2(0.0, 0.5), float2(-0.5, -0.5), float2(0.5, -0.5) };
    \\constant float3 colors[3] = { float3(1, 0, 0), float3(0, 1, 0), float3(0, 0, 1) };
    \\vertex Out vs(uint i [[vertex_id]]) { return { float4(positions[i], 0, 1), float4(colors[i], 1) }; }
    \\fragment float4 fs(Out in [[stage_in]]) { return in.color; }
;

pub const Gpu = struct {
    view: sdl.SDL_MetalView,
    layer: Id,
    device: Id,
    queue: Id,
    pipeline: Id,
    /// The centre pixel of each frame is copied here for `centerPixel`.
    readback: Id,
    last_frame: Id = null,

    pub fn init(window: *sdl.SDL_Window) !Gpu {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);

        const view = sdl.SDL_Metal_CreateView(window) orelse return error.MetalView;
        errdefer sdl.SDL_Metal_DestroyView(view);
        const layer: Id = sdl.SDL_Metal_GetLayer(view);
        const device = MTLCreateSystemDefaultDevice() orelse return error.NoMetalDevice;
        msg(void, layer, "setDevice:", .{device});
        msg(void, layer, "setPixelFormat:", .{bgra8_unorm});
        // The drawable must allow blits so centerPixel can read it back.
        msg(void, layer, "setFramebufferOnly:", .{false});

        var err: Id = null;
        const source = msg(Id, class("NSString"), "stringWithUTF8String:", .{@as([*:0]const u8, shader)});
        const library = try check(msg(Id, device, "newLibraryWithSource:options:error:", .{ source, @as(Id, null), &err }), err);
        defer release(library);
        const vs = msg(Id, library, "newFunctionWithName:", .{msg(Id, class("NSString"), "stringWithUTF8String:", .{@as([*:0]const u8, "vs")})});
        defer release(vs);
        const fs = msg(Id, library, "newFunctionWithName:", .{msg(Id, class("NSString"), "stringWithUTF8String:", .{@as([*:0]const u8, "fs")})});
        defer release(fs);

        const desc = msg(Id, msg(Id, class("MTLRenderPipelineDescriptor"), "alloc", .{}), "init", .{});
        defer release(desc);
        msg(void, desc, "setVertexFunction:", .{vs});
        msg(void, desc, "setFragmentFunction:", .{fs});
        msg(void, colorAttachment0(desc), "setPixelFormat:", .{bgra8_unorm});
        const pipeline = try check(msg(Id, device, "newRenderPipelineStateWithDescriptor:error:", .{ desc, &err }), err);

        return .{
            .view = view,
            .layer = layer,
            .device = device,
            .queue = msg(Id, device, "newCommandQueue", .{}),
            .pipeline = pipeline,
            .readback = msg(Id, device, "newBufferWithLength:options:", .{ @as(usize, 4), storage_shared }),
        };
    }

    pub fn draw(self: *Gpu) !void {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);

        const drawable = msg(Id, self.layer, "nextDrawable", .{}) orelse return; // window hidden or minimised
        const texture = msg(Id, drawable, "texture", .{});

        const pass = msg(Id, class("MTLRenderPassDescriptor"), "renderPassDescriptor", .{});
        const color = colorAttachment0(pass);
        msg(void, color, "setTexture:", .{texture});
        msg(void, color, "setLoadAction:", .{load_clear});
        msg(void, color, "setStoreAction:", .{store_store});
        msg(void, color, "setClearColor:", .{MTLClearColor{ .r = 0.05, .g = 0.05, .b = 0.08, .a = 1.0 }});

        const cmd = msg(Id, self.queue, "commandBuffer", .{});
        const enc = msg(Id, cmd, "renderCommandEncoderWithDescriptor:", .{pass});
        msg(void, enc, "setRenderPipelineState:", .{self.pipeline});
        msg(void, enc, "drawPrimitives:vertexStart:vertexCount:", .{ primitive_triangle, @as(usize, 0), @as(usize, 3) });
        msg(void, enc, "endEncoding", .{});

        const blit = msg(Id, cmd, "blitCommandEncoder", .{});
        const centre = MTLOrigin{ .x = msg(usize, texture, "width", .{}) / 2, .y = msg(usize, texture, "height", .{}) / 2, .z = 0 };
        msg(void, blit, "copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:", .{
            texture, @as(usize, 0), @as(usize, 0), centre, MTLSize{ .w = 1, .h = 1, .d = 1 }, self.readback, @as(usize, 0), @as(usize, 4), @as(usize, 4),
        });
        msg(void, blit, "endEncoding", .{});

        msg(void, cmd, "presentDrawable:", .{drawable});
        msg(void, cmd, "commit", .{});
        release(self.last_frame);
        self.last_frame = msg(Id, cmd, "retain", .{});
    }

    pub fn centerPixel(self: *Gpu) ![4]u8 {
        if (self.last_frame == null) return error.NoFrameDrawn;
        msg(void, self.last_frame, "waitUntilCompleted", .{});
        const bgra = msg([*]const u8, self.readback, "contents", .{});
        return .{ bgra[2], bgra[1], bgra[0], bgra[3] };
    }

    pub fn deinit(self: *Gpu) void {
        for ([_]Id{ self.last_frame, self.readback, self.pipeline, self.queue, self.device }) |obj| release(obj);
        sdl.SDL_Metal_DestroyView(self.view);
    }
};

fn colorAttachment0(descriptor: Id) Id {
    return msg(Id, msg(Id, descriptor, "colorAttachments", .{}), "objectAtIndexedSubscript:", .{@as(usize, 0)});
}

fn release(obj: Id) void {
    if (obj != null) msg(void, obj, "release", .{});
}

fn check(obj: Id, err: Id) !Id {
    if (obj != null) return obj;
    const text = msg([*:0]const u8, msg(Id, err, "localizedDescription", .{}), "UTF8String", .{});
    std.log.err("metal: {s}", .{text});
    return error.Metal;
}
