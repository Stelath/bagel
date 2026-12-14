//! The public API a game imports as `@import("bagel")`.

const std = @import("std");
const baked = @import("baked");
const Renderer = @import("render/renderer.zig").Renderer;
const View = @import("render/renderer.zig").View;
const mesh = @import("render/mesh.zig");
const shared = @import("render/shared.zig");
const files = @import("render/files.zig");
const world_files = @import("world/files.zig");

pub const gpu = @import("gpu.zig");
/// Run by the entry points for `--smoke`.
pub const SelfTest = @import("render/selftest.zig").SelfTest;
/// Desktop only; the browser build never references it.
pub const platform = @import("platform/window.zig");
const input = @import("platform/input.zig");
/// Keys held, mouse buttons, mouse movement and wheel, as `App.input` holds them.
pub const Input = input.Input;
/// A key by its position on the keyboard (USB HID usage ID).
pub const Key = input.Key;
pub const MouseButton = input.MouseButton;
pub const name: []const u8 = @import("build_options").name;

/// Vectors, quaternions and matrices. Right-handed, Y up, metres.
pub const math = @import("math/math.zig");
/// One mesh vertex: position and unit normal.
pub const Vertex = mesh.Vertex;
/// Any triangle mesh: vertices plus a counter-clockwise triangle list.
pub const Mesh = mesh.Mesh;
/// One placed copy of a mesh: position, uniform scale, rotation quaternion.
pub const Instance = shared.Instance;
/// A mesh added with `App.addMesh` or `App.addBakedMesh`.
pub const MeshId = @import("render/renderer.zig").MeshId;

/// A baked world: its index, the ground height on the CPU, and its regions streamed around the camera.
pub const World = @import("world/world.zig").World;
/// The files a baked world consists of, as the engine reads them and a world generator writes them.
pub const world_format = @import("world_format");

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

/// What the GPU drew in one frame, summed over every instance set.
pub const DrawStats = struct {
    /// Instances of plain meshes that survived culling.
    instances: u64 = 0,
    /// (instance, cluster) pairs of baked meshes drawn.
    pairs: u64 = 0,
    /// Triangles in those pairs.
    triangles: u64 = 0,
    /// Whether a baked set selected more pairs than its draw list holds, so some were not drawn.
    overflow: bool = false,
};

/// Engine state handed to the game's `init` and `update`. An entry point runs
/// `App.init`, `game.init` once, then `game.update` and `App.render` each frame.
pub const App = struct {
    /// Set to end the run after this frame.
    quit: bool = false,
    camera: Camera = .{},
    /// Updated by the entry point before each `update`. Stays empty in `--bench`.
    input: Input = .{},
    /// Set by `--bench` for the view it measures, null otherwise: 0 for the game's usual camera, 1 for eye
    /// height inside the scene, looking through as many layers of it as the game can. `update` places the
    /// camera for it.
    bench_view: ?u32 = null,
    /// The engine's allocator, also for the game's own use.
    allocator: std.mem.Allocator,
    /// The engine's I/O; in the browser every call fails.
    io: std.Io,
    /// Engine-owned; games use the methods below.
    renderer: Renderer,
    /// While `requestDrawStats` is reading back: the sum so far, the set being read and whether its read is in flight.
    stats: DrawStats = .{},
    stats_set: ?usize = null,
    stats_pending: bool = false,
    /// Opened by `openWorld`.
    world: ?World = null,

    /// Called by the entry point; `device` must outlive the App.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !App {
        return .{ .allocator = allocator, .io = io, .renderer = try .init(device) };
    }

    /// Called by the entry point. GPU memory goes with the device.
    pub fn deinit(self: *App) void {
        if (self.world) |*w| w.deinit();
        self.renderer.deinit(self.allocator);
    }

    /// Copies `m` to the GPU.
    pub fn addMesh(self: *App, m: Mesh) !MeshId {
        try mesh.validate(m);
        return self.renderer.addMesh(self.allocator, .{ .vertices = m.vertices, .indices = m.indices, .bounds = mesh.boundingSphere(m.vertices) });
    }

    /// Copies the mesh baked by the build as `mesh_name` (in `.meshes` of `addGame`) to the GPU, with its materials
    /// and textures. Desktop builds read it from `<mesh_name>.bglm` beside the executable; a failure logs which file
    /// and why. Its instances are drawn with clustered LOD: triangles follow each instance's size on screen.
    /// Material textures are drawn at `renderer.texture_size` texels square.
    pub fn addBakedMesh(self: *App, mesh_name: []const u8) !MeshId {
        const blob = try files.load(self.io, self.allocator, mesh_name);
        defer files.free(self.allocator, blob);
        return self.renderer.addBakedMesh(self.allocator, baked.read(blob) catch unreachable);
    }

    /// Opens the world named in `.world` of `addGame`, which then keeps the regions within `radius` metres
    /// of the camera position given to `World.update` loaded. Desktop builds read it from `world/` beside
    /// the executable; a failure logs which file and why.
    pub fn openWorld(self: *App, radius: f32) !*World {
        if (self.world != null) return error.WorldAlreadyOpen;
        self.world = try World.open(self.allocator, self.io, try world_files.source(self.io), radius);
        return &self.world.?;
    }

    /// Copies `instances` to the GPU, to be drawn with `m` every frame from now on.
    pub fn addInstances(self: *App, m: MeshId, instances: []const Instance) !void {
        if (m >= self.renderer.meshes.items.len) return error.InvalidMesh;
        _ = try self.renderer.addInstances(self.allocator, m, instances);
    }

    /// Draws one frame of the scene from `camera`, with culling.
    pub fn render(self: *App) !void {
        const device = self.renderer.device;
        var frame = try device.beginFrame() orelse return;
        const sets = self.renderer.sets.items;
        if (self.stats_set) |*i| if (i.* < sets.len) {
            if (self.stats_pending) if (device.readback()) |bytes| {
                const n = std.mem.bytesAsSlice(u32, bytes); // DrawArgs or ClusterArgs, from `instance_count` on
                if (sets[i.*].capacity == 0) {
                    self.stats.instances += n[0];
                } else {
                    self.stats.pairs += n[0];
                    self.stats.triangles += n[5];
                    self.stats.overflow = self.stats.overflow or n[4] > sets[i.*].capacity;
                }
                self.stats_pending = false;
                i.* += 1;
            };
        };
        try self.renderer.render(&frame, self.view());
        if (self.stats_set) |i| if (i < sets.len and !self.stats_pending) {
            const size: u64 = if (sets[i].capacity == 0) @sizeOf(shared.DrawArgs) else @sizeOf(shared.ClusterArgs);
            const offset = @offsetOf(shared.DrawArgs, "instance_count");
            frame.readBuffer(sets[i].args, offset, size - offset);
            self.stats_pending = true;
        };
        frame.present();
    }

    /// Starts reading back what the GPU draws, one instance set per frame from the next `render` on.
    pub fn requestDrawStats(self: *App) void {
        self.stats = .{};
        self.stats_set = 0;
        self.stats_pending = false;
    }

    /// The sum `requestDrawStats` started, once every set is read back; null until then.
    pub fn drawStats(self: *App) ?DrawStats {
        const i = self.stats_set orelse return null;
        if (i < self.renderer.sets.items.len) return null;
        self.stats_set = null;
        return self.stats;
    }

    fn view(self: *const App) View {
        const c = self.camera;
        return .init(self.renderer.device.size(), c.position, c.target, c.fov_y, c.near);
    }
};
