//! The public API a game imports as `@import("bagel")`.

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
/// Fills a piece of ground with kinds of things, each where it finds what it wants.
pub const settle = scatter.settle;
pub const Settler = scatter.Settler;
pub const Site = scatter.Site;
const world_files = @import("world/files.zig");
const environment = @import("render/environment.zig");

pub const gpu = @import("gpu.zig");
/// Run by the entry points for `--smoke`.
pub const SelfTest = @import("render/selftest.zig").SelfTest;
/// The benchmark's `--split`.
pub const split = @import("render/split.zig");
/// Desktop only; the browser build never references it.
pub const platform = @import("platform/window.zig");
pub const Speaker = @import("platform/speaker.zig").Speaker;
/// The mixer and what it plays, for `App.audio`.
pub const audio = @import("audio/mixer.zig");
/// The open air for `App.audio` to play: wind, water, rain, birds and steps, from what a game says lies around.
pub const nature = @import("audio/nature.zig");
const input = @import("platform/input.zig");
/// Keys held, mouse buttons, mouse movement and wheel, as `App.input` holds them.
pub const Input = input.Input;
/// A key by its position on the keyboard (USB HID usage ID).
pub const Key = input.Key;
pub const Walker = @import("walker.zig").Walker;
pub const MouseButton = input.MouseButton;
pub const name: []const u8 = @import("build_options").name;
/// Whether the build baked light for the game.
pub const baked_light: bool = @import("build_options").baked_light;
/// Meshes selected at build time, including any optional assets.
pub const mesh_names = files.names;

/// Vectors, quaternions and matrices. Right-handed, Y up, metres.
pub const math = @import("math/math.zig");
/// One mesh vertex: position and unit normal.
pub const Vertex = mesh.Vertex;
/// Any triangle mesh: vertices plus a counter-clockwise triangle list.
pub const Mesh = mesh.Mesh;
/// One placed copy of a mesh: position, uniform scale, rotation quaternion.
pub const Instance = shared.Instance;
/// The parts of culling, as `App.renderer.culling` holds them; all on by default.
pub const Culling = shared.Culling;
/// The sun's shadows, as `App.renderer.shadows` holds them; on by default.
pub const Shadows = shadow.Settings;
pub const Show = shadow.Show;
/// Indirect light, as `App.renderer.gi` holds it; on by default.
pub const IndirectLight = @import("render/gi.zig").Settings;
/// Frames a still waits for the light indoors (`Effects.rooms`) to settle.
pub const settled_frames = @import("render/rooms.zig").settled + 16;
/// A bottle, a lens, a tinted sheet, for `App.addGlass`: glass that bends light. For windows see `Pane`, which costs less.
pub const Glass = @import("render/glass.zig").Glass;
/// A piece added with `App.addGlass`, for `App.moveGlass`.
pub const GlassId = @import("render/glass.zig").GlassId;
/// Somebody made by the build's `makePerson`: `App.addPerson`. What keeps him alive, and what he does in a frame.
pub const Person = struct { mesh: MeshId, rig: baked.rigged.Header, bend: usize };
pub const Life = @import("world/life.zig").Life;
pub const Mood = @import("world/life.zig").Mood;
/// Has an arm of a `Person` point somewhere, in what `App.stand` takes.
pub const pointArm = @import("world/limb.zig").pointArm;
pub const Arm = @import("world/limb.zig").Arm;
/// What the joints of a `Person`'s rig are.
pub const Bone = baked.rigged.Bone;
pub const Stance = @import("render/bend.zig").Stance;
/// What lies on, in and under a material: coat, cloth, skin, glow. A material made from code brings its own; see `App.setFinish`.
pub const Finish = baked.Finish;
/// A mesh added with `App.addMesh` or `App.addBakedMesh`.
pub const MeshId = @import("render/renderer.zig").MeshId;
/// The sun, the air, exposure and the tone curve, as `App.environment` holds them.
pub const Environment = environment.Environment;
/// Clouds, fog and wet ground, as `Environment.weather` holds them, with presets.
pub const Weather = environment.Weather;
/// What the air is made of, as `Environment.atmosphere` holds it: more haze and a longer way through it pale the sky.
pub const Atmosphere = environment.Atmosphere;
pub const ToneCurve = environment.ToneCurve;
/// A light that stands somewhere, for `Environment.lamps`.
pub const Lamp = environment.Lamp;
/// A box of dusty air, for `Environment.dust`.
pub const Dust = environment.Dust;
/// A whole planet under the scene, for `Environment.planet`.
pub const Planet = environment.Planet;
/// Glare, depth of field, softness, vignette and grain, as `Environment.lens` holds them.
pub const Lens = environment.Lens;
/// The colour grade after the tone curve, as `Environment.grade` holds it.
pub const Grade = environment.Grade;
/// Dark rooms and bright windows seen together, and dim light taken for white, as `Environment.eyes` holds them.
pub const Eyes = environment.Eyes;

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
    /// What is up in the picture, for a head or a camera that leans.
    up: math.Vec3 = .{ 0, 1, 0 },
    /// Vertical field of view in radians.
    fov_y: f32 = std.math.pi / 3.0,
    /// Distance to the near plane in metres. There is no far plane.
    near: f32 = 0.1,
};

