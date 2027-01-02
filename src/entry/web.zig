const std = @import("std");
const bagel = @import("bagel");
const game = @import("game");

pub const std_options: std.Options = .{ .logFn = log };

extern "bagel" fn print(level: u32, text: [*]const u8, len: usize) void;

var device: bagel.gpu.Device = undefined;
var app: bagel.App = undefined;
var selftest: bagel.SelfTest = undefined;
var smoke_frames: u32 = 0;
var frames: u32 = 0;
var gpu_seconds: f64 = 0;
var gpu_frames: u32 = 0;
var seconds: f64 = 0;

export fn bagel_init(smoke: bool) bool {
    device = bagel.gpu.Device.init() catch |err| return failed("device", err);
    if (smoke) {
        selftest.init(std.heap.wasm_allocator, .failing, &device) catch |err| return failed("self-test init", err);
        return true;
    }
    app = bagel.App.init(std.heap.wasm_allocator, .failing, &device) catch |err| return failed("app init", err);
    game.init(&app) catch |err| return failed("game init", err);
    return true;
}

export fn bagel_frame(dt: f32) bool {
    app.frame_seconds = dt;
    game.update(&app, dt) catch |err| return failed("game update", err);
    app.input.nextFrame();
    app.render() catch |err| return failed("render", err);
    if (device.gpuTime()) |t| {
        app.keepUp(t);
        gpu_seconds += t;
        gpu_frames += 1;
    }
    frames += 1;
    seconds += dt;
    if (frames == 300) {
        if (gpu_frames == 0)
            std.log.info("{d:.2} ms per frame on average over {d} frames, GPU time unavailable", .{ seconds * std.time.ms_per_s / @as(f64, @floatFromInt(frames)), frames })
        else
            std.log.info("{d:.2} ms per frame on average over {d} frames, {d:.2} ms of GPU time per frame over {d} timed frames", .{ seconds * std.time.ms_per_s / @as(f64, @floatFromInt(frames)), frames, gpu_seconds * std.time.ms_per_s / @as(f64, @floatFromInt(gpu_frames)), gpu_frames });
        app.requestDrawStats();
    }
    if (app.drawStats()) |s| std.log.info("frame {d}: {d} instances of plain meshes visible, {d} cluster pairs drawn with {d} triangles, draw list {s}", .{
        frames, s.instances, s.pairs, s.triangles, if (s.overflow) "OVERFLOWED" else "did not overflow",
    });
    return true;
}

export fn bagel_resize(width: u32, height: u32) void {
    device.resize(width, height);
}

export fn bagel_key(code: u32, down: bool) void {
    app.input.setKey(code, down);
}

export fn bagel_mouse_button(button: u32, down: bool) void {
    if (button < 3) app.input.setButton(@fromBackingInt(@intCast(button)), down);
}

export fn bagel_mouse_move(dx: f32, dy: f32) void {
    app.input.moveMouse(dx, dy);
}

export fn bagel_wheel(steps: f32) void {
    app.input.scroll(steps);
}

export fn bagel_blur() void {
    app.input = .{};
}

export fn bagel_smoke() u32 {
    const result = selftest.frame() catch |err| {
        _ = failed("self-test", err);
        return 2;
    };
    const passed = result orelse {
        smoke_frames += 1;
        if (smoke_frames < bagel.SelfTest.frame_limit) return 0;
        std.log.err("self-test did not finish within {d} frames", .{bagel.SelfTest.frame_limit});
        return 2;
    };
    return if (passed) 1 else 2;
}

fn failed(what: []const u8, err: anyerror) bool {
    std.log.err("{s}: {s}", .{ what, @errorName(err) });
    return false;
}

fn log(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    const prefix = if (scope == .default) "" else @tagName(scope) ++ ": ";
    w.print(prefix ++ format, args) catch {};
    print(@backingInt(level), &buf, w.buffered().len);
}
