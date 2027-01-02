const std = @import("std");
const baked = @import("baked");
pub const Renderer = @import("render/renderer.zig").Renderer;
pub const View = @import("render/view.zig").View;
const mesh = @import("render/mesh.zig");
const shared = @import("render/shared.zig");
const shadow = @import("render/shadow.zig");
const shadowmaps = @import("render/shadowmaps.zig");
const files = @import("render/files.zig");
const bakedlight = @import("render/bakedlight.zig");
const scatter = @import("world/scatter.zig");
pub const Scatter = struct { mesh: MeshId, rule: scatter.Rule };
pub const placeOnGround = scatter.placed;
pub const settle = scatter.settle;
pub const Settler = scatter.Settler;
pub const Site = scatter.Site;
const world_files = @import("world/files.zig");
const environment = @import("render/environment.zig");

pub const gpu = @import("gpu.zig");
pub const SelfTest = @import("render/selftest.zig").SelfTest;
pub const split = @import("render/split.zig");
pub const platform = @import("platform/window.zig");
pub const Speaker = @import("platform/speaker.zig").Speaker;
pub const audio = @import("audio");
const input = @import("platform/input.zig");
pub const Input = input.Input;
pub const Key = input.Key;
pub const Walker = @import("walker.zig").Walker;
pub const MouseButton = input.MouseButton;
pub const name: []const u8 = @import("build_options").name;
pub const baked_light: bool = @import("build_options").baked_light;
pub const in_browser = @import("build_options").gpu == .webgpu;
pub const mesh_names = files.names;

pub const math = @import("math");
pub const Vertex = mesh.Vertex;
pub const Mesh = mesh.Mesh;
pub const Instance = shared.Instance;
pub const DrawArgs = shared.DrawArgs;
pub const LodView = @import("render/lod.zig").View;
pub const Culling = shared.Culling;
pub const Shadows = shadow.Settings;
pub const Show = shared.Show;
pub const IndirectLight = @import("render/gi.zig").Settings;
pub const settled_frames = @import("render/rooms.zig").settled + 16;
pub const Extras = @import("render/extras.zig").Extras;
pub const LayerOf = @import("render/extras.zig").LayerOf;
pub const Quality = @import("render/stage.zig").Quality;
pub const Stage = @import("render/stage.zig").Stage;
pub const Variant = @import("render/stage.zig").Variant;
pub const Lighting = @import("render/lighting.zig").Lighting;
pub const light_bindings = @import("render/lighting.zig").bindings;
pub const Rooms = @import("render/rooms.zig").Rooms;
pub const Mirrors = @import("render/gi.zig").Mirrors;
pub const Tables = @import("render/sky.zig").Tables;
pub const Veil = shadow.Veil;
pub const Marks = @import("render/terrain.zig").Marks;
pub const Last = @import("render/pictures.zig").Last;
pub const Seen = @import("render/pictures.zig").Seen;
pub const Scene = @import("render/pictures.zig").Scene;
pub const Steady = @import("render/pictures.zig").Steady;
pub const Cover = @import("render/pictures.zig").Cover;
pub const copy_shader = @embedFile("shaders/watercopy");
pub const expectLayout = shared.expectLayout;
pub const expectConstants = shared.expectConstants;
pub const mipTexture = @import("render/mips.zig").mipTexture;
pub const Shading = @import("render/shading.zig").Shading;
pub const PictureGroups = @import("render/pictures.zig").PictureGroups;
pub const flow = @import("render/flow.zig");
pub const Volume = @import("render/volume.zig").Grid;
pub const light_unit = shared.light_unit;
pub const Person = struct { mesh: MeshId, rig: baked.rigged.Header, bend: usize };
pub const Life = @import("world/life.zig").Life;
pub const Mood = @import("world/life.zig").Mood;
pub const pointArm = @import("world/limb.zig").pointArm;
pub const Arm = @import("world/limb.zig").Arm;
pub const Bone = baked.rigged.Bone;
pub const Stance = baked.rigged.Stance;
pub const Finish = baked.Finish;
pub const MeshId = @import("render/mesh.zig").MeshId;
pub const Environment = environment.Environment;
pub const Weather = environment.Weather;
pub const Atmosphere = environment.Atmosphere;
pub const ToneCurve = environment.ToneCurve;
pub const Lamp = environment.Lamp;
pub const Dust = environment.Dust;
pub const Planet = environment.Planet;
pub const Lens = environment.Lens;
pub const Grade = environment.Grade;
pub const Eyes = environment.Eyes;

pub const World = @import("world/world.zig").World;
pub const world_format = @import("world_format");

pub const shapes = struct {
    pub const box = mesh.box;
};

pub const Camera = struct {
    position: math.Vec3 = .{ 0, 0, 0 },
    target: math.Vec3 = .{ 0, 0, -1 },
    up: math.Vec3 = .{ 0, 1, 0 },
    fov_y: f32 = std.math.pi / 3.0,
    near: f32 = 0.1,
};