/// What the GPU drew in one frame, summed over every instance set.
pub const DrawStats = struct {
    /// Instances of plain meshes that survived culling.
    instances: u64 = 0,
    /// (instance, cluster) pairs of baked meshes drawn, and how many of them occlusion culling's pass two drew.
    pairs: u64 = 0,
    second_pairs: u64 = 0,
    /// Triangles in those pairs.
    triangles: u64 = 0,
    /// Whether a pair list was offered more pairs than it holds, so some were not drawn.
    overflow: bool = false,
    /// The world's terrain patches drawn, and their triangles.
    terrain_patches: u64 = 0,
    terrain_triangles: u64 = 0,
    /// The world's instances in loaded regions, drawn or not.
    world_instances: u64 = 0,
    /// Instances drawn from their voxel form, and the voxels they drew.
    far_instances: u64 = 0,
    splats: u64 = 0,
    /// Each sun shadow cascade's, as it was last drawn, finest first.
    cascades: [shadow.cascade_count]shadow.Stats = @splat(.{}),
};

/// How `App.drawWorld` draws one kind of object of the world.
pub const WorldKind = struct {
    /// As the world's index names it.
    kind: []const u8,
    /// A baked mesh, as `.meshes` of `addGame` names it.
    mesh: []const u8,
    /// Multiplies every instance's scale.
    scale: f32 = 1,
    /// The mesh's own `Renderer.far.switch_px`: drawn from its voxel form below this many pixels tall.
    switch_px: ?f32 = null,
    /// False for small things that need no voxel form: they keep clusters at every distance and block no indirect light.
    voxels: bool = true,
    /// How its materials move in the wind (`Renderer.setWind`): the foliage's, those alpha-tested or two-sided, and
    /// the rest's. Still by default.
    wind: ?struct { wood: WindResponse, foliage: WindResponse } = null,
    /// Minimum apparent diameter for small, nonessential meshes. Zero disables it.
    minimum_px: f32 = 0,
};

/// How a material moves in the wind, as `WorldKind.wind` and `Renderer.setWind` take it.
pub const WindResponse = @import("render/wind.zig").Response;

/// One layer of the ground `App.drawWorld` blends: what it looks like, and where it lies.
pub const GroundLayer = struct {
    /// A ground set, as `.ground` of `addGame` names it: its textures and their repeat in metres.
    set: []const u8,
    /// The world's map (as its index names it) of how much of the ground is this layer, 0 to 1. Where the
    /// layers' maps do not add up to 1, the shader divides by their sum.
    map: []const u8,
    /// Grass blades the layer grows where it has the weight, if any; `--without grass` leaves them out.
    blades: ?Blades = null,
    /// Optional density of flowering tips, sampled independently of ground coverage.
    flowers: ?[]const u8 = null,
    /// Local height range in metres for parallax mapping. Zero uses the unshifted maps.
    relief: f32 = 0,
    /// Shift the texture about from place to place, so that no repeat shows; for ground without a pattern, as sand is.
    varied: bool = false,
    /// Suppress grass where this material covers the surface.
    excludes_grass: bool = false,
};

pub const Blades = @import("render/grass.zig").Blades;
/// For the entry points' benchmark: blade counts read back.
pub const grass = @import("render/grass.zig");

/// The forest `App.drawWorld` draws past the hand-over from two of the world's maps, instead of its instances.
pub const WorldCanopy = struct {
    /// The world's maps (as its index names them) of the canopy's shape and look (see `format.readMap`), which
    /// a world bake writes from its placement and each kind's voxel form.
    shape: []const u8,
    look: []const u8,
    /// Metres from the camera past which the world's instances give way to the canopy, over the
    /// `Renderer.far.handover_band` metres after it, past which none are drawn. The world's radius
    /// (`App.openWorld`) must reach the band's end, and need reach no further.
    handover: f32,
};

