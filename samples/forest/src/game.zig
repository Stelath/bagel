const bagel = @import("bagel");

pub fn init(app: *bagel.App) !void {
    _ = app;
}

pub fn update(app: *bagel.App, dt: f32) !void {
    _ = .{ app, dt };
}
