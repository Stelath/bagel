//! Desktop entry point. The engine owns `main`; the game supplies `init` and `update`.

const std = @import("std");
const bagel = @import("bagel");
const game = @import("game");

const Window = bagel.platform.Window;

const bench_frames = 300;
const watchdog_seconds = 20;

/// Frames the self-test or the benchmark has finished, for `watchdog`.
var finished = std.atomic.Value(u32).init(0);

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var mode: []const u8 = "";
    // With `--size WIDTHxHEIGHT` the drawable is exactly that many pixels, whatever the window and screen.
    var fixed_size: ?[2]u32 = null;
    var windowed = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--window")) {
            windowed = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--smoke") or std.mem.eql(u8, args[i], "--bench")) {
            mode = args[i];
            continue;
        }
        if (!std.mem.eql(u8, args[i], "--size")) {
            // A mistyped option must not turn a self-test into an ordinary windowed run.
            std.debug.print("unknown argument '{s}'; the options are --smoke, --bench, --window and --size WIDTHxHEIGHT\n", .{args[i]});
            return 2;
        }
        i += 1;
        fixed_size = if (i < args.len) parseSize(args[i]) else null;
        if (fixed_size == null) {
            std.debug.print("--size wants WIDTHxHEIGHT in pixels, such as 1920x1080\n", .{});
            return 2;
        }
    }

    const smoke = std.mem.eql(u8, mode, "--smoke");
    const bench = std.mem.eql(u8, mode, "--bench");
    // The self-test and the benchmark draw offscreen unless `--window` is given, so nothing on screen can slow
    // or stop them and no window pops up.
    const offscreen = (smoke or bench) and !windowed;
    if (smoke or bench) (try std.Thread.spawn(.{}, watchdog, .{mode})).detach();
    // 1280 wide with the drawable's shape, so a `--size` frame shows unstretched.
    var window = try Window.open(bagel.name, if (offscreen) null else if (fixed_size) |s| .{ 1280, @max(1, 1280 * s[1] / s[0]) } else .{ 1280, 720 });
    defer window.close();
    var device = try bagel.gpu.Device.init(window.handle);
    defer device.deinit();
    if (fixed_size) |s| device.resize(s[0], s[1]);
    // The self-test and the benchmark take no input.
    var ignored: bagel.Input = .{};

    if (smoke) {
        var selftest = try bagel.SelfTest.init(init.gpa, init.io, &device);
        defer selftest.deinit();
        for (0..1000) |_| {
            _ = window.pump(&ignored);
            if (try selftest.frame()) |passed| return if (passed) 0 else 1;
            _ = finished.fetchAdd(1, .monotonic);
        }
        std.debug.print("self-test did not finish within 1000 frames\n", .{});
        return 1;
    }

    var app = try bagel.App.init(init.gpa, init.io, &device);
    defer app.deinit();
    try game.init(&app);

    // The benchmark measures both of `App.bench_view`'s views, one after the other, each once its world is loaded.
    if (bench) try startBenchView(&app, 0);
    var start = bagel.platform.now();
    var last = start;
    var frames: u32 = 0;
    var gpu_seconds: f64 = 0;
    var gpu_frames: u32 = 0;
    while (window.pump(if (bench) &ignored else &app.input) and !app.quit) : (frames += 1) {
        if (bench and frames == bench_frames) {
            try printBench(&app, &device, offscreen, start, frames, gpu_seconds, gpu_frames);
            if (app.bench_view == 1) break;
            try startBenchView(&app, 1);
            start = bagel.platform.now();
            frames = 0;
            gpu_seconds = 0;
            gpu_frames = 0;
            _ = device.gpuTime(); // a time from the readback frames of view 0
        }
        if (fixed_size == null and window.handle != null) {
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
        _ = finished.fetchAdd(1, .monotonic);
    }
    return 0;
}

/// Places the camera for bench view `v` and loads the world around it, so every run times the same scene.
fn startBenchView(app: *bagel.App, v: u32) !void {
    app.bench_view = v;
    try game.update(app, 0);
    try app.loadWorld();
}

/// Ends the program once no frame has finished for `watchdog_seconds`, so an automated run fails instead of hanging.
fn watchdog(mode: []const u8) void {
    var seen = finished.load(.monotonic);
    var since = bagel.platform.now();
    while (true) {
        bagel.platform.sdl.SDL_Delay(1000);
        const n = finished.load(.monotonic);
        if (n != seen) {
            seen = n;
            since = bagel.platform.now();
        } else if (bagel.platform.now() - since > watchdog_seconds * std.time.ns_per_s) {
            std.debug.print("{s}: no frame finished in {d} s, after {d} frames; most likely the frame is waiting in Device.beginFrame for the GPU to finish the last one (or, with --window, for the window system to hand out a drawable or swapchain image). Giving up.\n", .{ mode, watchdog_seconds, n });
            std.process.exit(1);
        }
    }
}

/// One line for the view just measured.
fn printBench(app: *bagel.App, device: *bagel.gpu.Device, offscreen: bool, start: u64, frames: u32, gpu_seconds: f64, gpu_frames: u32) !void {
    const ms = @as(f64, @floatFromInt(bagel.platform.now() - start)) / std.time.ns_per_ms / @as(f64, @floatFromInt(@max(frames, 1)));
    const pacing = if (offscreen) "offscreen: not paced by the display, so this is how fast frames are produced, one in flight" else "in a window, paced by the display";
    std.debug.print("bench view {d} at {d}x{d} {s}: {d} frames, {d:.2} ms per frame on average, ", .{ app.bench_view.?, device.size()[0], device.size()[1], pacing, frames, ms });
    if (gpu_frames == 0)
        std.debug.print("GPU time unavailable, ", .{})
    else
        std.debug.print("{d:.2} ms of GPU time per frame on average over {d} timed frames, ", .{ gpu_seconds * std.time.ms_per_s / @as(f64, @floatFromInt(gpu_frames)), gpu_frames });
    // Read back over a few more frames from the last camera.
    app.requestDrawStats();
    const stats = for (0..100) |_| {
        try app.render();
        _ = finished.fetchAdd(1, .monotonic);
        if (app.drawStats()) |s| break s;
    } else return error.NoReadback;
    std.debug.print("in the last frame {d} instances of plain meshes visible, {d} cluster pairs drawn with {d} triangles, draw list {s}, {d} terrain patches with {d} triangles, {d} world instances loaded\n", .{
        stats.instances, stats.pairs, stats.triangles, if (stats.overflow) "OVERFLOWED" else "did not overflow", stats.terrain_patches, stats.terrain_triangles, stats.world_instances,
    });
}

fn parseSize(text: []const u8) ?[2]u32 {
    var parts = std.mem.splitScalar(u8, text, 'x');
    const w = std.fmt.parseInt(u32, parts.next().?, 10) catch return null;
    const h = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
    return if (w > 0 and h > 0 and parts.next() == null) .{ w, h } else null;
}