/// The water `App.drawWorld` lays along the world's streams, at the level and to the reach its bake gives them.
/// What it lets through and what it scatters, per metre of water, by colour (red, green, blue).
pub const WorldWater = struct {
    absorption: [3]f32,
    scattering: [3]f32,
};

/// Falling water, for `App.drawFalls`.
pub const Strand = @import("render/falls.zig").Strand;
pub const Sheet = @import("render/falls.zig").Sheet;
pub const falling = @import("world_format").falling;

/// A mark pressed into the ground, for `App.drawMarks`.
pub const Mark = @import("render/marks.zig").Mark;

/// Loose matter that flies, falls and lies about, for `App.drawGrains`, `App.throwGrains` and `App.setSolids`.
pub const GrainKind = @import("render/grains.zig").Kind;
pub const GrainSource = @import("render/grains.zig").Source;
pub const Solid = @import("render/grains.zig").Solid;

/// A thick cloud of powder snow, dust or ash thrown up fast, for `App.drawPlume` and `App.throwPlume`.
pub const PlumeBox = @import("render/plume.zig").Box;
pub const PlumeJet = @import("render/plume.zig").Jet;

/// Loose ground that is ploughed, pressed and piled up, for `App.layPack`.
pub const Pack = @import("render/pack.zig").Desc;

/// A pane of glass, for `App.drawPanes`.
pub const Pane = @import("render/panes.zig").Pane;

/// What stands in the world's water, for `App.setPosts`.
pub const Post = @import("render/live.zig").Post;

/// The sea of `App.drawWorld`: water at one level to the horizon, its waves raised by the wind and running in to the
/// world's shores, where they break. `App.setSea` starts, changes and stops it.
pub const WorldSea = @import("render/sea.zig").Settings;

pub const WorldDrawing = struct {
    /// Kinds not listed are not drawn.
    kinds: []const WorldKind,
    /// The ground's layers, 1 to 8. Each pixel blends at most the three that weigh most there.
    ground: []const GroundLayer,
    /// Null for instances as far as the world's radius and bare ground past it.
    canopy: ?WorldCanopy = null,
    /// Null for no water.
    water: ?WorldWater = null,
    /// Null for no sea.
    sea: ?WorldSea = null,
};

/// Only the specified effects change. Set world-dependent options after drawWorld.
pub const Effects = struct {
    shadows: ?bool = null,
    fine_casters: ?bool = null,
    /// Shadows too fine for the shadow maps, near the eye: a board's lip, a blade of grass on the next.
    contact_shadows: ?bool = null,
    /// With `rooms`, on unless told otherwise: what gaps, folds and feet on a floor take of the bounced light.
    folds: ?bool = null,
    /// The same for leaves, where rays find the light: depth in a carpet of herbs or a heap of litter. Off unless told otherwise.
    leaf_folds: ?bool = null,
    /// Shadow edges that blur with the way to what casts them.
    soft_shadows: ?bool = null,
    indirect_light: ?bool = null,
    screen_bounce: ?bool = null,
    irradiance_volume: ?bool = null,
    /// The light the build baked, where the game has any (`.baked_light` in `addGame`) and the sun stands as it did then.
    baked_light: ?bool = null,
    /// Bounced light that walls block and that turns corners, within some metres of the eye: for games that go indoors.
    rooms: ?bool = null,
    temporal_aa: ?bool = null,
    metering: ?bool = null,
    grass: ?bool = null,
    water: ?bool = null,
    ripples: ?bool = null,
    /// Water near the eye that moves by itself: waves that break and run up, streams that part.
    live_water: ?bool = null,
    grass_range: ?f32 = null,
    voxel_switch_px: ?f32 = null,
    /// How far off, in a mesh's own units, the shapes that rays meet may be; without it a thousandth of the mesh's size. Where a
    /// surface is raised finer than that, flat pieces of the coarse shape shade it. Costs memory. Set it before the first frame.
    ray_detail: ?f32 = null,
    /// How large the world is next to a person's, 1: a quarter for a mouse's. The sun's shadows and the indirect light
    /// are as much finer and reach as much less far, at the same cost.
    world_scale: ?f32 = null,
    /// Metres either side of the eye with the finest shadows, 12 times `world_scale` if not said: less for finer ones there,
    /// and coarser between there and the furthest.
    near_shadows: ?f32 = null,
};

