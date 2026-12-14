//! Desktop entry point. The engine owns `main`; the game supplies `init` and `update`.

const std = @import("std");
const bagel = @import("bagel");
const game = @import("game");

const Window = bagel.platform.Window;

const bench_frames = 300;

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const mode: []const u8 = if (args.len > 1) args[1] else "";

    var window = try Window.open(bagel.name);
    defer window.close();
    var device = try bagel.gpu.Device.init(window.handle);
    defer device.deinit();

    if (std.mem.eql(u8, mode, "--smoke")) {
        var selftest = try bagel.SelfTest.init(init.gpa, &device);
        defer selftest.deinit();
        for (0..1000) |_| {
            _ = window.pump();
            if (try selftest.frame()) |passed| return if (passed) 0 else 1;
        }
        std.debug.print("self-test did not finish within 1000 frames\n", .{});
        return 1;
    }

    const bench = std.mem.eql(u8, mode, "--bench");
    var app = try bagel.App.init(init.gpa, &device);
    defer app.deinit();
    try game.init(&app);

    const start = bagel.platform.now();
    var last = start;
    var frames: u32 = 0;
    var gpu_seconds: f64 = 0;
    var gpu_frames: u32 = 0;
    while (window.pump() and !app.quit and !(bench and frames == bench_frames)) : (frames += 1) {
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
    if (bench) {
        const ms = @as(f64, @floatFromInt(bagel.platform.now() - start)) / std.time.ns_per_ms / @as(f64, @floatFromInt(@max(frames, 1)));
        std.debug.print("bench: {d} frames, {d:.2} ms per frame on average, ", .{ frames, ms });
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
    return 0;
}
