//! A standalone game. No world, imported meshes or sample data.
const bagel = @import("bagel");

var cube: bagel.InstanceId = undefined;
var transform: bagel.Instance = .{ .position = .{ 0, 0, 0 }, .scale = 2, .rotation = .{ 0, 0, 0, 1 } };
var angle: f32 = 0;

pub fn init(app: *bagel.App) !void {
    app.camera.position = .{ 2, 2, -4 };
    app.camera.target = .{ 0, 0, 0 };
    var box = bagel.shapes.box;
    box.color = .{ 0.14, 0.48, 0.76 };
    const mesh = try app.addMesh(box);
    cube = try app.addInstance(mesh, transform);
}

pub fn update(app: *bagel.App, dt: f32) !void {
    angle += dt;
    transform.rotation = bagel.math.axisAngle(.{ 0, 1, 0 }, angle);
    try app.updateInstance(cube, transform);
}