pub const InstanceId = struct { slot: usize, generation: u32 };
const Slot = @import("slots.zig").Slot;

const steps = @import("steps.zig");
const Pace = @import("render/between.zig").Pace;
/// What a package exports that does one of the picture's last steps (docs/packages.md), and the frame it is given.
pub const Step = steps.Step;
pub const Picture = steps.Picture;

/// NAME=PATH of baked meshes that are not beside the executable. For the entry point.
pub fn findMeshes(elsewhere: []const [:0]const u8) void {
    files.elsewhere = elsewhere;
}

/// From the most to the least a frame may cost, but for `auto`, which holds `App.frame_rate`: when the graphics card is too
/// slow for it, first what is far is simplified, then the scene is drawn smaller (src/render/steady.zig).
pub const Quality = enum { auto, ultra, native, high, balanced, fast };

/// Engine state handed to the game's `init` and `update`. An entry point runs
/// `App.init`, `game.init` once, then `game.update` and `App.render` each frame.
pub const App = struct {
    /// Which of the game's packages makes the picture from the one drawn, by its name, or "taa" for the engine's own. Without
    /// this it is the first that runs. One that does not run leaves it to the engine's own, and the log says so.
    pub fn setUpscaler(self: *App, name_of: []const u8) error{NoSuchUpscaler}!void {
        self.renderer.taa.packages = if (std.mem.eql(u8, name_of, "taa")) &.{} else named(steps.rebuild, name_of) orelse return error.NoSuchUpscaler;
        self.cameraCut();
    }

    /// Which of the game's packages makes pictures between the drawn ones, by its name, or "none". Without this it is the
    /// first that runs. It makes the picture smoother and the answer to the player's hand a little later (src/render/between.zig).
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

    /// Gives the world of `drawWorld` a sea, or another one, from the next frame on: `app.setSea(.{})` is all it takes.
    /// Null turns it off, and then it costs nothing; streams and falls stay as they are. The first call and each change of
    /// `level` work out how waves reach the shores, too slow for every frame; the rest may change at any time.
    pub fn setSea(self: *App, sea: ?WorldSea) !void {
        if (self.renderer.terrain == null) return error.NoWorldDrawn;
        try self.renderer.setSea(self.allocator, self.world.?.ground, sea);
    }

    /// Where the lip of the sea's plunging wave comes down when the clock is at 0, from now on: for a wave whose breaking runs on faster or
    /// slower as it goes.
    pub fn setBreak(self: *App, at: [2]f32) void {
        if (self.renderer.water) |*w| if (w.sea) |*s| if (s.settings.plunge) |*wave| {
            wave.at = at;
        };
    }

    /// What stands in the world's water from now on, in place of any before: waves part, pile up and swirl round it. It is
    /// not drawn. Past 32 the rest are left out.
    pub fn setPosts(self: *App, posts: []const Post) !void {
        const w = if (self.renderer.water) |*w| w else return error.NoWater;
        w.live.setPosts(posts);
    }

    /// Moves a baked mesh in the wind: what is cut out or two-sided as `foliage`, the rest as `wood`.
    pub fn setWind(self: *App, id: MeshId, wood: WindResponse, foliage: WindResponse) void {
        for (self.renderer.baked.items[self.renderer.meshes.items[id].baked].materials, 0..) |m, i| {
            self.renderer.setWind(id, @intCast(i), if (m.alpha_cutoff > 0 or m.two_sided != 0) foliage else wood);
        }
    }

    /// Discard temporal history after a teleport or abrupt change in lighting.
    pub fn cameraCut(self: *App) void {
        self.renderer.taa.cut();
        self.renderer.history = null;
    }

    /// `cameraCut` for a camera on the move: `was` is it a frame before the next, whose motion then blurs as that of those
    /// after it does.
    pub fn cameraCutFrom(self: *App, was: Camera) void {
        self.cameraCut();
        const now = self.camera;
        self.camera = was;
        const v = self.view();
        self.camera = now;
        self.renderer.taa.came = .{ v.unjittered, v.lod.eye };
    }

    /// Forgets all that earlier frames left behind, the world's loaded regions too, so the frames after it are those of a
    /// game just started: for still images of several places from one run.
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
        // From out of the world's reach every region is released, so the next load fills the slots in a first load's order.
        const camera = self.camera.position;
        self.camera.position = @splat(1e6);
        try self.loadWorld();
        self.camera.position = camera;
    }

    /// Fixed output-independent presets. Apply after opening the world.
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
            // As many of them as at `high`, whose picture they are enough for.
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
    /// Some of `slots` were given up since they were last looked through.
    removed: bool = false,
    motion: std.ArrayList(shared.Motion) = .empty,
    /// Whether the log has said that a package is missing.
    warned: bool = false,
    cover: std.ArrayList(scatter.Layer) = .empty,
    masks: std.ArrayList([]u8) = .empty,
    /// Set to end the run after this frame.
    quit: bool = false,
    camera: Camera = .{},
    /// What the scene is lit by and how it is exposed; read by every `render`.
    environment: Environment = .{},
    /// Updated by the entry point before each `update`. Stays empty in `--bench`.
    input: Input = .{},
    /// What the game plays its sound through, from its `listen`; null in a run without sound. Set before its `init`.
    audio: ?*audio.Mixer = null,
    /// Set by `--bench` for the view it measures, null otherwise: 0 for the game's usual camera, 1 for eye
    /// height inside the scene, looking through as many layers of it as the game can, 2 for a hilltop looking
    /// across the world. `update` places the camera for it.
    bench_view: ?u32 = null,
    /// Set to have the next `render` read its finished frame back, for `Device.readback`.
    capture: bool = false,
    /// Set to have the next `render` read this buffer (and its size) or texture back instead, for diagnostics.
    read: ?union(enum) { buffer: struct { gpu.Buffer, u64 }, texture: gpu.Texture } = null,
    /// Most error a drawn cluster may show, in pixels.
    error_px: f32 = 1,
    /// How much more a metre of distance allows (`lod.View.relax`): what is close stays as fine, what is far is simplified.
    relax: f32 = 0,
    /// Frames a second that `Quality.auto` holds.
    frame_rate: f32 = 60,
    /// The switch to voxels that the game asked for (`Effects.voxel_switch_px`), which every quality keeps to.
    voxel_switch: f32 = 32,
    /// How it does; null for the other qualities.
    steady: ?Steady = .{},
    /// When drawn pictures are shown, if others are made between them.
    pace: Pace = .{},
    /// Actual elapsed time for interactive rendering. Captures use the fixed default.
    frame_seconds: f64 = 1.0 / 60.0,
    /// The engine's allocator, also for the game's own use.
    allocator: std.mem.Allocator,
    /// The engine's I/O; in the browser every call fails.
    io: std.Io,
    /// Engine-owned; games use the methods below.
    renderer: Renderer,
    /// While `requestDrawStats` is reading back: the sum so far, the set being read (one past the plain meshes'
    /// sets for the pair lists of baked meshes) and whether its read is in flight.
    stats: DrawStats = .{},
    stats_set: ?usize = null,
    stats_pending: bool = false,
    /// Opened by `openWorld`.
    world: ?World = null,
    /// Cleared by `--without canopy`, before the game's `init`: a game then draws its world's forest from its
    /// instances to the horizon, the canopy's reference.
    canopy: bool = true,

    /// Called by the entry point; `device` must outlive the App.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !App {
        var self: App = .{ .allocator = allocator, .io = io, .renderer = try .init(device) };
        self.renderer.taa.packages = steps.rebuild;
        self.renderer.between.packages = steps.between;
        return self;
    }

    /// Called by the entry point. GPU memory goes with the device.
    pub fn deinit(self: *App) void {
        if (self.world) |*w| w.deinit();
        self.slots.deinit(self.allocator);
        self.motion.deinit(self.allocator);
        for (self.masks.items) |mask| self.allocator.free(mask);
        self.masks.deinit(self.allocator);
        self.cover.deinit(self.allocator);
        self.renderer.deinit(self.allocator);
    }

    /// Copies `m` to the GPU.
    pub fn addMesh(self: *App, m: Mesh) !MeshId {
        try mesh.validate(m);
        return self.renderer.addMesh(self.allocator, .{ .vertices = m.vertices, .indices = m.indices, .bounds = mesh.boundingSphere(m.vertices), .color = m.color });
    }

    /// Copies the mesh baked by the build as `mesh_name` (in `.meshes` of `addGame`) to the GPU, with its materials
    /// and textures. Desktop builds read it from `<mesh_name>.bglm` beside the executable; a failure logs which file
    /// and why. Its instances are drawn with clustered LOD: triangles follow each instance's size on screen.
    /// Material textures are drawn at their own size, at most `renderer.texture_size` texels square.
    pub fn addBakedMesh(self: *App, mesh_name: []const u8) !MeshId {
        const blob = try files.load(self.io, self.allocator, mesh_name);
        defer files.free(self.allocator, blob);
        const from = baked.read(blob) catch unreachable;
        const id = try self.renderer.addBakedMesh(self.allocator, from);
        for (from.materials) |m| if (undrawn(m.finish)) |package| {
            std.log.warn("{s}: its finish is not drawn without {s} in the game's `use`", .{ mesh_name, package });
            break;
        };
        // The build's own, which stays: a game may put a name together on its stack. None for a file put there after the build.
        self.renderer.detail.items[self.renderer.meshes.items[id].baked].name = for (files.names) |n| {
            if (std.mem.eql(u8, n, mesh_name)) break n;
        } else "";
        return id;
    }

    /// The same for somebody `makePerson` made, whom `stand` then moves. `reach` is how far any point of him ever goes from
    /// where he was made, metres.
    pub fn addPerson(self: *App, mesh_name: []const u8, reach: f32) !Person {
        const bytes = try files.loadRig(self.io, self.allocator, mesh_name);
        defer self.allocator.free(bytes);
        const rig: baked.rigged.Rig = try .read(bytes);
        const id = try self.addBakedMesh(mesh_name);
        return .{ .mesh = id, .rig = rig.header, .bend = try self.renderer.bend(self.allocator, id, .{ .person = rig }, reach) };
    }

    /// Has every instance of `person` stand so from the next frame on: `Life.advance` gives what one who breathes, blinks and
    /// looks about does.
    /// shortcut: all instances of a mesh do the same; a mesh of his own for each who does not, until crowds matter.
    pub fn stand(self: *App, person: Person, stance: Stance) void {
        self.renderer.bender.?.stand(self.renderer.device, person.bend, stance);
    }

    /// Uses the light the build baked (`.baked_light` in `addGame`) from the next frame on. Called by the entry point.
    pub fn loadLight(self: *App) !void {
        const bytes = try files.loadLight(self.io, self.allocator);
        defer self.allocator.free(bytes);
        self.renderer.clipmap.baked = try .init(self.renderer.device, bytes);
    }

    /// Writes the scene as the last frame drew it, for the build to bake its light from, to `path`. Called by the entry point.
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

    /// Draws `instances` of `m` as glass every frame from now on: what is behind shows through, bent, tinted and in the order
    /// it lies, and what is before it is mirrored. Any package or none will do. It casts no shadow, and the lens's blur takes
    /// it for as far off as what is behind it. Returns the first instance's id; the others' follow it.
    pub fn addGlass(self: *App, m: Mesh, glass: Glass, instances: []const Instance) !GlassId {
        try mesh.validate(m);
        return self.renderer.addGlass(self.allocator, m, glass, instances);
    }

    /// Puts one of the instances of `addGlass` elsewhere from the next frame on; one of scale 0 is not drawn.
    pub fn moveGlass(self: *App, id: GlassId, to: Instance) !void {
        const g = if (self.renderer.glass) |*g| g else return error.InvalidGlass;
        if (id >= g.pieces.items.len) return error.InvalidGlass;
        g.move(self.renderer.device, id, to);
    }

    /// `addGlass` with a mesh the build baked, in full detail at every distance and without its materials.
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

    /// Changes the finish of a baked mesh's material from the next frame on, every frame if need be: a lamp lit, a street
    /// wet. `material` counts from 0 in the order the mesh's glTF first uses them. Fails in a game without the package that
    /// draws it (`bagel.layered` or `bagel.varied`).
    pub fn setFinish(self: *App, m: MeshId, material: u32, finish: Finish) !void {
        if (undrawn(finish) != null) return error.FinishNotDrawn;
        if (!finish.valid()) return error.InvalidFinish;
        const r = &self.renderer;
        if (m >= r.meshes.items.len or r.meshes.items[m] != .baked) return error.InvalidMesh;
        if (material >= r.baked.items[r.meshes.items[m].baked].materials.len) return error.InvalidMaterial;
        r.setFinish(m, material, finish);
    }

    /// Frees a mesh and takes its individual instances (`addInstance`) away: for what a game is done with. Not for a mesh
    /// with a static batch, the world's kinds or ground cover.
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

    /// Load a mesh with screen-space limits. Landmarks keep cluster LOD beyond the canopy. It keeps no voxel form:
    /// thousands of small instances would each cost the indirect light's lists an entry and shade nothing.
    pub fn addDetailMesh(self: *App, name_: []const u8, limits: struct { minimum_px: f32 = 0, landmark: bool = false, mineral: bool = false }) !MeshId {
        const id = try self.addBakedMesh(name_);
        self.renderer.setMinimum(id, limits.minimum_px);
        const detail = &self.renderer.detail.items[self.renderer.meshes.items[id].baked];
        detail.mineral = limits.mineral;
        detail.voxels = false;
        if (limits.landmark) self.renderer.setSwitch(id, -1);
        return id;
    }

    /// Opens the world named in `.world` of `addGame`, which then keeps the regions within `radius` metres
    /// of the camera position given to `World.update` loaded. Desktop builds read it from `world/` beside
    /// the executable; a failure logs which file and why.
    pub fn openWorld(self: *App, radius: f32) !*World {
        if (self.world != null) return error.WorldAlreadyOpen;
        self.world = try World.open(self.allocator, self.io, try world_files.source(self.io), radius);
        return &self.world.?;
    }

    /// Draws the world `openWorld` opened, from the next `render` on: its terrain, and its kinds of object with
    /// baked meshes, as their regions stream in. From then on `render` calls `World.update` with the camera's
    /// position, so the game no longer does. A failure logs which name and why.
    pub fn drawWorld(self: *App, d: WorldDrawing) !void {
        const w = if (self.world) |*w| w else return error.NoWorldOpen;
        const kinds = try self.allocator.alloc(@import("render/streamed.zig").Kind, w.index.kinds.count);
        defer self.allocator.free(kinds);
        @memset(kinds, .{ .mesh = null });
        // Each mesh is loaded once, however many kinds share it.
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

    /// Draws falling water, `strands` that drop free of a lip and `sheets` that run over rock and ground, in place of any
    /// drawn before; it moves with `environment.seconds`.
    pub fn drawFalls(self: *App, strands: []const Strand, sheets: []const Sheet) !void {
        try self.renderer.drawFalls(self.allocator, strands, sheets);
    }

    /// Presses `marks` into the ground of `drawWorld`, in place of any before. `stamps` are square pictures of `side` texels,
    /// RGBA, one after the other: red the height, 128 level with the ground, green how much of it lies loose, which is
    /// `lighter` times as light.
    pub fn drawMarks(self: *App, marks: []const Mark, stamps: []const u8, side: u32, lighter: f32) !void {
        try self.renderer.drawMarks(self.allocator, marks, stamps, side, lighter);
    }

    /// Makes room for grains of snow, dust, sand and the like of `kinds`, at most 8 and a million grains in all, in place of
    /// any before. They cost nothing while none are about.
    pub fn drawGrains(self: *App, kinds: []const GrainKind) !void {
        try self.renderer.drawGrains(kinds);
    }

    /// Throws grains in the next frame, from up to 64 sources; a source that keeps throwing is given every frame.
    pub fn throwGrains(self: *App, source: GrainSource) void {
        self.renderer.grains.?.throw(source);
    }

    /// Makes room for a thick cloud in a box about the camera, in place of any before; null takes it away. It costs nothing
    /// while there is none of it about. Grains are for what can be told apart, a plume for what cannot.
    /// The game must ask for `.extras = .{ .plumes = true }` in its build.
    pub fn drawPlume(self: *App, box: ?PlumeBox) !void {
        try self.renderer.drawPlume(box);
    }

    /// Throws up more of it in the next frame, from up to 16 jets; one that keeps on is given every frame.
    pub fn throwPlume(self: *App, jet: PlumeJet) void {
        self.renderer.plume.?.throw(jet);
    }

    /// Lays loose ground over the scene, in place of any before: snow, sand or mud that `setSolids`' solids plough and
    /// press. Laid again with as many heights, it takes no more memory. What flew before is gone.
    /// Null takes it away. Not on the web yet.
    pub fn layPack(self: *App, pack: ?Pack) !void {
        try self.renderer.layPack(self.allocator, pack);
    }

    /// What grains meet besides what is seen, and what goes through loose ground: up to 64 boxes and balls, in place of any
    /// before.
    pub fn setSolids(self: *App, solids: []const Solid) void {
        if (self.renderer.grains) |*g| g.setSolids(solids);
        if (self.renderer.pack) |*p| p.setSolids(solids);
    }

    /// Draws panes of glass, in place of any drawn before. `dirt` is a square map of RGBA texels, sRGB, that they share:
    /// the dirt's colour, and in alpha how much it covers; one clear texel will do. Rooms (`Effects.rooms`) get less light
    /// through them for it.
    pub fn drawPanes(self: *App, panes: []const Pane, dirt: []const u8) !void {
        try self.renderer.drawPanes(self.allocator, panes, dirt);
    }

    /// Puts pane `i` of those `drawPanes` was given elsewhere, as when a door swings.
    pub fn setPane(self: *App, i: usize, pane: Pane) void {
        self.renderer.panes.?.panes[i] = pane;
    }

    /// Updates the world until every region within its radius of the camera is loaded and on the GPU. For
    /// benchmarks and loading screens; `render` otherwise loads a few regions a frame without waiting.
    pub fn loadWorld(self: *App) !void {
        const w = if (self.world) |*w| w else return;
        // Two updates in a row with nothing to show, after waiting for the reads, mean nothing is missing.
        var quiet: u32 = 0;
        while (quiet < 2) {
            const changes = try w.update(self.camera.position);
            self.renderer.applyWorld(changes);
            w.wait();
            quiet = if (changes.len == 0) quiet + 1 else 0;
        }
    }

    /// Copies `instances` to the GPU, to be drawn with `m` every frame from now on.
    pub fn addInstances(self: *App, m: MeshId, instances: []const Instance) !void {
        if (m >= self.renderer.meshes.items.len) return error.InvalidMesh;
        try self.renderer.addInstances(self.allocator, m, instances);
    }

    /// Copies an R8 probability map on the world's grid and streams nearby groups of baked meshes.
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

    /// Individually editable objects. Use addInstances for static batches.
    pub fn addInstance(self: *App, m: MeshId, value: Instance) !InstanceId {
        const r = &self.renderer;
        // Before anything lands behind them: a scene takes all of itself away and the next one adds its own within one frame.
        if (self.removed) self.trim();
        if (m >= r.meshes.items.len) return error.InvalidMesh;
        for (self.slots.items, 0..) |*slot, i| {
            if (slot.active or slot.mesh != m and !slot.free) continue;
            // A slot whose mesh is gone takes any other of its kind.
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

    /// Whether its mesh is bent in the frame to come.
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

    /// Draws one frame of the scene from `camera`, lit by `environment`, with culling.
    pub fn render(self: *App) !void {
        const r = &self.renderer;
        const device = r.device;
        // The instances are all sent anew in this frame, so now fewer of them cost nothing.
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
                    // Pass one and pass two share each list's room.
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

    /// Shows the frame; with a picture made before it, first the last frame's own at its time, then the made one.
    fn present(self: *App, frame: *gpu.Frame) void {
        if (steps.between.len == 0) return frame.present();
        const made = self.renderer.between.made() orelse return frame.present();
        if (@hasDecl(gpu.Frame, "presentAfter")) {
            // The system keeps the time.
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

    /// Starts reading back what the GPU draws, one instance set per frame from the next `render` on.
    pub fn requestDrawStats(self: *App) void {
        self.stats = .{};
        self.stats_set = 0;
        self.stats_pending = false;
    }

    /// The sum `requestDrawStats` started, once every set is read back; null until then.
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

    /// For the entry point, after a frame that took the graphics card `seconds`.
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

/// The package it takes to draw what `e` has standing about, if the game has none that does that part.
fn unlit(e: Environment) ?[]const u8 {
    const options = @import("build_options");
    if (!options.own_lights and e.lamps.len > 0) return "lamps";
    if (!options.own_air and e.dust.len > 0) return "dust";
    if (!options.planet and e.planet != null) return "planet";
    return null;
}

/// The package it takes to draw all of `f`, if the game has none that does that part.
fn undrawn(f: Finish) ?[]const u8 {
    const options = @import("build_options");
    var layers = f;
    layers.vary = 0;
    if (!options.own_surface and !std.meta.eql(layers, .{})) return "bagel.layered";
    if (!options.spreads and f.hair > 0) return "bagel.people";
    if (!options.own_textures and f.vary > 0) return "bagel.varied";
    return null;
}
