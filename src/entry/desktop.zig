//! Desktop entry point. The engine owns `main`; the game supplies `init` and `update`.

const std = @import("std");
const bagel = @import("bagel");
const game = @import("game");

const Window = bagel.platform.Window;

/// The clear colour (0.05, 0.05, 0.08, 1.0) as RGBA8.
const clear_rgba = [4]u8{ 13, 13, 20, 255 };

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const smoke = args.len > 1 and std.mem.eql(u8, args[1], "--smoke");

    var window = try Window.open(bagel.name);
    defer window.close();
    var gpu = try bagel.gpu.backend.Gpu.init(window.handle);
    defer gpu.deinit();

    var app: bagel.App = .{};
    try game.init(&app);

    if (smoke) {
        for (0..3) |_| try gpu.draw();
        const pixel = try gpu.centerPixel();
        std.debug.print("centre pixel: {any}\n", .{pixel});
        return if (std.mem.eql(u8, &pixel, &clear_rgba)) 1 else 0;
    }

    var last = bagel.platform.now();
    while (window.pump() and !app.quit) {
        const now = bagel.platform.now();
        const dt: f32 = @floatCast(@as(f64, @floatFromInt(now - last)) / std.time.ns_per_s);
        last = now;
        try game.update(&app, dt);
        try gpu.draw();
    }
    return 0;
}
