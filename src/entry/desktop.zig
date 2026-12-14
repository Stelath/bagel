//! Desktop entry point. The engine owns `main`; the game supplies `init` and `update`.

const std = @import("std");
const bagel = @import("bagel");
const game = @import("game");

const Window = bagel.platform.Window;

const bench_frames = 300;

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var mode: []const u8 = "";
    // With `--size WIDTHxHEIGHT` the drawable is exactly that many pixels, whatever the window and screen.
    var fixed_size: ?[2]u32 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (!std.mem.eql(u8, args[i], "--size")) {
            mode = args[i];
            continue;
        }
        i += 1;
        fixed_size = if (i < args.len) parseSize(args[i]) else null;
        if (fixed_size == null) {
            std.debug.print("--size wants WIDTHxHEIGHT in pixels, such as 1920x1080\n", .{});
            return 2;
        }
    }

    // 1280 wide with the drawable's shape, so a `--size` frame shows unstretched.
    var window = try Window.open(bagel.name, if (fixed_size) |s| .{ 1280, @max(1, 1280 * s[1] / s[0]) } else .{ 1280, 720 });
    defer window.close();
    var device = try bagel.gpu.Device.init(window.handle);
    defer device.deinit();
    if (fixed_size) |s| device.resize(s[0], s[1]);
    // The self-test and the benchmark take no input.
    var ignored: bagel.Input = .{};

    if (std.mem.eql(u8, mode, "--smoke")) {
        var selftest = try bagel.SelfTest.init(init.gpa, init.io, &device);
        defer selftest.deinit();
        for (0..1000) |_| {
            _ = window.pump(&ignored);
            if (try selftest.frame()) |passed| return if (passed) 0 else 1;
        }
        std.debug.print("self-test did not finish within 1000 frames\n", .{});
        return 1;
    }

    const bench = std.mem.eql(u8, mode, "--bench");
    var app = try bagel.App.init(init.gpa, init.io, &device);
    defer app.deinit();
    try game.init(&app);

    // The benchmark measures both of `App.bench_view`'s views, one after the other.
    if (bench) app.bench_view = 0;
    var start = bagel.platform.now();
    var last = start;
    var frames: u32 = 0;
    var gpu_seconds: f64 = 0;
    var gpu_frames: u32 = 0;
    while (window.pump(if (bench) &ignored else &app.input) and !app.quit) : (frames += 1) {
        if (bench and frames == bench_frames) {
            try printBench(&app, &device, start, frames, gpu_seconds, gpu_frames);
            if (app.bench_view == 1) break;
            app.bench_view = 1;
            start = bagel.platform.now();
            frames = 0;
            gpu_seconds = 0;
            gpu_frames = 0;
            _ = device.gpuTime(); // a time from the readback frames of view 0
        }
        if (fixed_size == null) {
            const s = window.pixelSize();
            if (s[0] > 0 and s[1] > 0 and !std.meta.eql(s, device.size())) device.resize(s[0], s[1]);
        }
        const now = bagel.platform.now();
        // A fixed step in the benchmark so every run sees the same camera path.
        const dt: f32 = if (bench) 1.0 / 60.0 else @floatCast(@as(f64, @floatFromInt(now - last)) / std.time.ns_per_s);
        last = now;
        try game.update(&app, dt);
        try app.render();
        if (device.gpuTime()) |t| {
            gpu_seconds += t;
            gpu_frames += 1;
        }
    }
    return 0;
}

/// One line for the view just measured.
fn printBench(app: *bagel.App, device: *bagel.gpu.Device, start: u64, frames: u32, gpu_seconds: f64, gpu_frames: u32) !void {
    const ms = @as(f64, @floatFromInt(bagel.platform.now() - start)) / std.time.ns_per_ms / @as(f64, @floatFromInt(@max(frames, 1)));
    std.debug.print("bench view {d} at {d}x{d}: {d} frames, {d:.2} ms per frame on average, ", .{ app.bench_view.?, device.size()[0], device.size()[1], frames, ms });
    if (gpu_frames == 0)
        std.debug.print("GPU time unavailable, ", .{})
    else
        std.debug.print("{d:.2} ms of GPU time per frame on average over {d} timed frames, ", .{ gpu_seconds * std.time.ms_per_s / @as(f64, @floatFromInt(gpu_frames)), gpu_frames });
    // Read back over a few more frames from the last camera.
    app.requestDrawStats();
    const stats = for (0..100) |_| {
        try app.render();
        if (app.drawStats()) |s| break s;
    } else return error.NoReadback;
    std.debug.print("in the last frame {d} instances of plain meshes visible, {d} cluster pairs drawn with {d} triangles, draw list {s}\n", .{
        stats.instances, stats.pairs, stats.triangles, if (stats.overflow) "OVERFLOWED" else "did not overflow",
    });
}

fn parseSize(text: []const u8) ?[2]u32 {
    var parts = std.mem.splitScalar(u8, text, 'x');
    const w = std.fmt.parseInt(u32, parts.next().?, 10) catch return null;
    const h = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
    return if (w > 0 and h > 0 and parts.next() == null) .{ w, h } else null;
}