pub const DrawStats = struct {
    instances: u64 = 0,
    pairs: u64 = 0,
    second_pairs: u64 = 0,
    triangles: u64 = 0,
    overflow: bool = false,
    terrain_patches: u64 = 0,
    terrain_triangles: u64 = 0,
    world_instances: u64 = 0,
    far_instances: u64 = 0,
    splats: u64 = 0,
    cascades: [shadowmaps.cascade_count]shadow.Stats = @splat(.{}),
};

pub const WorldKind = struct {
    kind: []const u8,
    mesh: []const u8,
    scale: f32 = 1,
    switch_px: ?f32 = null,
    voxels: bool = true,
    wind: ?struct { wood: WindResponse, foliage: WindResponse } = null,
    minimum_px: f32 = 0,
};

pub const WindResponse = @import("render/wind.zig").Response;

pub const GroundLayer = struct {
    set: []const u8,
    map: []const u8,
    blades: ?Blades = null,
    flowers: ?[]const u8 = null,
    relief: f32 = 0,
    varied: bool = false,
    excludes_grass: bool = false,
};

pub const Blades = @import("render/grass.zig").Blades;
pub const grass = @import("render/grass.zig");

pub const WorldCanopy = struct {
    shape: []const u8,
    look: []const u8,
    handover: f32,
};

pub const WorldWater = struct {
    absorption: [3]f32,
    scattering: [3]f32,
};

pub const Strand = @import("render/falls.zig").Strand;
pub const Sheet = @import("render/falls.zig").Sheet;
pub const waterfall_paths = @import("world_format").waterfall_paths;

pub const Glazing = @import("render/glazing.zig").Glazing;
pub const GlazingId = @import("render/glazing.zig").GlazingId;

pub const Post = @import("render/live.zig").Post;

pub const WorldSea = @import("render/sea.zig").Settings;

pub const WorldDrawing = struct {
    kinds: []const WorldKind,
    ground: []const GroundLayer,
    canopy: ?WorldCanopy = null,
    water: ?WorldWater = null,
    sea: ?WorldSea = null,
};

pub const Effects = struct {
    shadows: ?bool = null,
    fine_casters: ?bool = null,
    contact_shadows: ?bool = null,
    folds: ?bool = null,
    leaf_folds: ?bool = null,
    soft_shadows: ?bool = null,
    indirect_light: ?bool = null,
    screen_bounce: ?bool = null,
    irradiance_volume: ?bool = null,
    baked_light: ?bool = null,
    rooms: ?bool = null,
    temporal_aa: ?bool = null,
    metering: ?bool = null,
    grass: ?bool = null,
    water: ?bool = null,
    ripples: ?bool = null,
    live_water: ?bool = null,
    grass_range: ?f32 = null,
    voxel_switch_px: ?f32 = null,
    ray_detail: ?f32 = null,
    world_scale: ?f32 = null,
    near_shadows: ?f32 = null,
};

pub const InstanceId = struct { slot: usize, generation: u32 };
const Slot = @import("slots.zig").Slot;

const steps = @import("steps.zig");
const Pace = @import("render/between.zig").Pace;
pub const Step = steps.Step;
pub const Picture = steps.Picture;

pub fn findMeshes(elsewhere: []const [:0]const u8) void {
    files.elsewhere = elsewhere;
}

