//! Browser entry point. The page cannot run a blocking loop, so it calls
//! `bagel_init` once and `bagel_frame` from requestAnimationFrame.

const bagel = @import("bagel");
const game = @import("game");

var app: bagel.App = .{};
var gpu: bagel.gpu.backend.Gpu = undefined;

/// Returns false if the engine or the game failed to start.
export fn bagel_init() bool {
    gpu = bagel.gpu.backend.Gpu.init() catch return false;
    game.init(&app) catch return false;
    return true;
}

/// One frame, `dt` in seconds. Returns false on error.
export fn bagel_frame(dt: f32) bool {
    game.update(&app, dt) catch return false;
    gpu.draw() catch return false;
    return true;
}
