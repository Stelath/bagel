//! The public API a game imports as `@import("bagel")`.

const std = @import("std");
const Renderer = @import("render/renderer.zig").Renderer;
const mesh = @import("render/mesh.zig");
const shared = @import("render/shared.zig");

pub const gpu = @import("gpu.zig");
/// Run by the entry points for `--smoke`.
pub const SelfTest = @import("render/selftest.zig").SelfTest;
/// Desktop only; the browser build never references it.
pub const platform = @import("platform/window.zig");
pub const name: []const u8 = @import("build_options").name;

/// Vectors, quaternions and matrices. Right-handed, Y up, metres.
pub const math = @import("math/math.zig");
/// One mesh vertex: position and unit normal.
pub const Vertex = mesh.Vertex;
/// Any triangle mesh: vertices plus a counter-clockwise triangle list.
pub const Mesh = mesh.Mesh;
/// One placed copy of a mesh: position, uniform scale, rotation quaternion.
pub const Instance = shared.Instance;
/// A mesh added with `App.addMesh`.
pub const MeshId = @import("render/renderer.zig").MeshId;

/// Ready-made meshes.
pub const shapes = struct {
    /// A unit box centred on the origin.
    pub const box = mesh.box;
};

/// The view the scene is drawn from. The aspect ratio comes from the window.
pub const Camera = struct {
    position: math.Vec3 = .{ 0, 0, 0 },
    target: math.Vec3 = .{ 0, 0, -1 },
    /// Vertical field of view in radians.
    fov_y: f32 = std.math.pi / 3.0,
    /// Distance to the near plane in metres. There is no far plane.
    near: f32 = 0.1,
};

/// Engine state handed to the game's `init` and `update`. An entry point runs
/// `App.init`, `game.init` once, then `game.update` and `App.render` each frame.
pub const App = struct {
    /// Set to end the run after this frame.
    quit: bool = false,
    camera: Camera = .{},
    /// The engine's allocator, also for the game's own use.
    allocator: std.mem.Allocator,
    /// Engine-owned; games use the methods below.
    renderer: Renderer,

    /// Called by the entry point; `device` must outlive the App.
    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !App {
        return .{ .allocator = allocator, .renderer = try .init(device) };
    }

    /// Called by the entry point. GPU memory goes with the device.
    pub fn deinit(self: *App) void {
        self.renderer.deinit(self.allocator);
    }

    /// Copies `m` to the GPU.
    pub fn addMesh(self: *App, m: Mesh) !MeshId {
        try mesh.validate(m);
        return self.renderer.addMesh(self.allocator, .{ .vertices = m.vertices, .indices = m.indices, .bounds = mesh.boundingSphere(m.vertices) });
    }

    /// Copies `instances` to the GPU, to be drawn with `m` every frame from now on.
    pub fn addInstances(self: *App, m: MeshId, instances: []const Instance) !void {
        if (m >= self.renderer.meshes.items.len) return error.InvalidMesh;
        _ = try self.renderer.addInstances(self.allocator, m, instances);
    }

    /// Draws one frame of the scene from `camera`, with culling.
    pub fn render(self: *App) !void {
        var frame = try self.renderer.device.beginFrame() orelse return;
        self.renderer.render(&frame, self.viewProj(), true);
        frame.present();
    }

    /// The number of instances the GPU kept for the current camera, summed over every set.
    /// Renders more frames until each count is read back, so only for a desktop benchmark.
    pub fn visibleCount(self: *App) !u64 {
        const device = self.renderer.device;
        var total: u64 = 0;
        for (self.renderer.sets.items) |set| {
            var requested = false;
            for (0..100) |_| {
                if (requested) if (device.readback()) |bytes| {
                    total += std.mem.readInt(u32, bytes[0..4], .little);
                    break;
                };
                var frame = try device.beginFrame() orelse continue;
                self.renderer.render(&frame, self.viewProj(), true);
                if (!requested) frame.readBuffer(set.args, @offsetOf(shared.DrawArgs, "instance_count"), 4);
                requested = true;
                frame.present();
            } else return error.NoReadback;
        }
        return total;
    }

    fn viewProj(self: *const App) math.Mat4 {
        const size = self.renderer.device.size();
        const aspect = @as(f32, @floatFromInt(size[0])) / @as(f32, @floatFromInt(size[1]));
        const c = self.camera;
        return math.mul(math.perspective(c.fov_y, aspect, c.near), math.lookAt(c.position, c.target, .{ 0, 1, 0 }));
    }
};
