const std = @import("std");
const baked = @import("baked");
const Renderer = @import("render/renderer.zig").Renderer;
const View = @import("render/renderer.zig").View;
const list_count = @import("render/renderer.zig").list_count;
const mesh = @import("render/mesh.zig");
const shared = @import("render/shared.zig");
const shadow = @import("render/shadow.zig");
const Steady = @import("render/steady.zig").Steady;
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
pub const audio = @import("audio/mixer.zig");
pub const nature = @import("audio/nature.zig");
const input = @import("platform/input.zig");
pub const Input = input.Input;
pub const Key = input.Key;
pub const Walker = @import("walker.zig").Walker;
pub const MouseButton = input.MouseButton;
pub const name: []const u8 = @import("build_options").name;
pub const baked_light: bool = @import("build_options").baked_light;
pub const mesh_names = files.names;

pub const math = @import("math/math.zig");
pub const Vertex = mesh.Vertex;
pub const Mesh = mesh.Mesh;
pub const Instance = shared.Instance;
pub const Culling = shared.Culling;
pub const Shadows = shadow.Settings;
pub const Show = shadow.Show;
pub const IndirectLight = @import("render/gi.zig").Settings;
pub const settled_frames = @import("render/rooms.zig").settled + 16;
pub const Glass = @import("render/glass.zig").Glass;
pub const GlassId = @import("render/glass.zig").GlassId;
pub const Person = struct { mesh: MeshId, rig: baked.rigged.Header, bend: usize };
pub const Life = @import("world/life.zig").Life;
pub const Mood = @import("world/life.zig").Mood;
pub const pointArm = @import("world/limb.zig").pointArm;
pub const Arm = @import("world/limb.zig").Arm;
pub const Bone = baked.rigged.Bone;
pub const Stance = baked.rigged.Stance;
pub const Finish = baked.Finish;
pub const MeshId = @import("render/renderer.zig").MeshId;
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
    cascades: [shadow.cascade_count]shadow.Stats = @splat(.{}),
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
pub const falling = @import("world_format").falling;

pub const Mark = @import("render/marks.zig").Mark;

pub const GrainKind = @import("render/grains.zig").Kind;
pub const GrainSource = @import("render/grains.zig").Source;
pub const Solid = @import("render/grains.zig").Solid;

pub const PlumeBox = @import("render/plume.zig").Box;
pub const PlumeJet = @import("render/plume.zig").Jet;

pub const Pack = @import("render/pack.zig").Desc;

pub const Pane = @import("render/panes.zig").Pane;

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

pub const Quality = enum { auto, ultra, native, high, balanced, fast };