pub const App = struct {
    pub fn setUpscaler(self: *App, name_of: []const u8) error{NoSuchUpscaler}!void {
        self.renderer.smoothing.packages = if (std.mem.eql(u8, name_of, "taa")) &.{} else named(steps.rebuild, name_of) orelse return error.NoSuchUpscaler;
        self.cameraCut();
    }

    pub fn setBetween(self: *App, name_of: []const u8) error{NoSuchPackage}!void {
        self.renderer.between.packages = if (std.mem.eql(u8, name_of, "none")) &.{} else named(steps.between, name_of) orelse return error.NoSuchPackage;
    }

    fn named(list: []const Step, name_of: []const u8) ?[]const Step {
        return for (list, 0..) |s, i| {
            if (std.mem.eql(u8, s.name, name_of)) break list[i..][0..1];
        } else null;
    }

    pub fn setEffects(self: *App, options: Effects) void {
        const r = &self.renderer;
        if (options.shadows) |v| r.shadows.settings.enabled = v;
        if (options.fine_casters) |v| r.shadows.settings.fine_casters = v;
        if (options.contact_shadows) |v| r.shadows.settings.contact = v;
        if (options.folds) |v| r.shadows.settings.folds = v;
        if (options.leaf_folds) |v| r.bounce.settings.leaf_folds = v;
        if (options.soft_shadows) |v| r.shadows.settings.soft = v;
        if (options.indirect_light) |v| r.bounce.settings.enabled = v;
        if (options.screen_bounce) |v| r.bounce.settings.screen_bounce = v;
        if (options.irradiance_volume) |v| r.bounce.settings.irradiance_volume = v;
        if (options.baked_light) |v| r.bounce.settings.baked = v;
        if (options.rooms) |v| r.bounce.settings.rooms = v;
        if (options.temporal_aa) |v| r.smoothing.on = v;
        if (options.metering) |v| r.meter.on = v;
        if (options.voxel_switch_px) |v| {
            self.voxel_switch = v;
            r.solids.far.switch_px = v;
        }
        if (options.ray_detail) |v| r.bounce.settings.ray_detail = v;
        if (options.world_scale) |v| {
            r.shadows.settings.reach = .{ .near = 12 * v, .far = 1000 * v };
            r.bounce.settings.scale = v;
        }
        if (options.near_shadows) |v| r.shadows.settings.reach.near = v;
        if (r.grass) |*g| {
            if (options.grass) |v| g.on = v;
            if (options.grass_range) |v| g.range_scale = v;
        }
        if (r.water) |*w| {
            if (options.water) |v| w.on = v;
            if (options.ripples) |v| w.ripples = v;
            if (options.live_water) |v| w.live.on = v;
        }
        r.shadows.invalidate();
        self.cameraCut();
    }

    pub fn setSea(self: *App, sea: ?WorldSea) !void {
        if (self.renderer.terrain == null) return error.NoWorldDrawn;
        try self.renderer.setSea(self.allocator, self.world.?.ground, sea);
    }

    pub fn setBreak(self: *App, at: [2]f32) void {
        if (self.renderer.water) |*w| if (w.sea) |*s| if (s.settings.plunge) |*wave| {
            wave.at = at;
        };
    }

    pub fn setPosts(self: *App, posts: []const Post) !void {
        const w = if (self.renderer.water) |*w| w else return error.NoWater;
        w.live.setPosts(posts);
    }

    pub fn setWind(self: *App, id: MeshId, wood: WindResponse, foliage: WindResponse) void {
        for (self.renderer.solids.baked.items[self.renderer.solids.meshes.items[id].baked].materials, 0..) |m, i| {
            self.renderer.solids.setWind(id, @intCast(i), if (m.alpha_cutoff > 0 or m.two_sided != 0) foliage else wood);
        }
    }

    pub fn cameraCut(self: *App) void {
        self.renderer.smoothing.cut();
        self.renderer.solids.history = null;
    }

    pub fn cameraCutFrom(self: *App, was: Camera) void {
        self.cameraCut();
        const now = self.camera;
        self.camera = was;
        const v = self.view();
        self.camera = now;
        self.renderer.smoothing.came = .{ v.unjittered, v.lod.eye };
    }

    pub fn restart(self: *App) !void {
        self.cameraCut();
        const r = &self.renderer;
        const c = &r.bounce;
        c.built = @splat(null);
        c.stale = @splat(false);
        c.lit = null;
        c.resweep = true;
        c.next = 0;
        c.last = null;
        c.frame = 0;
        c.probes_valid = false;
        if (c.rooms) |*rooms| rooms.near.reset();
        r.shadows.drawn = @splat(null);
        r.shadows.swept = null;
        r.shadows.next = 0;
        r.sky.clouds = .{ 0, 0 };
        r.sky.clouds_at = null;
        r.sky.built = null;
        if (r.cascade) |*fall| fall.fresh = true;
        if (r.water) |*w| {
            w.time = 0;
            w.live.restart();
        }
        try @import("render/extras.zig").restart(&r.extras, self);
        r.meter.restart(r.device);
        if (self.steady != null) {
            self.steady = .{};
            self.relax = 0;
            r.smoothing.share = 1;
        }
        for (self.cover.items) |*layer| layer.center = null;
        const camera = self.camera.position;
        self.camera.position = @splat(1e6);
        try self.loadWorld();
        self.camera.position = camera;
    }

    pub fn setQuality(self: *App, quality: Quality) void {
        const smoothing = &self.renderer.smoothing;
        self.steady = if (quality == .auto) .{} else null;
        self.relax = 0;
        smoothing.share = 1;
        smoothing.scale = switch (quality) {
            .auto => null,
            .ultra, .native => 1,
            .high => 2.0 / 3.0,
            .balanced => 0.85,
            .fast => 2.0 / 3.0,
        };
        const far = &self.renderer.solids.far;
        if (far.switch_px > 0) far.switch_px = self.voxel_switch * @as(f32, switch (quality) {
            .high => 50.0 / 32.0,
            else => 1,
        });
        far.voxel_limit_px = if (quality == .high) 3 else 2;
        self.renderer.bounce.settings.bounce_stride = switch (quality) {
            .fast => 4,
            .high, .balanced => 3,
            else => 2,
        };
        self.renderer.bounce.settings.indoors = switch (quality) {
            .ultra => .{ .stride = 2, .tile = 8, .turns = 1, .rays = 4, .lines = 4, .ray_stride = 1 },
            .native => .{ .stride = 4, .tile = 24 },
            .fast => .{ .stride = 4, .tile = 24 },
            else => .{},
        };
        self.renderer.shadows.settings.behind = switch (quality) {
            .auto, .ultra, .native => 0.5,
            else => 2,
        };
        self.renderer.live_detail = switch (quality) {
            .ultra => .{ .side = 768, .foam_side = 3072, .flecks = 9 << 16, .clumps = 1 << 15 },
            else => .{},
        };
        self.renderer.quality = quality;
        self.error_px = switch (quality) {
            .high => 1.5,
            .fast => 2,
            .balanced => 1.15,
            .ultra => 0.75,
            else => 1,
        };
        if (self.renderer.terrain) |*t| t.selection.range_scale = switch (quality) {
            .high => 0.82,
            .fast => 0.62,
            .balanced => 0.82,
            else => 1,
        };
        if (self.renderer.canopy != null) self.renderer.solids.far.handover = self.renderer.canopy_start * @as(f32, switch (quality) {
            .high => 0.75,
            .fast => 0.68,
            .balanced => 0.85,
            else => 1,
        });
        if (self.renderer.grass) |*g| g.range_scale = switch (quality) {
            .high => 1.15,
            .fast => 0.75,
            .balanced => 0.9,
            else => 1,
        };
        smoothing.cut();
    }

    slots: std.ArrayList(Slot) = .empty,
    removed: bool = false,
    motion: std.ArrayList(shared.Motion) = .empty,
    warned: bool = false,
    cover: std.ArrayList(scatter.Layer) = .empty,
    masks: std.ArrayList([]u8) = .empty,
    quit: bool = false,
    camera: Camera = .{},
    environment: Environment = .{},
    input: Input = .{},
    audio: ?*audio.Mixer = null,
    bench_view: ?u32 = null,
    capture: bool = false,
    read: ?union(enum) { buffer: struct { gpu.Buffer, u64 }, texture: gpu.Texture } = null,
    error_px: f32 = 1,
    relax: f32 = 0,
    frame_rate: f32 = 60,
    voxel_switch: f32 = 32,
    steady: ?@import("render/steady.zig").Steady = .{},
    pace: Pace = .{},
    frame_seconds: f64 = 1.0 / 60.0,
    allocator: std.mem.Allocator,
    io: std.Io,
    renderer: Renderer,
    stats: DrawStats = .{},
    stats_set: ?usize = null,
    stats_pending: bool = false,
    world: ?World = null,
    canopy: bool = true,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !App {
        var self: App = .{ .allocator = allocator, .io = io, .renderer = try .init(device) };
        self.renderer.smoothing.packages = steps.rebuild;
        self.renderer.between.packages = steps.between;
        return self;
    }

    pub fn deinit(self: *App) void {
        if (self.world) |*w| w.deinit();
        self.slots.deinit(self.allocator);
        self.motion.deinit(self.allocator);
        for (self.masks.items) |mask| self.allocator.free(mask);
        self.masks.deinit(self.allocator);
        self.cover.deinit(self.allocator);
        self.renderer.deinit(self.allocator);
    }

    pub fn addMesh(self: *App, m: Mesh) !MeshId {
        try m.validate();
        return self.renderer.solids.addMesh(self.allocator, .{ .vertices = m.vertices, .indices = m.indices, .bounds = mesh.boundingSphere(m.vertices), .color = m.color });
    }

    pub fn addBakedMesh(self: *App, mesh_name: []const u8) !MeshId {
        const blob = try files.load(self.io, self.allocator, mesh_name);
        defer files.free(self.allocator, blob);
        const from = baked.read(blob) catch unreachable;
        const id = try self.renderer.solids.addBakedMesh(self.allocator, from);
        for (from.materials) |m| if (undrawn(m.finish)) |package| {
            std.log.warn("{s}: its finish is not drawn without {s} in the game's `use`", .{ mesh_name, package });
            break;
        };
        self.renderer.solids.detail.items[self.renderer.solids.meshes.items[id].baked].name = for (files.names) |n| {
            if (std.mem.eql(u8, n, mesh_name)) break n;
        } else "";
        return id;
    }

    pub fn addPerson(self: *App, mesh_name: []const u8, reach: f32) !Person {
        const bytes = try files.loadRig(self.io, self.allocator, mesh_name);
        defer self.allocator.free(bytes);
        const rig: baked.rigged.Rig = try .read(bytes);
        const id = try self.addBakedMesh(mesh_name);
        return .{ .mesh = id, .rig = rig.header, .bend = try self.renderer.solids.bend(self.allocator, id, .{ .person = rig }, reach) };
    }

    pub fn conditions(self: *const App) audio.Conditions {
        const e = self.environment;
        return .{ .hour = e.time_of_day, .seconds = e.seconds, .wind_speed = e.weather.wind_speed, .wind_direction = e.weather.wind_direction };
    }

    pub fn stand(self: *App, person: Person, stance: Stance) void {
        self.renderer.solids.bender.?.stand(self.renderer.device, person.bend, stance);
    }

    pub fn loadLight(self: *App) !void {
        const bytes = try files.loadLight(self.io, self.allocator);
        defer self.allocator.free(bytes);
        self.renderer.bounce.baked = try .init(self.renderer.device, bytes);
    }

    pub fn writeLightScene(self: *App, path: []const u8) !void {
        const r = &self.renderer;
        var frame = try r.device.beginFrame() orelse return error.NoFrame;
        self.read = .{ .texture = try bakedlight.drawSky(r.device, &r.sky, &frame) };
        frame.present();
        try self.render();
        const bytes = for (0..10_000) |_| {
            if (r.device.readback()) |b| break b;
            platform.sdl.SDL_Delay(1);
        } else return error.NoReadback;
        const sky = try self.allocator.alloc([4]f16, bytes.len / 8);
        defer self.allocator.free(sky);
        @memcpy(std.mem.sliceAsBytes(sky), bytes[0 .. sky.len * 8]);
        try bakedlight.writeScene(self.allocator, self.io, &r.solids, self.environment, r.sky.clouds, sky, path);
    }

    pub fn extras(self: *App) *Extras {
        return &self.renderer.extras;
    }

    pub fn readMesh(self: *App, a: std.mem.Allocator, mesh_name: []const u8) !Mesh {
        const blob = try files.load(self.io, a, mesh_name);
        defer files.free(a, blob);
        const from = baked.read(blob) catch unreachable;
        var vertices: std.ArrayList(Vertex) = .empty;
        errdefer vertices.deinit(a);
        var indices: std.ArrayList(u32) = .empty;
        errdefer indices.deinit(a);
        for (0..from.places.len + 1) |n| {
            const place: ?baked.Place = if (n == 0) null else from.places[n - 1];
            const shape = if (place) |p| from.part(p.part) else from;
            const first: u32 = @intCast(vertices.items.len);
            for (shape.vertices) |v| try vertices.append(a, if (place) |p| .{ .position = p.point(v.position), .normal = p.way(v.normal) } else .{ .position = v.position, .normal = v.normal });
            for (shape.clusters) |c| if (c.self_error == 0) {
                for (shape.indices[c.index_offset..][0 .. c.triangleCount() * 3]) |i| try indices.append(a, first + i);
            };
        }
        const corners = try vertices.toOwnedSlice(a);
        errdefer a.free(corners);
        return .{ .vertices = corners, .indices = try indices.toOwnedSlice(a) };
    }

    pub fn setFinish(self: *App, m: MeshId, material: u32, finish: Finish) !void {
        if (undrawn(finish) != null) return error.FinishNotDrawn;
        if (!finish.valid()) return error.InvalidFinish;
        const r = &self.renderer;
        if (m >= r.solids.meshes.items.len or r.solids.meshes.items[m] != .baked) return error.InvalidMesh;
        if (material >= r.solids.baked.items[r.solids.meshes.items[m].baked].materials.len) return error.InvalidMaterial;
        r.solids.setFinish(m, material, finish);
    }

    pub fn removeMesh(self: *App, m: MeshId) !void {
        if (m >= self.renderer.solids.meshes.items.len) return error.InvalidMesh;
        for (self.slots.items) |*slot| if (slot.mesh == m) {
            self.writeInstance(slot, .{ .position = @splat(0), .scale = 0, .rotation = .{ 0, 0, 0, 1 } });
            if (slot.active) slot.generation +%= 1;
            slot.active = false;
            slot.free = true;
        };
        self.renderer.solids.removeMesh(self.allocator, m);
    }

    pub fn addDetailMesh(self: *App, name_: []const u8, limits: struct { minimum_px: f32 = 0, landmark: bool = false, mineral: bool = false }) !MeshId {
        const id = try self.addBakedMesh(name_);
        self.renderer.solids.setMinimum(id, limits.minimum_px);
        const detail = &self.renderer.solids.detail.items[self.renderer.solids.meshes.items[id].baked];
        detail.mineral = limits.mineral;
        detail.voxels = false;
        if (limits.landmark) self.renderer.solids.setSwitch(id, -1);
        return id;
    }

    pub fn openWorld(self: *App, radius: f32) !*World {
        if (self.world != null) return error.WorldAlreadyOpen;
        self.world = try World.open(self.allocator, self.io, try world_files.source(self.io), radius);
        return &self.world.?;
    }

    pub fn drawWorld(self: *App, d: WorldDrawing) !void {
        const w = if (self.world) |*w| w else return error.NoWorldOpen;
        const kinds = try self.allocator.alloc(@import("render/streamed.zig").Kind, w.index.kinds.count);
        defer self.allocator.free(kinds);
        @memset(kinds, .{ .mesh = null });
        var loaded: std.StringArrayHashMapUnmanaged(MeshId) = .empty;
        defer loaded.deinit(self.allocator);
        for (d.kinds) |k| {
            const i = for (0..w.index.kinds.count) |i| {
                if (std.mem.eql(u8, w.index.kinds.get(i), k.kind)) break i;
            } else {
                std.log.err("drawWorld: the world has no kind '{s}'", .{k.kind});
                return error.UnknownKind;
            };
            const entry = try loaded.getOrPut(self.allocator, k.mesh);
            if (!entry.found_existing) entry.value_ptr.* = try self.addBakedMesh(k.mesh);
            if (!k.voxels) self.renderer.solids.detail.items[self.renderer.solids.meshes.items[entry.value_ptr.*].baked].voxels = false;
            if (k.switch_px) |px| self.renderer.solids.setSwitch(entry.value_ptr.*, px);
            if (k.wind) |wind| self.setWind(entry.value_ptr.*, wind.wood, wind.foliage);
            if (k.minimum_px > 0) self.renderer.solids.setMinimum(entry.value_ptr.*, k.minimum_px);
            kinds[i] = .{ .mesh = self.renderer.solids.meshes.items[entry.value_ptr.*].baked, .scale = k.scale };
        }
        const layers = try self.allocator.alloc(@import("render/terrain.zig").Layer, d.ground.len);
        defer self.allocator.free(layers);
        const blobs = try self.allocator.alloc([]const u8, d.ground.len);
        defer self.allocator.free(blobs);
        var read: usize = 0;
        defer for (layers[0..read], blobs[0..read]) |l, blob| {
            self.allocator.free(l.weights);
            if (l.flowers) |f| self.allocator.free(f);
            files.free(self.allocator, blob);
        };
        for (layers, blobs, d.ground) |*l, *blob, g| {
            blob.* = try files.loadGround(self.io, self.allocator, g.set);
            l.* = .{ .set = baked.read(blob.*) catch unreachable, .blades = g.blades, .relief = g.relief, .varied = g.varied, .excludes_grass = g.excludes_grass, .weights = w.readMap(self.allocator, g.map) catch |err| {
                files.free(self.allocator, blob.*);
                return err;
            } };
            read += 1;
            if (g.flowers) |map_name| l.flowers = try w.readMap(self.allocator, map_name);
        }
        try self.renderer.drawWorld(self.allocator, w, kinds, layers);
        if (d.water != null or d.sea != null) {
            const medium: WorldWater = d.water orelse .{ .absorption = @splat(0), .scattering = @splat(0) };
            try self.renderer.drawWater(self.allocator, if (d.water != null) w.stream else &.{}, w.ground, .{ .absorption = medium.absorption, .scattering = medium.scattering }, d.sea);
        }
        const c = d.canopy orelse return;
        if (w.radius < c.handover + self.renderer.solids.far.handover_band) {
            std.log.err("drawWorld: the world's radius, {d} m, ends before the canopy's hand-over and its band, {d} m", .{ w.radius, c.handover + self.renderer.solids.far.handover_band });
            return error.WorldRadiusShort;
        }
        const shape = try w.readMap(self.allocator, c.shape);
        defer self.allocator.free(shape);
        const look = try w.readMap(self.allocator, c.look);
        defer self.allocator.free(look);
        self.renderer.drawCanopy(self.allocator, shape, look, c.handover) catch |err| {
            std.log.err("drawWorld: canopy maps '{s}' and '{s}': {t}", .{ c.shape, c.look, err });
            return err;
        };
    }

    pub fn drawFalls(self: *App, strands: []const Strand, sheets: []const Sheet) !void {
        try self.renderer.drawFalls(self.allocator, strands, sheets);
    }

    pub fn addGlazing(self: *App, glazing: Glazing) error{TooMuchGlazing}!GlazingId {
        return self.renderer.bounce.glazing.add(glazing);
    }

    pub fn moveGlazing(self: *App, id: GlazingId, to: Glazing) void {
        self.renderer.bounce.glazing.all[id] = to;
    }

    pub fn loadWorld(self: *App) !void {
        const w = if (self.world) |*w| w else return;
        var quiet: u32 = 0;
        while (quiet < 2) {
            const changes = try w.update(self.camera.position);
            self.renderer.applyWorld(changes);
            w.wait();
            quiet = if (changes.len == 0) quiet + 1 else 0;
        }
    }

    pub fn addInstances(self: *App, m: MeshId, instances: []const Instance) !void {
        if (m >= self.renderer.solids.meshes.items.len) return error.InvalidMesh;
        try self.renderer.addInstances(self.allocator, m, instances);
    }

    pub fn addGroundCover(self: *App, mask: []const u8, layers: []const Scatter) !void {
        const w = if (self.world) |*w| w else return error.NoWorldOpen;
        if (mask.len != @as(usize, w.index.texels) * w.index.texels) return error.InvalidMask;
        const r = &self.renderer;
        var count: usize = 0;
        for (layers) |l| {
            if (l.mesh >= r.solids.meshes.items.len or r.solids.meshes.items[l.mesh] != .baked) return error.InvalidMesh;
            if (l.rule.capacity() == 0 or !(l.rule.scale > 0)) return error.InvalidScatter;
            count = try std.math.add(usize, count, l.rule.capacity());
        }
        if (count == 0) return;
        const a = self.allocator;
        const limit = shared.max_instances;
        const reserved = if (r.solids.streamed) |*world_| world_.capacity() else 0;
        if (count > limit -| reserved -| r.solids.baked_instances.items.len) return error.TooManyInstances;
        try r.solids.baked_instances.ensureUnusedCapacity(a, count);
        try r.solids.instance_meshes.ensureUnusedCapacity(a, count);
        try self.cover.ensureUnusedCapacity(a, layers.len);
        try self.masks.ensureUnusedCapacity(a, 1);
        const copy = try a.dupe(u8, mask);
        self.masks.appendAssumeCapacity(copy);
        for (layers) |l| {
            self.cover.appendAssumeCapacity(.{ .rule = l.rule, .mask = copy, .start = r.solids.baked_instances.items.len });
            const capacity = l.rule.capacity();
            r.solids.instance_meshes.appendNTimesAssumeCapacity(r.solids.meshes.items[l.mesh].baked, capacity);
            r.solids.baked_instances.items.len += capacity;
        }
        r.solids.stale = true;
    }

    fn trim(self: *App) void {
        const r = &self.renderer;
        const left = @import("slots.zig").trimmed(self.slots.items, r.solids.baked_instances.items.len);
        if (left != r.solids.baked_instances.items.len) r.solids.stale = true;
        r.solids.baked_instances.shrinkRetainingCapacity(left);
        r.solids.instance_meshes.shrinkRetainingCapacity(left);
        self.removed = false;
    }

    pub fn addInstance(self: *App, m: MeshId, value: Instance) !InstanceId {
        const r = &self.renderer;
        if (self.removed) self.trim();
        if (m >= r.solids.meshes.items.len) return error.InvalidMesh;
        for (self.slots.items, 0..) |*slot, i| {
            if (slot.active or slot.mesh != m and !slot.free) continue;
            if (slot.plain != (r.solids.meshes.items[m] == .plain)) continue;
            if (slot.index) |index| {
                if (slot.free) switch (r.solids.meshes.items[m]) {
                    .plain => r.solids.sets.items[index].mesh = m,
                    .baked => |b| {
                        r.solids.instance_meshes.items[index] = b;
                        r.solids.stale = true;
                    },
                };
            } else {
                slot.index = r.solids.baked_instances.items.len;
                errdefer slot.index = null;
                try self.addInstances(m, &.{value});
            }
            slot.free = false;
            slot.mesh = m;
            slot.current = value;
            slot.active = true;
            slot.previous = value;
            self.writeInstance(slot, value);
            return .{ .slot = i, .generation = slot.generation };
        }
        try self.slots.ensureUnusedCapacity(self.allocator, 1);
        const plain = r.solids.meshes.items[m] == .plain;
        const index = if (plain) r.solids.sets.items.len else r.solids.baked_instances.items.len;
        try self.addInstances(m, &.{value});
        self.slots.appendAssumeCapacity(.{ .mesh = m, .index = index, .plain = plain, .previous = value, .current = value });
        return .{ .slot = self.slots.items.len - 1, .generation = 1 };
    }

    fn instanceSlot(self: *App, id: InstanceId) !*Slot {
        if (id.slot >= self.slots.items.len) return error.InvalidInstance;
        const slot = &self.slots.items[id.slot];
        if (!slot.active or id.generation != slot.generation) return error.InvalidInstance;
        return slot;
    }

    fn writeInstance(self: *App, slot: *Slot, value: Instance) void {
        slot.current = value;
        const r = &self.renderer;
        const index = slot.index orelse return;
        if (slot.plain) r.device.writeBuffer(r.solids.sets.items[index].instances, 0, std.mem.asBytes(&value)) else r.moveInstance(index, value);
    }

    fn isBent(self: *const App, slot: Slot) bool {
        const bender = if (self.renderer.solids.bender) |*b| b else return false;
        return switch (self.renderer.solids.meshes.items[slot.mesh]) {
            .plain => false,
            .baked => |mesh_index| if (bender.of(mesh_index)) |x| x.due > 0 else false,
        };
    }

    pub fn updateInstance(self: *App, id: InstanceId, value: Instance) !void {
        const slot = try self.instanceSlot(id);
        self.writeInstance(slot, value);
    }

    pub fn removeInstance(self: *App, id: InstanceId) !void {
        const slot = try self.instanceSlot(id);
        self.writeInstance(slot, .{ .position = @splat(0), .scale = 0, .rotation = .{ 0, 0, 0, 1 } });
        slot.active = false;
        slot.generation +%= 1;
        self.removed = true;
    }

    pub fn render(self: *App) !void {
        const r = &self.renderer;
        const device = r.device;
        if (r.solids.stale) self.trim();
        if (r.solids.streamed != null) r.applyWorld(try self.world.?.update(self.camera.position));
        for (self.cover.items) |*layer| layer.update(self.world.?.ground, self.world.?.index.texels, self.camera.position, r);
        self.motion.clearRetainingCapacity();
        for (self.slots.items) |slot| if (slot.active and slot.current.scale != 0 and self.isBent(slot)) r.stirInstance(slot.index.?);
        if (r.smoothing.on and r.smoothing.last != null) for (self.slots.items) |slot| {
            if (!slot.active or slot.current.scale == 0) continue;
            const bent = self.isBent(slot);
            if (std.meta.eql(slot.current, slot.previous) and !bent) continue;
            const key: u32 = @intCast(slot.index.?);
            try self.motion.append(self.allocator, .{ .key = if (slot.plain) key | 0x80000000 else key, .bent = @intFromBool(bent), .current = slot.current, .previous = slot.previous });
        };
        std.mem.sort(shared.Motion, self.motion.items, {}, shared.Motion.lessThan);
        try r.solids.setMotion(self.motion.items);
        var frame = try device.beginFrame() orelse return;
        const sets = r.solids.sets.items;
        if (self.stats_set) |*i| if (i.* <= sets.len + shadowmaps.cascade_count) {
            if (self.stats_pending) if (device.readback()) |bytes| {
                if (i.* > sets.len) {
                    self.stats.cascades[i.* - sets.len - 1] = .of(std.mem.bytesToValue(shared.Counts, bytes));
                } else if (i.* < sets.len) {
                    self.stats.instances += std.mem.bytesToValue(shared.DrawArgs, bytes).instance_count;
                } else {
                    const counts = std.mem.bytesToValue(shared.Counts, bytes);
                    const args = &counts.lists;
                    for (counts.far) |a| {
                        self.stats.far_instances += a.draw.instance_count;
                        self.stats.splats += @as(u64, a.draw.instance_count) * (a.draw.index_count / 3);
                    }
                    for (args, 0..) |a, l| {
                        self.stats.pairs += a.draw.instance_count;
                        if (l >= shared.list_count) self.stats.second_pairs += a.draw.instance_count;
                        self.stats.triangles += a.triangles;
                    }
                    for (args[0..shared.list_count], args[shared.list_count..]) |a, b| self.stats.overflow = self.stats.overflow or a.pairs + b.pairs > r.solids.capacity;
                }
                self.stats_pending = false;
                i.* += 1;
            };
        };
        r.frame_seconds = @floatCast(self.frame_seconds);
        if (!self.warned) if (unlit(self.environment)) |package| {
            std.log.warn("the environment's {s} not drawn without bagel.{s} in the game's `use`", .{ if (package[0] == 'l') "lamps are" else "dust is", package });
            self.warned = true;
        };
        if (r.water) |*water| water.step = r.frame_seconds;
        try r.render(self.allocator, &frame, self.view(), self.environment);
        self.environment.seconds += self.frame_seconds;
        if (self.stats_set) |i| if (i <= sets.len + shadowmaps.cascade_count and !self.stats_pending) {
            if (i < sets.len)
                frame.readBuffer(sets[i].args, 0, @sizeOf(shared.DrawArgs))
            else if (i == sets.len)
                frame.readBuffer(r.solids.stream.?.args, 0, @sizeOf(shared.Counts))
            else
                frame.readBuffer(r.shadows.counts[i - sets.len - 1], 0, @sizeOf(shared.Counts));
            self.stats_pending = true;
        };
        if (self.capture) frame.readPixels();
        self.capture = false;
        if (self.read) |what| switch (what) {
            .buffer => |b| frame.readBuffer(b[0], 0, b[1]),
            .texture => |t| frame.readTexture(t),
        };
        self.read = null;
        self.present(&frame);
        for (self.slots.items) |*slot| slot.previous = slot.current;
    }

    fn present(self: *App, frame: *gpu.Frame) void {
        if (steps.between.len == 0) return frame.present();
        const made = self.renderer.between.made() orelse return frame.present();
        if (@hasDecl(gpu.Frame, "presentAfter")) {
            const now = platform.now();
            return frame.presentAfter(made, @as(f64, @floatFromInt(self.pace.due(now, true) - now)) / std.time.ns_per_s);
        }
        if (!frame.hold(made)) return;
        const d = self.renderer.device;
        const waited = d.waitHeld();
        platform.sleepUntil(self.pace.due(platform.now(), waited));
        d.showHeld();
        d.showMade();
    }

    pub fn requestDrawStats(self: *App) void {
        self.stats = .{};
        self.stats_set = 0;
        self.stats_pending = false;
    }

    pub fn drawStats(self: *App) ?DrawStats {
        const i = self.stats_set orelse return null;
        if (i <= self.renderer.solids.sets.items.len + shadowmaps.cascade_count) return null;
        self.stats_set = null;
        if (self.renderer.terrain) |*t| {
            self.stats.terrain_patches = t.selection.patches.items.len;
            self.stats.terrain_triangles = t.selection.triangles();
        }
        if (self.renderer.solids.streamed) |*s| self.stats.world_instances = s.loaded();
        return self.stats;
    }

    pub fn keepUp(self: *App, seconds: f64) void {
        const s = if (self.steady) |*s| s else return;
        s.frame(@floatCast(seconds), @floatCast(self.frame_seconds), 1 / self.frame_rate);
        self.relax = s.relax;
        self.renderer.smoothing.share = s.scale();
    }

    fn view(self: *const App) View {
        const c = self.camera;
        var v: View = .tilted(self.renderer.device.size(), c.position, c.target, c.up, c.fov_y, c.near);
        v.lod.threshold_px = self.error_px;
        v.lod.relax = self.relax;
        return v;
    }
};

fn unlit(e: Environment) ?[]const u8 {
    const options = @import("build_options");
    if (!options.own_lights and e.lamps.len > 0) return "lamps";
    if (!options.own_air and e.dust.len > 0) return "dust";
    if (!options.planet and e.planet != null) return "planet";
    return null;
}

fn undrawn(f: Finish) ?[]const u8 {
    const options = @import("build_options");
    var layers = f;
    layers.vary = 0;
    if (!options.own_surface and !std.meta.eql(layers, .{})) return "bagel.layered";
    if (!options.spreads and f.hair > 0) return "bagel.people";
    if (!options.own_textures and f.vary > 0) return "bagel.varied";
    return null;
}