pub const App = struct {
    pub fn setUpscaler(self: *App, name_of: []const u8) error{NoSuchUpscaler}!void {
        self.renderer.taa.packages = if (std.mem.eql(u8, name_of, "taa")) &.{} else named(steps.rebuild, name_of) orelse return error.NoSuchUpscaler;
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
        if (options.shadows) |v| r.shadows.enabled = v;
        if (options.fine_casters) |v| r.shadows.fine_casters = v;
        if (options.contact_shadows) |v| r.shadows.contact = v;
        if (options.folds) |v| r.shadows.folds = v;
        if (options.leaf_folds) |v| r.gi.leaf_folds = v;
        if (options.soft_shadows) |v| r.shadows.soft = v;
        if (options.indirect_light) |v| r.gi.enabled = v;
        if (options.screen_bounce) |v| r.gi.screen_bounce = v;
        if (options.irradiance_volume) |v| r.gi.irradiance_volume = v;
        if (options.baked_light) |v| r.gi.baked = v;
        if (options.rooms) |v| r.gi.rooms = v;
        if (options.temporal_aa) |v| r.taa.on = v;
        if (options.metering) |v| r.meter.on = v;
        if (options.voxel_switch_px) |v| {
            self.voxel_switch = v;
            r.far.switch_px = v;
        }
        if (options.ray_detail) |v| r.gi.ray_detail = v;
        if (options.world_scale) |v| {
            r.shadows.reach = .{ .near = 12 * v, .far = 1000 * v };
            r.gi.scale = v;
        }
        if (options.near_shadows) |v| r.shadows.reach.near = v;
        if (r.grass) |*g| {
            if (options.grass) |v| g.on = v;
            if (options.grass_range) |v| g.range_scale = v;
        }
        if (r.water) |*w| {
            if (options.water) |v| w.on = v;
            if (options.ripples) |v| w.ripples = v;
            if (options.live_water) |v| w.live.on = v;
        }
        r.cascades.invalidate();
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
        for (self.renderer.baked.items[self.renderer.meshes.items[id].baked].materials, 0..) |m, i| {
            self.renderer.setWind(id, @intCast(i), if (m.alpha_cutoff > 0 or m.two_sided != 0) foliage else wood);
        }
    }

    pub fn cameraCut(self: *App) void {
        self.renderer.taa.cut();
        self.renderer.history = null;
    }

    pub fn cameraCutFrom(self: *App, was: Camera) void {
        self.cameraCut();
        const now = self.camera;
        self.camera = was;
        const v = self.view();
        self.camera = now;
        self.renderer.taa.came = .{ v.unjittered, v.lod.eye };
    }

    pub fn restart(self: *App) !void {
        self.cameraCut();
        const r = &self.renderer;
        const c = &r.clipmap;
        c.built = @splat(null);
        c.stale = @splat(false);
        c.lit = null;
        c.resweep = true;
        c.next = 0;
        c.last = null;
        c.frame = 0;
        c.probes_valid = false;
        if (c.rooms) |*rooms| rooms.near.reset();
        r.cascades.drawn = @splat(null);
        r.cascades.swept = null;
        r.cascades.next = 0;
        r.sky.clouds = .{ 0, 0 };
        r.sky.clouds_at = null;
        r.sky.built = null;
        if (r.cascade) |*fall| fall.fresh = true;
        if (r.water) |*w| {
            w.time = 0;
            w.live.restart();
        }
        if (r.grains) |*g| g.restart();
        if (r.plume) |*p| p.sweep();
        if (r.pack) |*p| try p.again(r.device, self.allocator, p.desc);
        r.meter.restart(r.device);
        if (self.steady != null) {
            self.steady = .{};
            self.relax = 0;
            r.taa.share = 1;
        }
        for (self.cover.items) |*layer| layer.center = null;
        const camera = self.camera.position;
        self.camera.position = @splat(1e6);
        try self.loadWorld();
        self.camera.position = camera;
    }

    pub fn setQuality(self: *App, quality: Quality) void {
        const taa = &self.renderer.taa;
        self.steady = if (quality == .auto) .{} else null;
        self.relax = 0;
        taa.share = 1;
        taa.scale = switch (quality) {
            .auto => null,
            .ultra, .native => 1,
            .high => 2.0 / 3.0,
            .balanced => 0.85,
            .fast => 2.0 / 3.0,
        };
        const far = &self.renderer.far;
        if (far.switch_px > 0) far.switch_px = self.voxel_switch * @as(f32, switch (quality) {
            .high => 50.0 / 32.0,
            else => 1,
        });
        far.voxel_limit_px = if (quality == .high) 3 else 2;
        self.renderer.gi.bounce_stride = switch (quality) {
            .fast => 4,
            .high, .balanced => 3,
            else => 2,
        };
        self.renderer.gi.indoors = switch (quality) {
            .ultra => .{ .stride = 2, .tile = 8, .turns = 1, .rays = 4, .lines = 4, .ray_stride = 1 },
            .native => .{ .stride = 4, .tile = 24 },
            .fast => .{ .stride = 4, .tile = 24 },
            else => .{},
        };
        self.renderer.shadows.behind = switch (quality) {
            .auto, .ultra, .native => 0.5,
            else => 2,
        };
        self.renderer.live_detail = switch (quality) {
            .ultra => .{ .side = 768, .foam_side = 3072, .flecks = 9 << 16, .clumps = 1 << 15 },
            else => .{},
        };
        self.renderer.loose = switch (quality) {
            .ultra => .{ .cell = 0.0075, .grains = 1.6 },
            .high => .{ .cell = 0.0125, .grains = 0.6 },
            .balanced => .{ .cell = 0.0125, .grains = 0.75 },
            .fast => .{ .cell = 0.02, .grains = 0.35 },
            else => .{},
        };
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
        if (self.renderer.canopy != null) self.renderer.far.handover = self.renderer.canopy_start * @as(f32, switch (quality) {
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
        taa.cut();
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
    steady: ?Steady = .{},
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
        self.renderer.taa.packages = steps.rebuild;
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
        try mesh.validate(m);
        return self.renderer.addMesh(self.allocator, .{ .vertices = m.vertices, .indices = m.indices, .bounds = mesh.boundingSphere(m.vertices), .color = m.color });
    }

    pub fn addBakedMesh(self: *App, mesh_name: []const u8) !MeshId {
        const blob = try files.load(self.io, self.allocator, mesh_name);
        defer files.free(self.allocator, blob);
        const from = baked.read(blob) catch unreachable;
        const id = try self.renderer.addBakedMesh(self.allocator, from);
        for (from.materials) |m| if (undrawn(m.finish)) |package| {
            std.log.warn("{s}: its finish is not drawn without {s} in the game's `use`", .{ mesh_name, package });
            break;
        };
        self.renderer.detail.items[self.renderer.meshes.items[id].baked].name = for (files.names) |n| {
            if (std.mem.eql(u8, n, mesh_name)) break n;
        } else "";
        return id;
    }

    pub fn addPerson(self: *App, mesh_name: []const u8, reach: f32) !Person {
        const bytes = try files.loadRig(self.io, self.allocator, mesh_name);
        defer self.allocator.free(bytes);
        const rig: baked.rigged.Rig = try .read(bytes);
        const id = try self.addBakedMesh(mesh_name);
        return .{ .mesh = id, .rig = rig.header, .bend = try self.renderer.bend(self.allocator, id, .{ .person = rig }, reach) };
    }

    pub fn conditions(self: *const App) nature.Conditions {
        const e = self.environment;
        return .{ .hour = e.time_of_day, .seconds = e.seconds, .wind_speed = e.weather.wind_speed, .wind_direction = e.weather.wind_direction };
    }

    pub fn stand(self: *App, person: Person, stance: Stance) void {
        self.renderer.bender.?.stand(self.renderer.device, person.bend, stance);
    }

    pub fn loadLight(self: *App) !void {
        const bytes = try files.loadLight(self.io, self.allocator);
        defer self.allocator.free(bytes);
        self.renderer.clipmap.baked = try .init(self.renderer.device, bytes);
    }

    pub fn writeLightScene(self: *App, path: []const u8) !void {
        const r = &self.renderer;
        var frame = try r.device.beginFrame() orelse return error.NoFrame;
        self.read = .{ .texture = try bakedlight.drawSky(r.device, r, &frame) };
        frame.present();
        try self.render();
        const bytes = for (0..10_000) |_| {
            if (r.device.readback()) |b| break b;
            platform.sdl.SDL_Delay(1);
        } else return error.NoReadback;
        const sky = try self.allocator.alloc([4]f16, bytes.len / 8);
        defer self.allocator.free(sky);
        @memcpy(std.mem.sliceAsBytes(sky), bytes[0 .. sky.len * 8]);
        try bakedlight.writeScene(self.allocator, self.io, r, self.environment, sky, path);
    }

    pub fn addGlass(self: *App, m: Mesh, glass: Glass, instances: []const Instance) !GlassId {
        try mesh.validate(m);
        return self.renderer.addGlass(self.allocator, m, glass, instances);
    }

    pub fn moveGlass(self: *App, id: GlassId, to: Instance) !void {
        const g = if (self.renderer.glass) |*g| g else return error.InvalidGlass;
        if (id >= g.pieces.items.len) return error.InvalidGlass;
        g.move(self.renderer.device, id, to);
    }

    pub fn addBakedGlass(self: *App, mesh_name: []const u8, glass: Glass, instances: []const Instance) !GlassId {
        const a = self.allocator;
        const blob = try files.load(self.io, a, mesh_name);
        defer files.free(a, blob);
        const from = baked.read(blob) catch unreachable;
        var vertices: std.ArrayList(Vertex) = .empty;
        defer vertices.deinit(a);
        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(a);
        for (0..from.places.len + 1) |n| {
            const place: ?baked.Place = if (n == 0) null else from.places[n - 1];
            const shape = if (place) |p| from.part(p.part) else from;
            const first: u32 = @intCast(vertices.items.len);
            for (shape.vertices) |v| try vertices.append(a, if (place) |p| .{ .position = p.point(v.position), .normal = p.way(v.normal) } else .{ .position = v.position, .normal = v.normal });
            for (shape.clusters) |c| if (c.self_error == 0) {
                for (shape.indices[c.index_offset..][0 .. c.triangleCount() * 3]) |i| try indices.append(a, first + i);
            };
        }
        return self.addGlass(.{ .vertices = vertices.items, .indices = indices.items }, glass, instances);
    }

    pub fn setFinish(self: *App, m: MeshId, material: u32, finish: Finish) !void {
        if (undrawn(finish) != null) return error.FinishNotDrawn;
        if (!finish.valid()) return error.InvalidFinish;
        const r = &self.renderer;
        if (m >= r.meshes.items.len or r.meshes.items[m] != .baked) return error.InvalidMesh;
        if (material >= r.baked.items[r.meshes.items[m].baked].materials.len) return error.InvalidMaterial;
        r.setFinish(m, material, finish);
    }

    pub fn removeMesh(self: *App, m: MeshId) !void {
        if (m >= self.renderer.meshes.items.len) return error.InvalidMesh;
        for (self.slots.items) |*slot| if (slot.mesh == m) {
            self.writeInstance(slot, .{ .position = @splat(0), .scale = 0, .rotation = .{ 0, 0, 0, 1 } });
            if (slot.active) slot.generation +%= 1;
            slot.active = false;
            slot.free = true;
        };
        self.renderer.removeMesh(self.allocator, m);
    }

    pub fn addDetailMesh(self: *App, name_: []const u8, limits: struct { minimum_px: f32 = 0, landmark: bool = false, mineral: bool = false }) !MeshId {
        const id = try self.addBakedMesh(name_);
        self.renderer.setMinimum(id, limits.minimum_px);
        const detail = &self.renderer.detail.items[self.renderer.meshes.items[id].baked];
        detail.mineral = limits.mineral;
        detail.voxels = false;
        if (limits.landmark) self.renderer.setSwitch(id, -1);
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
            if (!k.voxels) self.renderer.detail.items[self.renderer.meshes.items[entry.value_ptr.*].baked].voxels = false;
            if (k.switch_px) |px| self.renderer.setSwitch(entry.value_ptr.*, px);
            if (k.wind) |wind| self.setWind(entry.value_ptr.*, wind.wood, wind.foliage);
            if (k.minimum_px > 0) self.renderer.setMinimum(entry.value_ptr.*, k.minimum_px);
            kinds[i] = .{ .mesh = self.renderer.meshes.items[entry.value_ptr.*].baked, .scale = k.scale };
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
        if (w.radius < c.handover + self.renderer.far.handover_band) {
            std.log.err("drawWorld: the world's radius, {d} m, ends before the canopy's hand-over and its band, {d} m", .{ w.radius, c.handover + self.renderer.far.handover_band });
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

    pub fn drawMarks(self: *App, marks: []const Mark, stamps: []const u8, side: u32, lighter: f32) !void {
        try self.renderer.drawMarks(self.allocator, marks, stamps, side, lighter);
    }

    pub fn drawGrains(self: *App, kinds: []const GrainKind) !void {
        try self.renderer.drawGrains(kinds);
    }

    pub fn throwGrains(self: *App, source: GrainSource) void {
        self.renderer.grains.?.throw(source);
    }

    pub fn drawPlume(self: *App, box: ?PlumeBox) !void {
        try self.renderer.drawPlume(box);
    }

    pub fn throwPlume(self: *App, jet: PlumeJet) void {
        self.renderer.plume.?.throw(jet);
    }

    pub fn layPack(self: *App, pack: ?Pack) !void {
        try self.renderer.layPack(self.allocator, pack);
    }

    pub fn setSolids(self: *App, solids: []const Solid) void {
        if (self.renderer.grains) |*g| g.setSolids(solids);
        if (self.renderer.pack) |*p| p.setSolids(solids);
    }

    pub fn drawPanes(self: *App, panes: []const Pane, dirt: []const u8) !void {
        try self.renderer.drawPanes(self.allocator, panes, dirt);
    }

    pub fn setPane(self: *App, i: usize, pane: Pane) void {
        self.renderer.panes.?.panes[i] = pane;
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
        if (m >= self.renderer.meshes.items.len) return error.InvalidMesh;
        try self.renderer.addInstances(self.allocator, m, instances);
    }

    pub fn addGroundCover(self: *App, mask: []const u8, layers: []const Scatter) !void {
        const w = if (self.world) |*w| w else return error.NoWorldOpen;
        if (mask.len != @as(usize, w.index.texels) * w.index.texels) return error.InvalidMask;
        const r = &self.renderer;
        var count: usize = 0;
        for (layers) |l| {
            if (l.mesh >= r.meshes.items.len or r.meshes.items[l.mesh] != .baked) return error.InvalidMesh;
            if (l.rule.capacity() == 0 or !(l.rule.scale > 0)) return error.InvalidScatter;
            count = try std.math.add(usize, count, l.rule.capacity());
        }
        if (count == 0) return;
        const a = self.allocator;
        const limit = @import("render/renderer.zig").max_instances;
        const reserved = if (r.streamed) |*world_| world_.capacity() else 0;
        if (count > limit -| reserved -| r.baked_instances.items.len) return error.TooManyInstances;
        try r.baked_instances.ensureUnusedCapacity(a, count);
        try r.instance_meshes.ensureUnusedCapacity(a, count);
        try self.cover.ensureUnusedCapacity(a, layers.len);
        try self.masks.ensureUnusedCapacity(a, 1);
        const copy = try a.dupe(u8, mask);
        self.masks.appendAssumeCapacity(copy);
        for (layers) |l| {
            self.cover.appendAssumeCapacity(.{ .rule = l.rule, .mask = copy, .start = r.baked_instances.items.len });
            const capacity = l.rule.capacity();
            r.instance_meshes.appendNTimesAssumeCapacity(r.meshes.items[l.mesh].baked, capacity);
            r.baked_instances.items.len += capacity;
        }
        r.stale = true;
    }

    fn trim(self: *App) void {
        const r = &self.renderer;
        const left = @import("slots.zig").trimmed(self.slots.items, r.baked_instances.items.len);
        if (left != r.baked_instances.items.len) r.stale = true;
        r.baked_instances.shrinkRetainingCapacity(left);
        r.instance_meshes.shrinkRetainingCapacity(left);
        self.removed = false;
    }

    pub fn addInstance(self: *App, m: MeshId, value: Instance) !InstanceId {
        const r = &self.renderer;
        if (self.removed) self.trim();
        if (m >= r.meshes.items.len) return error.InvalidMesh;
        for (self.slots.items, 0..) |*slot, i| {
            if (slot.active or slot.mesh != m and !slot.free) continue;
            if (slot.plain != (r.meshes.items[m] == .plain)) continue;
            if (slot.index) |index| {
                if (slot.free) switch (r.meshes.items[m]) {
                    .plain => r.sets.items[index].mesh = m,
                    .baked => |b| {
                        r.instance_meshes.items[index] = b;
                        r.stale = true;
                    },
                };
            } else {
                slot.index = r.baked_instances.items.len;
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
        const plain = r.meshes.items[m] == .plain;
        const index = if (plain) r.sets.items.len else r.baked_instances.items.len;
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
        if (slot.plain) r.device.writeBuffer(r.sets.items[index].instances, 0, std.mem.asBytes(&value)) else r.moveInstance(index, value);
    }

    fn isBent(self: *const App, slot: Slot) bool {
        const bender = if (self.renderer.bender) |*b| b else return false;
        return switch (self.renderer.meshes.items[slot.mesh]) {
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
        if (r.stale) self.trim();
        if (r.streamed != null) r.applyWorld(try self.world.?.update(self.camera.position));
        for (self.cover.items) |*layer| layer.update(self.world.?.ground, self.world.?.index.texels, self.camera.position, r);
        self.motion.clearRetainingCapacity();
        for (self.slots.items) |slot| if (slot.active and slot.current.scale != 0 and self.isBent(slot)) r.stirInstance(slot.index.?);
        if (r.taa.on and r.taa.last != null) for (self.slots.items) |slot| {
            if (!slot.active or slot.current.scale == 0) continue;
            const bent = self.isBent(slot);
            if (std.meta.eql(slot.current, slot.previous) and !bent) continue;
            const key: u32 = @intCast(slot.index.?);
            try self.motion.append(self.allocator, .{ .key = if (slot.plain) key | 0x80000000 else key, .bent = @intFromBool(bent), .current = slot.current, .previous = slot.previous });
        };
        std.mem.sort(shared.Motion, self.motion.items, {}, shared.Motion.lessThan);
        try r.taa.setMotion(device, self.motion.items);
        var frame = try device.beginFrame() orelse return;
        const sets = r.sets.items;
        if (self.stats_set) |*i| if (i.* <= sets.len + shadow.cascade_count) {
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
                        if (l >= list_count) self.stats.second_pairs += a.draw.instance_count;
                        self.stats.triangles += a.triangles;
                    }
                    for (args[0..list_count], args[list_count..]) |a, b| self.stats.overflow = self.stats.overflow or a.pairs + b.pairs > r.capacity;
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
        if (self.stats_set) |i| if (i <= sets.len + shadow.cascade_count and !self.stats_pending) {
            if (i < sets.len)
                frame.readBuffer(sets[i].args, 0, @sizeOf(shared.DrawArgs))
            else if (i == sets.len)
                frame.readBuffer(r.stream.?.args, 0, @sizeOf(shared.Counts))
            else
                frame.readBuffer(r.cascades.counts[i - sets.len - 1], 0, @sizeOf(shared.Counts));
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
        if (i <= self.renderer.sets.items.len + shadow.cascade_count) return null;
        self.stats_set = null;
        if (self.renderer.terrain) |*t| {
            self.stats.terrain_patches = t.selection.patches.items.len;
            self.stats.terrain_triangles = t.selection.triangles();
        }
        if (self.renderer.streamed) |*s| self.stats.world_instances = s.loaded();
        return self.stats;
    }

    pub fn keepUp(self: *App, seconds: f64) void {
        const s = if (self.steady) |*s| s else return;
        s.frame(@floatCast(seconds), @floatCast(self.frame_seconds), 1 / self.frame_rate);
        self.relax = s.relax;
        self.renderer.taa.share = s.scale();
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
