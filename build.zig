const std = @import("std");
const parts = @import("src/parts.zig");

/// What a game's `use` takes: the engine's packages, or its own (src/parts.zig).
pub const Package = parts.Package;
pub const Clashes = parts.Clashes;
pub const realistic = parts.realistic;
pub const haze = parts.haze;
pub const dust = parts.dust;
pub const daylight = parts.daylight;
pub const lamps = parts.lamps;
pub const cel = parts.cel;
pub const layered = parts.layered;
pub const people = parts.people;
pub const plain = parts.plain;
pub const varied = parts.varied;
pub const dome = parts.dome;
pub const planet = parts.planet;

pub const Gpu = parts.Gpu;
/// What `Package.make` is told.
pub const Kit = parts.Kit;

/// What only some games need and would put lines in the shaders of all the others: left out unless a game asks.
pub const Extras = struct {
    /// `Lens.wide`: the true picture of a fisheye or an action camera.
    wide_lens: bool = false,
    /// `App.drawPlume`: thick clouds of powder, dust or ash thrown up fast.
    plumes: bool = false,
};

pub const Game = struct {
    name: []const u8,
    /// The file that declares the game's `init` and `update`.
    root: std.Build.LazyPath,
    /// Meshes baked on the build machine for clustered LOD. The game adds each with `app.addBakedMesh(name)`.
    meshes: []const MeshSource = &.{},
    /// `meshes` as `bakeMeshes` already baked them, when the project needs the blobs itself, as a world generator
    /// reading the voxel forms does; null to bake them here.
    baked: ?Blobs = null,
    /// A baked world's folder (`index.bin` and the files it lists; see src/world/format.zig), often the
    /// output of a generator the project runs at build time. The game opens it with `app.openWorld`.
    /// Desktop builds install it beside the executable as `world/`; the browser build embeds it.
    world: ?std.Build.LazyPath = null,
    /// The world the browser build embeds instead of `world`, usually a smaller one.
    web_world: ?std.Build.LazyPath = null,
    /// Ground sets baked on the build machine: the textures of the layers a world's terrain blends, which the
    /// game names in `App.drawWorld`. Desktop builds install each beside the executable as `ground/<name>.bglm`;
    /// the browser build embeds it.
    ground: []const GroundSource = &.{},
    /// Files a generator of the project's own writes at build time, which the game reads with `@embedFile(name)`.
    data: []const Data = &.{},
    /// Packages that take over a part of the renderer: how surfaces answer light, what lamps there are, what the air does, what
    /// makes the steady picture. The engine's own do what none of these does. Two for one part stop the build unless `clashes`
    /// says what to make of them.
    use: []const Package = &.{},
    clashes: Clashes = .{},
    extras: Extras = .{},
    /// Light baked on the build machine for what stands still, in place of the live indirect light for as long as the sun
    /// stands where it does after the game's `init` and first `update`. The build runs the game for that, so it needs a
    /// graphics card, and bakes again only when what stands about, its light or a mesh has changed. Desktop builds for the
    /// machine they are made on; `-Dbaked-light=false` leaves it out.
    baked_light: ?BakedLight = null,

    pub const BakedLight = struct {
        /// The box the game is played in: its middle, and from there to its sides, in metres. Around it the light is coarser
        /// the farther out.
        centre: [3]f32,
        half: [3]f32,
        /// Metres between the points it is baked at in there: what is smaller casts no shade in it.
        detail: f32,
    };

    pub const Data = struct { name: []const u8, file: std.Build.LazyPath };
};

/// One layer's textures, baked by tools/bake/ground.zig with the mesh bake's encoders and limits.
pub const GroundSource = struct {
    /// What the game names in `App.drawWorld`.
    name: []const u8,
    /// Metres of ground one repeat of the images covers.
    size: f32,
    /// What says so instead for a material made from code (`Material.ground`).
    made: ?std.Build.LazyPath = null,
    /// PNG or JPEG, square, all four the same size: the sRGB base colour; the tangent-space normal map, its green
    /// up the image as glTF's; greyscale roughness; greyscale height, white highest.
    base_color: std.Build.LazyPath,
    normal: std.Build.LazyPath,
    roughness: std.Build.LazyPath,
    height: std.Build.LazyPath,
    /// As `MeshSource.max_texture_size`.
    max_texture_size: ?u32 = null,
    /// A linear colour to scale the base colour to on average, each channel apart: the colour the layer's far
    /// ground takes, so a world keeps a look it chose whichever surface it uses. Null keeps the images' own.
    mean: ?[3]f32 = null,
};

pub const MeshSource = struct {
    /// What the game passes to `App.addBakedMesh`. Desktop builds install the baked file beside the
    /// executable as `<name>.bglm` and read it at run time; the browser build embeds it.
    name: []const u8,
    /// A glTF file (`.gltf` or `.glb`) with its materials and PNG or JPEG textures, or an OBJ file, often
    /// the output of a generator the project runs at build time. The extension picks the reader.
    source: std.Build.LazyPath,
    /// glTF only: bake just the node of this name and its children, standing at the origin (`--node`).
    node: ?[]const u8 = null,
    /// glTF only: greyscale images that become the alpha of a material's base colour texture (`--alpha`).
    alpha_masks: []const AlphaMask = &.{},
    /// glTF only: textures from code that take the place of the ones a material of the file has (`--material`).
    materials: []const MaterialUse = &.{},
    /// glTF only: a folder with a folder of such textures for every other material, by its name (`--materials`).
    materials_in: ?std.Build.LazyPath = null,
    /// What moves it, of somebody `makePerson` made, for `App.addPerson`. Not in the browser.
    rig: ?std.Build.LazyPath = null,
    /// Textures larger than this are halved until they fit (`--max-texture-size`, 4096 by default). The browser
    /// build bakes them again at most `web_max_texture_size`.
    max_texture_size: ?u32 = null,
    /// A mesh of more triangles is simplified to about this many before its hierarchy is built (`--triangle-budget`).
    triangle_budget: ?u32 = null,
    /// Foliage (two-sided alpha-tested materials) is drawn at this many times the error of the rest of the mesh, so its
    /// clusters switch to coarser levels sooner (`--foliage-error`, 1.5 by default; 1 for no difference). Single
    /// needles keep to half their error, whatever this is.
    foliage_error: ?f32 = null,
    /// The other materials (a plant's bark and twigs) are drawn at this many times their own error (`--wood-error`,
    /// 1 by default).
    wood_error: ?f32 = null,
    /// Voxels along the longest side of the form drawn far away (`--voxel-side`, 16 by default), a power of two up to 128.
    /// It takes over where one is two pixels wide, so more of them do so nearer by: for crowns of leaves so small that
    /// clusters would have to swell them.
    voxel_side: ?u32 = null,

    pub const AlphaMask = struct { material: []const u8, image: std.Build.LazyPath };
    pub const MaterialUse = struct { material: []const u8, textures: Material };
};

/// A material made from code by `makeMaterial`: color.png, normal.png, roughness.png and height.png, as `GroundSource`
/// describes them, metal.png and finish.png if it has any, and its size and finish. The ground draws no metal, no holes and
/// no finish.
pub const Material = struct {
    folder: std.Build.LazyPath,

    /// The four as a layer of a world's ground. The material's tile must be square.
    pub fn ground(m: Material, b: *std.Build, name: []const u8) GroundSource {
        return .{
            .name = name,
            .size = 0,
            .made = m.folder.path(b, "material.json"),
            .base_color = m.folder.path(b, "color.png"),
            .normal = m.folder.path(b, "normal.png"),
            .roughness = m.folder.path(b, "roughness.png"),
            .height = m.folder.path(b, "height.png"),
        };
    }
};

/// The browser build's texture limit: game.wasm embeds the meshes, and a browser without BC textures holds them
/// uncompressed, four times larger than BC7.
pub const web_max_texture_size = 1024;

// A project calls `addGame`; the engine itself only has `zig build test`.
pub fn build(b: *std.Build) void {
    // As a project's dependency, ask for nothing: a lazy package requested here would be fetched for every game.
    if (!b.isRoot()) return;
    const tests = b.createModule(.{ .root_source_file = b.path("src/tests.zig"), .target = b.graph.host });
    const baked = bakedModule(b, b);
    tests.addImport("baked", baked);
    tests.addImport("world_format", worldFormat(b, b));
    tests.addImport("light", lightModule(b, b));
    tests.addAnonymousImport("wave", .{ .root_source_file = breakingWave(b, b) });
    const meshoptimizer_lib = meshoptimizer(b, b); // before the loop, so both packages are fetched in one pass
    const engine_parts = partsModule(b, &.{}, .{}, .{ .wide_lens = true, .plumes = true });
    // The shared-struct test compares Zig layouts with slangc's reflection for every format.
    for ([_][]const u8{ "cull", "select", "visibility", "resolve", "tone", "blur", "atmosphere", "skyprobe", "terrain", "marks", "bend", "rig", "pyramid", "voxel", "terrainshadow", "taa", "canopy", "gi", "bakedlight", "roomlight", "water", "sea", "livesides", "falls", "cascadeflow", "glass", "grassgen", "grainborn", "grainfly", "flowstep", "packpress" }) |name| for ([_]Gpu{ .metal, .vulkan, .webgpu }) |gpu| {
        const slangc, _ = slangCompile(b, b, name, gpu, null, engine_parts) orelse return;
        slangc.addArg("-reflection-json");
        const json = slangc.addOutputFileArg(b.fmt("{s}.json", .{name}));
        tests.addAnonymousImport(b.fmt("reflection/{s}/{s}", .{ name, shader_formats.get(gpu)[0] }), .{ .root_source_file = json });
    };
    // Those whose constants src/ repeats: `shared.expectMirrored`.
    for ([_][]const u8{ "shared.slang", "gibuild.slang", "cones.slang", "rooms.slang", "lookouts.slang", "panes.slang", "shadow.slang", "regions.slang", "air.slang", "sky.slang", "terrain.slang", "grassgen.slang", "grain.slang", "flow.slang", "plume.slang", "surf.slang", "plunge.slang", "pack.slang", "bakedlight.slang", "cascade.slang", "voxel_mesh.metal", "visibility_mesh.metal", "wind.metal" }) |name|
        tests.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("shaders/{s}", .{name})) });
    // The baked-mesh tests in src/ call the bake library; the bake tool has tests of its own.
    const bake = b.createModule(.{ .root_source_file = b.path("tools/bake/bake.zig"), .target = b.graph.host, .imports = &.{.{ .name = "baked", .module = baked }} });
    const tool = b.createModule(.{ .root_source_file = b.path("tools/bake/main.zig"), .target = b.graph.host, .imports = &.{.{ .name = "baked", .module = baked }} });
    const lib = meshoptimizer_lib orelse return;
    const bakers = b.step("bakers", "Install standalone mesh and terrain asset bakers");
    bakers.dependOn(&b.addInstallArtifact(bakeTool(b, b, lib, "bake", "main"), .{}).step);
    bakers.dependOn(&b.addInstallArtifact(bakeTool(b, b, lib, "bake-ground", "ground"), .{}).step);
    bake.linkLibrary(lib);
    tool.linkLibrary(lib);
    tests.addImport("bake", bake);
    const step = b.step("test", "Run the engine's CPU tests");
    // A shader's own functions, built for the CPU by way of C++.
    const slang = b.lazyDependency(b.fmt("slang_{t}_{t}", .{ b.graph.host.result.os.tag, b.graph.host.result.cpu.arch }), .{}) orelse return;
    const to_cpp = std.Build.Step.Run.create(b, "slangc glosstest cpp");
    to_cpp.addFileArg(slang.path(b.fmt("bin/slangc{s}", .{b.graph.host.result.exeFileExt()})));
    to_cpp.addFileArg(b.path("shaders/glosstest.slang"));
    addImports(b, to_cpp, "glosstest");
    to_cpp.addArg("-I");
    to_cpp.addDirectoryArg(engine_parts);
    to_cpp.addArgs(&.{ "-target", "cpp", "-o" });
    const gloss = b.addExecutable(.{ .name = "glosstest", .root_module = b.createModule(.{ .target = b.graph.host, .link_libcpp = true }) });
    gloss.root_module.addCSourceFile(.{ .file = to_cpp.addOutputFileArg("glosstest.cpp"), .flags = &.{ "-std=c++17", "-Dprintf=__builtin_printf" } });
    const shares = b.addRunArtifact(gloss);
    shares.expectStdOutEqual("done\n");
    step.dependOn(&shares.step);
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = tests })).step);
    // tools/bake/ground.zig's too, which shares bake.zig.
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "bake-test", .root_module = tool })).step);
    const material = b.createModule(.{ .root_source_file = b.path("tools/material/material.zig"), .target = b.graph.host, .imports = &.{.{ .name = "baked", .module = baked }} });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "material-test", .root_module = material })).step);
    const plant = b.createModule(.{ .root_source_file = b.path("tools/plant/plant.zig"), .target = b.graph.host, .imports = &.{.{ .name = "material", .module = material }} });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "plant-test", .root_module = plant })).step);
    const person = b.createModule(.{ .root_source_file = b.path("tools/person/person.zig"), .target = b.graph.host, .imports = &.{.{ .name = "material", .module = material }} });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "person-test", .root_module = person })).step);
    // Every pass that calls a part, with a package in place of each: one surface for near and far, two airs at once.
    const packaged = partsModule(b, &.{ cel, lamps, haze, dust }, .{ .air = .stack }, .{});
    for (std.enums.values(Gpu)) |gpu| for ([_][]const u8{ "resolve", "canopy", "water", "falls", "glass" }) |name| {
        const slangc, _ = slangCompile(b, b, name, gpu, null, packaged) orelse return;
        step.dependOn(&slangc.step);
    };
    const finished = partsModule(b, &.{ layered, varied }, .{}, .{});
    for (std.enums.values(Gpu)) |gpu| for ([_][]const u8{ "resolve", "canopy" }) |name| {
        const slangc, _ = slangCompile(b, b, name, gpu, null, finished) orelse return;
        step.dependOn(&slangc.step);
    };
    const living = partsModule(b, &.{people}, .{}, .{});
    for (std.enums.values(Gpu)) |gpu| for ([_][]const u8{ "resolve", "canopy", "skin" }) |name| {
        const slangc, _ = slangCompile(b, b, name, gpu, null, living) orelse return;
        step.dependOn(&slangc.step);
    };
    // A planet for a sky: the engine's, and a cartoon's of a few lines on the same ground.
    const toy: Package = .{ .part = .sky, .name = "ToyWorld", .module = "toy_world", .file = b.path("examples/toyworld/toy_world.slang"), .planet = true };
    for ([_]std.Build.LazyPath{ partsModule(b, &.{planet}, .{}, .{}), partsModule(b, &.{ cel, toy }, .{}, .{}) }, 0..) |round, i| for (std.enums.values(Gpu)) |gpu| for ([_][]const u8{ "resolve", "glass" }, 0..) |name, j| {
        const slangc, _ = slangCompile(b, b, name, gpu, null, round) orelse return;
        step.dependOn(&slangc.step);
        if (i + j > 0) continue;
        slangc.addArg("-reflection-json");
        tests.addAnonymousImport(b.fmt("reflection/planet/{s}", .{shader_formats.get(gpu)[0]}), .{ .root_source_file = slangc.addOutputFileArg("planet.json") });
    };
    for (raws) |full| {
        const v = rawVariant(b, full);
        const slangc, _ = slangCompile(b, b, v.name, .vulkan, v, engine_parts) orelse return;
        step.dependOn(&slangc.step);
    }
    // Tests in an imported module do not run, so the format's own get a build of their own.
    const format = b.createModule(.{ .root_source_file = b.path("src/render/baked.zig"), .target = b.graph.host });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "baked-test", .root_module = format })).step);
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "light-format-test", .root_module = b.createModule(.{ .root_source_file = b.path("src/render/light.zig"), .target = b.graph.host }) })).step);
    const baker = b.createModule(.{ .root_source_file = b.path("tools/light/bake.zig"), .target = b.graph.host, .optimize = .ReleaseSafe, .imports = &.{ .{ .name = "baked", .module = baked }, .{ .name = "light", .module = lightModule(b, b) }, .{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("src/math/math.zig") }) } } });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "light-test", .root_module = baker })).step);
    const world_format = b.createModule(.{ .root_source_file = b.path("src/world/format.zig"), .target = b.graph.host });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "world-format-test", .root_module = world_format })).step);
}

/// Call from a project's build.zig. Adds `zig build run` and `zig build web`.
pub fn addGame(b: *std.Build, game: Game) void {
    const engine = b.dependencyFromBuildZig(@This(), .{});
    const optimize = b.standardOptimizeOption(.{});
    const meshes = game.baked orelse bakeMeshesOf(b, engine.builder, game.meshes);
    const ground = bakeGround(b, engine.builder, game.ground);
    addDesktop(b, engine, game, optimize, meshes.desktop, ground.desktop);
    addWeb(b, engine, game, optimize, meshes.web, ground.web);
}

pub const Blobs = struct { desktop: []const std.Build.LazyPath = &.{}, web: []const std.Build.LazyPath = &.{} };

/// Runs the bake tool on each of `meshes`; returns the blobs in the same order, for the desktop and the browser
/// (the same blob where the browser's texture limit changes nothing), none while meshoptimizer is being fetched.
/// For a project that reads them itself (see src/render/baked.zig and `bakedFormatModule`); it then passes them
/// to `addGame` as `Game.baked`.
pub fn bakeMeshes(b: *std.Build, meshes: []const MeshSource) Blobs {
    return bakeMeshesOf(b, b.dependencyFromBuildZig(@This(), .{}).builder, meshes);
}

fn bakeTool(b: *std.Build, engine: *std.Build, lib: *std.Build.Step.Compile, name: []const u8, comptime source: []const u8) *std.Build.Step.Compile {
    const tool = b.addExecutable(.{ .name = name, .root_module = b.createModule(.{
        .root_source_file = engine.path("tools/bake/" ++ source ++ ".zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &.{.{ .name = "baked", .module = bakedModule(b, engine) }},
    }) });
    tool.root_module.linkLibrary(lib);
    return tool;
}

fn bakeMeshesOf(b: *std.Build, engine: *std.Build, meshes: []const MeshSource) Blobs {
    if (meshes.len == 0) return .{}; // so a project that bakes nothing never fetches meshoptimizer
    const lib = meshoptimizer(b, engine) orelse return .{};
    // For the build machine whatever the game's target, and optimised.
    const tool = bakeTool(b, engine, lib, "bake", "main");
    const desktop = b.allocator.alloc(std.Build.LazyPath, meshes.len) catch @panic("OOM");
    const web = b.allocator.alloc(std.Build.LazyPath, meshes.len) catch @panic("OOM");
    for (meshes, desktop, web) |mesh, *blob, *web_blob| {
        blob.* = bakeRun(b, tool, mesh, mesh.max_texture_size);
        // The tool's own default when the mesh sets none.
        const limit = mesh.max_texture_size orelse 4096;
        web_blob.* = if (limit <= web_max_texture_size) blob.* else bakeRun(b, tool, mesh, web_max_texture_size);
    }
    return .{ .desktop = desktop, .web = web };
}

fn bakeRun(b: *std.Build, tool: *std.Build.Step.Compile, mesh: MeshSource, max_texture_size: ?u32) std.Build.LazyPath {
    const run = b.addRunArtifact(tool);
    if (mesh.node) |n| run.addArgs(&.{ "--node", n });
    for (mesh.alpha_masks) |m| {
        run.addArg("--alpha");
        run.addPrefixedFileArg(b.fmt("{s}=", .{m.material}), m.image);
    }
    for (mesh.materials) |m| {
        run.addArg("--material");
        run.addPrefixedDirectoryArg(b.fmt("{s}=", .{m.material}), m.textures.folder);
    }
    if (mesh.materials_in) |folder| {
        run.addArg("--materials");
        run.addDirectoryArg(folder);
    }
    if (max_texture_size) |n| run.addArgs(&.{ "--max-texture-size", b.fmt("{d}", .{n}) });
    if (mesh.triangle_budget) |n| run.addArgs(&.{ "--triangle-budget", b.fmt("{d}", .{n}) });
    if (mesh.foliage_error) |e| run.addArgs(&.{ "--foliage-error", b.fmt("{d}", .{e}) });
    if (mesh.wood_error) |e| run.addArgs(&.{ "--wood-error", b.fmt("{d}", .{e}) });
    if (mesh.voxel_side) |n| run.addArgs(&.{ "--voxel-side", b.fmt("{d}", .{n}) });
    run.addFileArg(mesh.source);
    const blob = run.addOutputFileArg(mesh.name);
    // Lists the files a glTF refers to, so changing one bakes again.
    _ = run.addDepFileOutputArg(b.fmt("{s}.d", .{mesh.name}));
    return blob;
}

/// Runs `recipe`, a Zig file of the project's own that says how a surface is made (tools/material/material.zig), on the
/// build machine, and returns its textures, `texels` a side: for `MeshSource.materials`, or for a world's ground with
/// `Material.ground`. It runs again only when the recipe changes.
pub fn makeMaterial(b: *std.Build, recipe: std.Build.LazyPath, texels: u32) Material {
    const engine = b.dependencyFromBuildZig(@This(), .{}).builder;
    const kit = materialModuleOf(b, engine);
    const tool = b.addExecutable(.{
        .name = "material",
        .root_module = b.createModule(.{
            .root_source_file = engine.path("tools/material/main.zig"),
            .target = b.graph.host,
            // An index past a field's end should stop the build, not be drawn.
            .optimize = .ReleaseSafe,
            .imports = &.{
                .{ .name = "baked", .module = kit.import_table.get("baked").? },
                .{ .name = "material", .module = kit },
                .{ .name = "recipe", .module = b.createModule(.{ .root_source_file = recipe, .imports = &.{.{ .name = "material", .module = kit }} }) },
            },
        }),
    });
    const run = b.addRunArtifact(tool);
    run.addArg(b.fmt("{d}", .{texels}));
    return .{ .folder = run.addOutputDirectoryArg("material") };
}

/// Which of its kind a plant is and how it does. All of them share their textures.
pub const Life = struct {
    /// The same grows the same plant to the bit, another one another.
    seed: u64 = 1,
    /// 1 for grown, near 0 for just up, over 1 for old, as its recipe takes it (`Plant.age`).
    age: f32 = 1,
    /// From 0, green, through yellow to 1, dead (`Plant.wilt`).
    wilt: f32 = 0,
};

/// Runs `recipe`, a Zig file of the project's own that says how a plant grows (tools/plant/plant.zig), on the build
/// machine, and returns the mesh with its materials, for `Game.meshes`. Another `seed` grows another of its kind, which
/// shares the first one's textures.
pub fn makePlant(b: *std.Build, name: []const u8, recipe: std.Build.LazyPath, life: Life) MeshSource {
    return makePlantWith(b, name, recipe, life, &.{});
}

/// `makePlant` for a recipe that imports `surfaces`, files as `makeMaterial` takes them, by those names, for its `materials`.
pub fn makePlantWith(b: *std.Build, name: []const u8, recipe: std.Build.LazyPath, life: Life, surfaces: []const struct { []const u8, std.Build.LazyPath }) MeshSource {
    const engine = b.dependencyFromBuildZig(@This(), .{}).builder;
    const kit = materialModuleOf(b, engine);
    const plant = b.createModule(.{ .root_source_file = engine.path("tools/plant/plant.zig"), .imports = &.{.{ .name = "material", .module = kit }} });
    const imports = [_]std.Build.Module.Import{ .{ .name = "material", .module = kit }, .{ .name = "plant", .module = plant } };
    const own = b.createModule(.{ .root_source_file = recipe, .imports = &imports });
    for (surfaces) |s| own.addImport(s[0], b.createModule(.{ .root_source_file = s[1], .imports = imports[0..1] }));
    const tool = b.addExecutable(.{ .name = "plant", .root_module = b.createModule(.{
        .root_source_file = engine.path("tools/plant/main.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &(imports ++ .{std.Build.Module.Import{ .name = "recipe", .module = own }}),
    }) });
    const paint = b.addRunArtifact(tool);
    paint.addArg("materials");
    const grow = b.addRunArtifact(tool);
    grow.addArgs(&.{ "mesh", b.fmt("{d}", .{life.seed}), b.fmt("{d}", .{life.age}), b.fmt("{d}", .{life.wilt}) });
    return .{ .name = name, .source = grow.addOutputDirectoryArg("plant").path(b, "plant.gltf"), .materials_in = paint.addOutputDirectoryArg("materials") };
}

/// Runs tools/person on the build machine for `look`, a Zig file of the project's own that describes somebody invented
/// (tools/person/person.zig), and returns that person as a mesh called `name`, the face's textures `texels` a side. `model` is
/// the folder with the files of the head model, which the project has to fetch: docs/people.md.
pub fn makePerson(b: *std.Build, name: []const u8, look: std.Build.LazyPath, model: std.Build.LazyPath, texels: u32) MeshSource {
    const engine = b.dependencyFromBuildZig(@This(), .{}).builder;
    const kit = materialModuleOf(b, engine);
    const person = b.createModule(.{ .root_source_file = engine.path("tools/person/person.zig"), .imports = &.{.{ .name = "material", .module = kit }} });
    const tool = b.addExecutable(.{ .name = "person", .root_module = b.createModule(.{
        .root_source_file = engine.path("tools/person/main.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "baked", .module = kit.import_table.get("baked").? },
            .{ .name = "material", .module = kit },
            .{ .name = "person", .module = person },
            .{ .name = "look", .module = b.createModule(.{ .root_source_file = look, .imports = &.{.{ .name = "person", .module = person }} }) },
        },
    }) });
    const run = b.addRunArtifact(tool);
    run.addDirectoryArg(model);
    run.addArg(b.fmt("{d}", .{texels}));
    const made = run.addOutputDirectoryArg(name);
    var worn: std.ArrayList(MeshSource.MaterialUse) = .empty;
    for ([_][]const u8{ "face", "body", "eyes", "teeth", "hair", "brows" }) |m| worn.append(b.allocator, .{ .material = m, .textures = .{ .folder = made.path(b, m) } }) catch @panic("OOM");
    worn.append(b.allocator, .{ .material = "shirt", .textures = makeMaterial(b, engine.path("tools/person/jersey.zig"), 1024) }) catch @panic("OOM");
    return .{ .name = name, .source = made.path(b, "person.gltf"), .rig = made.path(b, "person.rig"), .materials = worn.items };
}

/// The module a recipe imports as `material`, for a tool of the project's own that runs one, as to give a mesh the
/// recipe's relief.
pub fn materialModule(b: *std.Build) *std.Build.Module {
    return materialModuleOf(b, b.dependencyFromBuildZig(@This(), .{}).builder);
}

fn materialModuleOf(b: *std.Build, engine: *std.Build) *std.Build.Module {
    return b.createModule(.{ .root_source_file = engine.path("tools/material/material.zig"), .imports = &.{.{ .name = "baked", .module = bakedModule(b, engine) }} });
}

/// Runs tools/bake/ground.zig on each of `sets`, as `bakeMeshes` does the bake tool.
fn bakeGround(b: *std.Build, engine: *std.Build, sets: []const GroundSource) Blobs {
    if (sets.len == 0) return .{};
    const lib = meshoptimizer(b, engine) orelse return .{};
    const tool = bakeTool(b, engine, lib, "bake-ground", "ground");
    const desktop = b.allocator.alloc(std.Build.LazyPath, sets.len) catch @panic("OOM");
    const web = b.allocator.alloc(std.Build.LazyPath, sets.len) catch @panic("OOM");
    for (sets, desktop, web) |set, *blob, *web_blob| {
        blob.* = bakeGroundRun(b, tool, set, set.max_texture_size);
        const limit = set.max_texture_size orelse 4096;
        web_blob.* = if (limit <= web_max_texture_size) blob.* else bakeGroundRun(b, tool, set, web_max_texture_size);
    }
    return .{ .desktop = desktop, .web = web };
}

fn bakeGroundRun(b: *std.Build, tool: *std.Build.Step.Compile, set: GroundSource, max_texture_size: ?u32) std.Build.LazyPath {
    const run = b.addRunArtifact(tool);
    if (max_texture_size) |n| run.addArgs(&.{ "--max-texture-size", b.fmt("{d}", .{n}) });
    if (set.mean) |m| run.addArgs(&.{ "--mean", b.fmt("{d},{d},{d}", .{ m[0], m[1], m[2] }) });
    if (set.made) |file| {
        run.addArg("--material");
        run.addFileArg(file);
    }
    run.addArg(b.fmt("{d}", .{set.size}));
    for ([_]std.Build.LazyPath{ set.base_color, set.normal, set.roughness, set.height }) |image| run.addFileArg(image);
    return run.addOutputFileArg(set.name);
}

/// meshoptimizer's cluster LOD builder, as a static library for the build machine. Always optimised: a debug simplifier is far too slow.
fn meshoptimizer(b: *std.Build, engine: *std.Build) ?*std.Build.Step.Compile {
    const source = engine.lazyDependency("meshoptimizer", .{}) orelse return null;
    const lib = b.addLibrary(.{ .name = "meshoptimizer", .root_module = b.createModule(.{
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .link_libcpp = true,
    }) });
    lib.root_module.addIncludePath(source.path("src"));
    lib.root_module.addIncludePath(source.path("demo"));
    lib.root_module.addCSourceFiles(.{
        .root = source.path("src"),
        .files = &.{ "allocator.cpp", "clusterizer.cpp", "indexgenerator.cpp", "meshletutils.cpp", "partition.cpp", "simplifier.cpp", "spatialorder.cpp" },
    });
    lib.root_module.addCSourceFile(.{ .file = engine.path("tools/bake/clusterlod.cpp") });
    return lib;
}

/// The world file formats (src/world/format.zig), for a project's own world generator to import as
/// `@import("world_format")`, so the generator and the engine share one definition.
pub fn worldFormatModule(b: *std.Build) *std.Build.Module {
    return worldFormat(b, b.dependencyFromBuildZig(@This(), .{}).builder);
}

fn worldFormat(b: *std.Build, engine: *std.Build) *std.Build.Module {
    return b.createModule(.{ .root_source_file = engine.path("src/world/format.zig") });
}

/// What `App.openWorld` opens, as the module "world_files": nothing, the folder installed beside the
/// executable, or in the browser `world` embedded by a copy of src/world/embedded.zig placed beside a copy of it.
fn worldFiles(b: *std.Build, engine: *std.Build, format: *std.Build.Module, world: ?std.Build.LazyPath, embedded: bool) *std.Build.Module {
    const files = b.addWriteFiles();
    const dir = world orelse return b.createModule(.{ .root_source_file = files.add("world_files.zig", "pub const present = false;\n") });
    if (!embedded) return b.createModule(.{ .root_source_file = files.add("world_files.zig", "pub const present = true;\npub const embedded = false;\n") });
    _ = files.addCopyDirectory(dir, "world", .{});
    const module = b.createModule(.{ .root_source_file = files.addCopyFile(engine.path("src/world/embedded.zig"), "world_files.zig") });
    module.addImport("world_format", format);
    return module;
}

/// The baked mesh format (src/render/baked.zig), for a project's own tools to import as `@import("baked")`.
pub fn bakedFormatModule(b: *std.Build) *std.Build.Module {
    return bakedModule(b, b.dependencyFromBuildZig(@This(), .{}).builder);
}

/// The baked mesh format, a module of its own so the engine and the bake tool share one file.
fn bakedModule(b: *std.Build, engine: *std.Build) *std.Build.Module {
    return b.createModule(.{ .root_source_file = engine.path("src/render/baked.zig") });
}

/// Baked light and the scene it is baked from (src/render/light.zig), for the engine and the baker.
fn lightModule(b: *std.Build, engine: *std.Build) *std.Build.Module {
    return b.createModule(.{ .root_source_file = engine.path("src/render/light.zig") });
}

/// The light of the game `exe`, baked as `l` says: `exe` writes the scene, and tools/light bakes it, which takes minutes, only
/// when that or a mesh has changed.
fn bakeLight(b: *std.Build, engine: *std.Build, exe: *std.Build.Step.Compile, l: Game.BakedLight, names: []const MeshSource, meshes: []const std.Build.LazyPath) std.Build.LazyPath {
    const tool = b.addExecutable(.{ .name = "light", .root_module = b.createModule(.{
        .root_source_file = engine.path("tools/light/main.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .imports = &.{ .{ .name = "baked", .module = bakedModule(b, engine) }, .{ .name = "light", .module = lightModule(b, engine) }, .{ .name = "math", .module = b.createModule(.{ .root_source_file = engine.path("src/math/math.zig") }) } },
    }) });
    const look = b.addRunArtifact(exe);
    look.addArg("--light-scene");
    const scene = look.addOutputFileArg("scene");
    const run = b.addRunArtifact(tool);
    for ([_][3]f32{ l.centre, l.half }) |v| run.addArg(b.fmt("{d},{d},{d}", .{ v[0], v[1], v[2] }));
    run.addArg(b.fmt("{d}", .{l.detail}));
    run.addFileArg(scene);
    const out = run.addOutputFileArg(b.fmt("{s}.light", .{exe.name}));
    run.addDirectoryArg2(.cache_root, .{ .suffix = b.fmt("/{s}.light", .{exe.name}) });
    for ([_]*std.Build.Step.Run{ look, run }) |step| for (names[0..meshes.len], meshes) |name, mesh| step.addPrefixedFileArg(b.fmt("{s}=", .{name.name}), mesh);
    return out;
}

fn addDesktop(
    b: *std.Build,
    engine: *std.Build.Dependency,
    game: Game,
    optimize: std.builtin.OptimizeMode,
    meshes: []const std.Build.LazyPath,
    ground: []const std.Build.LazyPath,
) void {
    const target = b.standardTargetOptions(.{});
    const gpu = b.option(Gpu, "gpu", "Desktop GPU backend (default: metal on macOS, vulkan elsewhere)") orelse
        if (target.result.os.tag == .macos) Gpu.metal else Gpu.vulkan;
    const loose = b.option(bool, "loose-shaders", "Read the shaders from shaders/ beside the executable instead of embedding them, so editing one relinks nothing (default: false)") orelse false;

    const with_light = b.option(bool, "baked-light", "Bake the light a game asks for with .baked_light (default: true)") orelse true;
    const light = if (with_light and target.query.isNative()) game.baked_light else null;

    const exe = b.addExecutable(.{
        .name = game.name,
        .root_module = entryModule(b, engine, game, meshes, ground, "src/entry/desktop.zig", target, optimize, gpu, loose, light != null),
    });
    // The default 16 MB overflows in a Debug build's self-test, which sets up renderers three frames deep: 25 MB.
    exe.stack_size = 32 << 20;
    b.installArtifact(exe);
    // With loose shaders only the installed game can run, so it keeps the light of the last build without them.
    if (light) |l| if (!loose) b.getInstallStep().dependOn(&b.addInstallFileWithDir(bakeLight(b, engine.builder, exe, l, game.meshes, meshes), .bin, b.fmt("{s}.light", .{game.name})).step);
    for (meshes, game.meshes[0..meshes.len]) |blob, mesh| {
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(blob, .bin, b.fmt("{s}.bglm", .{mesh.name})).step);
        if (mesh.rig) |rig| b.getInstallStep().dependOn(&b.addInstallFileWithDir(rig, .bin, b.fmt("{s}.rig", .{mesh.name})).step);
    }
    for (ground, game.ground[0..ground.len]) |blob, set|
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(blob, .bin, b.fmt("ground/{s}.bglm", .{set.name})).step);
    if (game.world) |dir| b.installDirectory(.{ .source_dir = dir, .install_dir = .bin, .install_subdir = "world" });

    // SDL3 built from source, so cross-compiling needs no system install.
    // For an older macOS than this one, Zig does not look for the system's own headers and frameworks by itself.
    const sdk = b.option([]const u8, "macos-sdk", "The macOS SDK (xcrun --show-sdk-path), needed with -Dtarget for a macOS that is not this one");
    const sdl = if (sdk) |root| engine.builder.dependency("sdl", .{
        .target = target,
        .optimize = optimize,
        .system_include_path = @as(std.Build.LazyPath, .{ .cwd_relative = b.pathJoin(&.{ root, "usr/include" }) }),
        .system_framework_path = @as(std.Build.LazyPath, .{ .cwd_relative = b.pathJoin(&.{ root, "System/Library/Frameworks" }) }),
        .library_path = @as(std.Build.LazyPath, .{ .cwd_relative = b.pathJoin(&.{ root, "usr/lib" }) }),
    }) else engine.builder.dependency("sdl", .{ .target = target, .optimize = optimize });
    const sdl_c = b.addTranslateC(.{
        // SDL.h leaves out SDL_vulkan.h.
        .root_source_file = b.addWriteFiles().add("sdl.h", "#include <SDL3/SDL.h>\n#include <SDL3/SDL_vulkan.h>\n"),
        .target = target,
        .optimize = optimize,
    });
    sdl_c.addIncludePath(sdl.path("include"));
    const bagel = exe.root_module.import_table.get("bagel").?;
    bagel.addImport("sdl", sdl_c.createModule());
    bagel.linkLibrary(sdl.artifact("SDL3"));
    if (sdk) |root| {
        bagel.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ root, "usr/include" }) });
        bagel.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ root, "System/Library/Frameworks" }) });
        bagel.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ root, "usr/lib" }) });
    }
    if (gpu == .metal) {
        bagel.linkFramework("Metal", .{});
        bagel.linkFramework("QuartzCore", .{});
        bagel.linkSystemLibrary("objc", .{});
    }
    if (gpu == .vulkan) {
        // SDL ships the Vulkan headers; no prototypes, so nothing links against a loader.
        const vk_c = b.addTranslateC(.{
            .root_source_file = sdl.path("src/video/khronos/vulkan/vulkan.h"),
            .target = target,
            .optimize = optimize,
        });
        vk_c.addIncludePath(sdl.path("src/video/khronos"));
        vk_c.defineCMacro("VK_NO_PROTOTYPES", null);
        bagel.addImport("vk", vk_c.createModule());
        for (bagel.import_table.get("packages").?.import_table.values()) |package| if (package != bagel) {
            package.addImport("vk", bagel.import_table.get("vk").?);
            package.addIncludePath(sdl.path("src/video/khronos"));
        };
    }

    // The installed executable, which finds the baked meshes beside it.
    const run = std.Build.Step.Run.create(b, "run the game");
    run.addFileArg(.{ .relative = .{ .base = .install_bin, .sub_path = exe.out_filename } });
    run.step.dependOn(b.getInstallStep());
    run.addPassthruArgs();
    b.step("run", "Run the game").dependOn(&run.step);
}

fn addWeb(
    b: *std.Build,
    engine: *std.Build.Dependency,
    game: Game,
    optimize: std.builtin.OptimizeMode,
    meshes: []const std.Build.LazyPath,
    ground: []const std.Build.LazyPath,
) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    const wasm = b.addExecutable(.{
        .name = game.name,
        .root_module = entryModule(b, engine, game, meshes, ground, "src/entry/web.zig", target, optimize, .webgpu, false, false),
    });
    wasm.entry = .disabled; // the page calls the exports; there is no main
    wasm.rdynamic = true;
    // The default megabyte overflows in a Debug build: each renderer the self-test sets up passes through a frame.
    // The self-test runs in 2 MB.
    wasm.stack_size = 4 << 20;

    const web = b.step("web", "Build the game for the browser into zig-out/web");
    // A fixed name so the static page in web/ can fetch it.
    web.dependOn(&b.addInstallArtifact(wasm, .{ .dest_dir = .{ .override = .{ .custom = "web" } }, .dest_sub_path = "game.wasm" }).step);
    web.dependOn(&b.addInstallDirectory(.{ .source_dir = engine.path("web"), .install_dir = .{ .custom = "web" }, .install_subdir = "" }).step);
}

/// The engine's shaders, each embedded as "shaders/<name>" in the active backend's format.
const shaders = [_][]const u8{ "cull", "mesh", "select", "visibility", "resolve", "tone", "eyes", "eyeregions", "reference", "furnace", "sampling", "atmosphere", "skylight", "skyprobe", "terrain", "marks", "heightprobe", "pyramid", "far", "voxel", "depthprobe", "volumeprobe", "grainprobe", "terrainshadow", "shadowlayer", "shadowstill", "nearshadow", "taa", "canopy", "gibuild", "giinject", "gi", "bakedlight", "folds", "giprobe", "irradiance", "roombuild", "roomlight", "roomsmooth", "lookouts", "meter", "water", "sea", "cascadeflow", "cascadeair", "cascadefft", "cascadeflip", "cascademass", "cascadeparcel", "cascadeweave", "cascadepressure", "cascadevolume", "cascadebounce", "cascadesettle", "cascadedrops", "cascadegrid", "cascademist", "cascadeview", "cascadespray", "surfparcel", "surfbricks", "surfview", "plungefill", "plungeview", "plungemoves", "seagrid", "seabands", "livebed", "livestep", "livesides", "livedeep", "livesmooth", "livefoam", "livespray", "spray", "grainborn", "grainempty", "grainfly", "grainclear", "graindraw", "grainlarge", "grainlay", "veilclear", "flowstep", "flowpress", "flowlight", "flowfrost", "plumenoise", "plumestep", "plumecarry", "plumelight", "plumeveil", "plumeview", "plumecells", "volumeround", "volumelayer", "packtiles", "packpress", "packflow", "packshape", "packdraw", "packtake", "packlift", "packprobe", "livelay", "liveclear", "liveshape", "livestill", "watercopy", "waterprobe", "falls", "panes", "glass", "grassgen", "grass", "contact", "grasslight", "weatherprobe", "windprobe", "glare", "glaresun", "blur", "blurtiles", "blurgather", "smear", "skin", "bend", "rig", "planetnoise", "planetweather", "exposure", "bent" };

/// slangc's target name and the output extension for each backend.
const shader_formats = std.EnumArray(Gpu, [2][]const u8).init(.{
    .metal = .{ "metal", "metal" },
    .vulkan = .{ "spirv", "spv" },
    .webgpu = .{ "wgsl", "wgsl" },
});

/// Shaders built again with defines, as "shaders/<name><suffix>": the variants drawn while there is weather or wind, so
/// that clear and still weather run exactly the shaders without them; and the tone pass's, while there is a lens or a
/// grade. The indirect light's inject takes the clouds' mean share.
const Variant = struct { name: []const u8, suffix: []const u8, defines: []const []const u8, only: ?Gpu = null };
const variants = [_]Variant{
    .{ .name = "cascademass", .suffix = "_clear", .defines = &.{"CLEAR"} },
    .{ .name = "cascadeparcel", .suffix = "_start", .defines = &.{"START"} },
    .{ .name = "cascadeweave", .suffix = "_clear", .defines = &.{"CLEAR"} },
    .{ .name = "cascadeweave", .suffix = "_veer", .defines = &.{"VEER"} },
    .{ .name = "cascadeweave", .suffix = "_veil", .defines = &.{"VEIL"} },
    .{ .name = "cascadevolume", .suffix = "_parcels", .defines = &.{"PARCELS"} },
    .{ .name = "seagrid", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "sea", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "sea", .suffix = "_weather_throws", .defines = &.{ "WEATHER", "THROWS" } },
    .{ .name = "livefoam", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "livespray", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "surfparcel", .suffix = "_crests", .defines = &.{"LIST"} },
    .{ .name = "surfparcel", .suffix = "_mark", .defines = &.{"MARK"} },
    .{ .name = "surfparcel", .suffix = "_count", .defines = &.{"COUNT"} },
    .{ .name = "surfbricks", .suffix = "_reset", .defines = &.{"RESET"} },
    .{ .name = "surfbricks", .suffix = "_number", .defines = &.{"NUMBER"} },
    .{ .name = "surfbricks", .suffix = "_args", .defines = &.{"ARGS"} },
    .{ .name = "surfbricks", .suffix = "_heaps", .defines = &.{"HEAPS"} },
    .{ .name = "surfview", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "plungeview", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "cascadepressure", .suffix = "_divergence", .defines = &.{"DIVERGENCE"} },
    .{ .name = "cascadepressure", .suffix = "_black", .defines = &.{"BLACK"} },
    .{ .name = "cascadepressure", .suffix = "_apply", .defines = &.{"APPLY"} },
    .{ .name = "cascadefft", .suffix = "_column", .defines = &.{"COLUMN"} },
    .{ .name = "mist", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "resolve", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "mesh", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "terrain", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "canopy", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "water", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "falls", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "glass", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "sea", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "spray", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "graindraw", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "grainlarge", .suffix = "_front", .defines = &.{"FRONT"} },
    .{ .name = "flowpress", .suffix = "_basin", .defines = &.{"BASIN"} },
    .{ .name = "flowpress", .suffix = "_basin_first", .defines = &.{ "BASIN", "FIRST" } },
    .{ .name = "flowpress", .suffix = "_basin_turn", .defines = &.{ "BASIN", "TURN" } },
    .{ .name = "flowpress", .suffix = "_basin_last", .defines = &.{ "BASIN", "LAST" } },
    .{ .name = "flowpress", .suffix = "_first", .defines = &.{"FIRST"} },
    .{ .name = "flowpress", .suffix = "_turn", .defines = &.{"TURN"} },
    .{ .name = "flowpress", .suffix = "_last", .defines = &.{"LAST"} },
    .{ .name = "packtiles", .suffix = "_list", .defines = &.{"LIST"} },
    .{ .name = "packflow", .suffix = "_move", .defines = &.{"MOVE"} },
    .{ .name = "packpress", .suffix = "_throw", .defines = &.{"THROW"} },
    .{ .name = "packtake", .suffix = "_landed", .defines = &.{"LANDED"} },
    .{ .name = "packshape", .suffix = "_clear", .defines = &.{"CLEAR"} },
    .{ .name = "packdraw", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "flowpress", .suffix = "_plume_first", .defines = &.{ "PLUME", "FIRST" } },
    .{ .name = "flowpress", .suffix = "_plume", .defines = &.{"PLUME"} },
    .{ .name = "flowpress", .suffix = "_plume_turn", .defines = &.{ "PLUME", "TURN" } },
    .{ .name = "flowpress", .suffix = "_plume_last", .defines = &.{ "PLUME", "LAST" } },
    .{ .name = "volumelayer", .suffix = "_read", .defines = &.{"READ"} },
    .{ .name = "plumelight", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "plumeview", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "flowlight", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "flowfrost", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "gi", .suffix = "_weather", .defines = &.{"MEAN_CLOUDS"} },
    // With light indoors (src/render/rooms.zig): the gather that reads it, and the passes that build it, by what they bind.
    .{ .name = "gi", .suffix = "_rooms", .defines = &.{ "MEAN_CLOUDS", "ROOMS" } },
    .{ .name = "gi", .suffix = "_rays", .defines = &.{ "MEAN_CLOUDS", "ROOMS", "RAYS" }, .only = .vulkan },
    .{ .name = "gi", .suffix = "_open", .defines = &.{ "MEAN_CLOUDS", "ROOMS", "RAYS", "OPEN" }, .only = .vulkan },
    .{ .name = "panes", .suffix = "_rooms", .defines = &.{ "WEATHER", "ROOMS" } },
    .{ .name = "panes", .suffix = "_mirror", .defines = &.{"MIRROR"} },
    .{ .name = "roombuild", .suffix = "_clear", .defines = &.{"CLEAR"} },
    .{ .name = "roombuild", .suffix = "_find", .defines = &.{"FIND"} },
    .{ .name = "roombuild", .suffix = "_fill", .defines = &.{"FILL"} },
    .{ .name = "seabands", .suffix = "_fine", .defines = &.{"FINE"} },
    .{ .name = "volumeprobe", .suffix = "_read", .defines = &.{"READ"} },
    .{ .name = "grainprobe", .suffix = "_take", .defines = &.{"TAKE"} },
    .{ .name = "nearshadow", .suffix = "_folds", .defines = &.{"FOLDS"} },
    .{ .name = "lookouts", .suffix = "_place", .defines = &.{"PLACE"} },
    .{ .name = "lookouts", .suffix = "_look", .defines = &.{ "LOOK", "MEAN_CLOUDS" } },
    .{ .name = "lookouts", .suffix = "_show", .defines = &.{"SHOW"} },
    .{ .name = "roomlight", .suffix = "_weather", .defines = &.{"MEAN_CLOUDS"} },
    .{ .name = "skylight", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "giinject", .suffix = "_weather", .defines = &.{"MEAN_CLOUDS"} },
    .{ .name = "skyprobe", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "skyprobe", .suffix = "_light", .defines = &.{"MEAN_CLOUDS"} },
    .{ .name = "grass", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "grasslight", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "resolve", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "resolve", .suffix = "_weather_wind", .defines = &.{ "WEATHER", "WIND" } },
    .{ .name = "visibility", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "select", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "tone", .suffix = "_lens", .defines = &.{"LENS"} },
    .{ .name = "taa", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "taa", .suffix = "_motion", .defines = &.{ "WIND", "MOTION" } },
    .{ .name = "smear", .suffix = "_tiles", .defines = &.{"TILES"} },
    .{ .name = "grassgen", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "grass", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "grass", .suffix = "_weather_wind", .defines = &.{ "WEATHER", "WIND" } },
    .{ .name = "grasslight", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "grasslight", .suffix = "_weather_wind", .defines = &.{ "WEATHER", "WIND" } },
};

/// All ages of the wave that src/render/plunge.zig draws.
/// shortcut: half a megabyte in every game, leave it out of those that ask for no such wave when a build can say so.
fn breakingWave(b: *std.Build, engine: *std.Build) std.Build.LazyPath {
    const breaker = b.createModule(.{ .root_source_file = engine.path("src/render/breaker.zig") });
    const tool = b.addExecutable(.{ .name = "wave", .root_module = b.createModule(.{ .root_source_file = engine.path("tools/wave.zig"), .target = b.graph.host, .optimize = .ReleaseFast, .imports = &.{.{ .name = "breaker", .module = breaker }} }) });
    return b.addRunArtifact(tool).addOutputFileArg("wave.bin");
}

/// Built once more with RAW as "shaders/<name>_raw", for games with a package that takes raw light (`Package.raw`): the passes that
/// shade, which then draw the guides too, and the rays. Vulkan's alone, as only there the engine traces them.
const raws = [_][]const u8{ "resolve", "resolve_weather", "resolve_wind", "resolve_weather_wind", "mesh", "mesh_weather", "terrain", "terrain_weather", "canopy", "canopy_weather", "packdraw", "packdraw_weather", "grass", "grass_weather", "grass_wind", "grass_weather_wind", "gi_rays", "gi_open" };

fn rawVariant(b: *std.Build, full: []const u8) Variant {
    const of = for (variants) |v| {
        if (std.mem.eql(u8, full, b.fmt("{s}{s}", .{ v.name, v.suffix }))) break v;
    } else Variant{ .name = full, .suffix = "", .defines = &.{} };
    return .{ .name = of.name, .suffix = b.fmt("{s}_raw", .{of.suffix}), .defines = std.mem.concat(b.allocator, []const u8, &.{ of.defines, &.{"RAW"} }) catch @panic("OOM") };
}

/// Gives the engine `file` as "shaders/<name>". With `loose`, an extension, installs it there beside the executable
/// as <name>.<loose>, so builds for two targets can share the folder, and embeds only that name, which `gpu.shaderCode` reads.
fn addShader(b: *std.Build, bagel: *std.Build.Module, loose: ?[]const u8, name: []const u8, file: std.Build.LazyPath) void {
    const source = if (loose) |extension| name: {
        const file_name = b.fmt("{s}.{s}", .{ name, extension });
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(file, .bin, b.fmt("shaders/{s}", .{file_name})).step);
        break :name b.addWriteFiles().add("name", file_name);
    } else file;
    bagel.addAnonymousImport(b.fmt("shaders/{s}", .{name}), .{ .root_source_file = source });
}

/// The folder with the Slang module `parts` for a game that uses `use` (`parts.source`), beside the game's own packages.
fn partsModule(b: *std.Build, all: []const Package, clashes: Clashes, extras: Extras) std.Build.LazyPath {
    var shading: std.ArrayList(Package) = .empty;
    for (all) |p| if (p.part.shades()) shading.append(b.allocator, p) catch @panic("OOM");
    const use = shading.items;
    refuseClash(use, clashes);
    const files = b.addWriteFiles();
    for (use) |p| if (p.file) |file| {
        _ = files.addCopyFile(file, b.fmt("{s}.slang", .{p.module}));
    };
    _ = files.add("extras.slang", b.fmt("static const bool WIDE_LENS = {};\nstatic const bool PLUMES = {};\n", .{ extras.wide_lens, extras.plumes }));
    _ = files.add("parts.slang", parts.source(b.allocator, use, clashes) catch @panic("OOM"));
    return files.getDirectory();
}

fn refuseClash(use: []const Package, clashes: Clashes) void {
    if (parts.clash(use, clashes)) |two| std.process.fatal(
        "the packages {s} and {s} both do the part '{t}'. Use one of them, or set '{t}' in the game's `clashes` to say what to make of both.",
        .{ two[0].name, two[1].name, two[0].part, two[0].part },
    );
}

/// The Zig module `packages` (`parts.steps`) with those of the game's steps that can be built for `kit`.
fn stepsModule(b: *std.Build, bagel: *std.Build.Module, game: Game, kit: Kit) *std.Build.Module {
    const list = b.createModule(.{ .target = kit.target, .optimize = kit.optimize, .imports = &.{.{ .name = "bagel", .module = bagel }} });
    var here: std.ArrayList(Package) = .empty;
    var left_out: std.StringHashMapUnmanaged(void) = .empty;
    for (game.use) |p| {
        if (p.part.shades() or left_out.contains(p.module)) continue;
        // Two packages may share a module.
        if (list.import_table.get(p.module) == null) {
            const made = if (p.make) |make|
                (if (kit.gpu == .webgpu) null else make(b, kit)) orelse {
                    // Asked once: it may declare options of the build.
                    left_out.put(b.allocator, p.module, {}) catch @panic("OOM");
                    continue;
                }
            else
                b.createModule(.{ .root_source_file = p.file.?, .target = kit.target, .optimize = kit.optimize });
            made.addImport("bagel", bagel);
            list.addImport(p.module, made);
        }
        here.append(b.allocator, p) catch @panic("OOM");
    }
    refuseClash(here.items, game.clashes);
    list.root_source_file = b.addWriteFiles().add("packages.zig", parts.steps(b.allocator, here.items) catch @panic("OOM"));
    return list;
}

fn addShaders(b: *std.Build, engine: *std.Build.Dependency, bagel: *std.Build.Module, gpu: Gpu, loose_shaders: bool, raw: bool, chosen: std.Build.LazyPath, extras: Extras) void {
    bagel.addAnonymousImport("wave", .{ .root_source_file = breakingWave(b, engine.builder) });
    const loose: ?[]const u8 = if (loose_shaders) shader_formats.get(gpu)[1] else null;
    for (shaders) |name| {
        if (!extras.plumes and std.mem.startsWith(u8, name, "plume")) continue;
        _, const out = slangCompile(b, engine.builder, name, gpu, null, chosen) orelse return;
        addShader(b, bagel, loose, name, out);
    }
    for (variants) |v| {
        if (v.only) |only| if (only != gpu) continue;
        if (!extras.plumes and (std.mem.startsWith(u8, v.name, "plume") or std.mem.startsWith(u8, v.suffix, "_plume"))) continue;
        _, const out = slangCompile(b, engine.builder, v.name, gpu, v, chosen) orelse return;
        addShader(b, bagel, loose, b.fmt("{s}{s}", .{ v.name, v.suffix }), out);
    }
    if (raw and gpu == .vulkan) for (raws) |full| {
        const v = rawVariant(b, full);
        _, const out = slangCompile(b, engine.builder, v.name, gpu, v, chosen) orelse return;
        addShader(b, bagel, loose, b.fmt("{s}_raw", .{full}), out);
    };
    switch (gpu) {
        .metal => {
            // Metal has no include path here: what both know of the wind goes before each.
            const wf = b.addWriteFiles();
            const visibility = @embedFile("shaders/wind.metal") ++ @embedFile("shaders/visibility_mesh.metal");
            addShader(b, bagel, loose, "visibility_mesh", wf.add("visibility_mesh.metal", visibility));
            addShader(b, bagel, loose, "visibility_mesh_wind", wf.add("visibility_mesh_wind.metal", "#define WIND 1\n" ++ visibility));
            addShader(b, bagel, loose, "voxel_mesh", wf.add("voxel_mesh.metal", @embedFile("shaders/wind.metal") ++ @embedFile("shaders/voxel_mesh.metal")));
        },
        .vulkan => {
            _, const vm = slangCompile(b, engine.builder, "visibility_mesh", gpu, null, chosen) orelse return;
            addShader(b, bagel, loose, "visibility_mesh", vm);
            _, const vmw = slangCompile(b, engine.builder, "visibility_mesh", gpu, .{ .name = "visibility_mesh", .suffix = "_wind", .defines = &.{"WIND"} }, chosen) orelse return;
            addShader(b, bagel, loose, "visibility_mesh_wind", vmw);
            _, const vxm = slangCompile(b, engine.builder, "voxel_mesh", gpu, null, chosen) orelse return;
            addShader(b, bagel, loose, "voxel_mesh", vxm);
        },
        .webgpu => {
            const wf = b.addWriteFiles();
            const empty = wf.add("empty.wgsl", "");
            addShader(b, bagel, loose, "visibility_mesh", empty);
            addShader(b, bagel, loose, "visibility_mesh_wind", empty);
            addShader(b, bagel, loose, "voxel_mesh", empty);
        },
    }
}

/// Runs the build machine's slangc on `engine`'s shaders/<name>.slang for `gpu`, as `variant` if given, with the parts
/// `chosen` by `partsModule`; returns the step and its output.
fn slangCompile(b: *std.Build, engine: *std.Build, name: []const u8, gpu: Gpu, variant: ?Variant, chosen: std.Build.LazyPath) ?struct { *std.Build.Step.Run, std.Build.LazyPath } {
    const host = b.graph.host.result;
    // Null until the build runner has fetched it; it then reruns this script.
    const slang = engine.lazyDependency(b.fmt("slang_{t}_{t}", .{ host.os.tag, host.cpu.arch }), .{}) orelse return null;
    const suffix = if (variant) |v| v.suffix else "";
    const slangc = std.Build.Step.Run.create(b, b.fmt("slangc {s}{s} {t}", .{ name, suffix, gpu }));
    slangc.addFileArg(slang.path(b.fmt("bin/slangc{s}", .{host.exeFileExt()})));
    slangc.addFileArg(engine.path(b.fmt("shaders/{s}.slang", .{name})));
    // Without it SPIR-V renames a file's only entry point to `main`.
    slangc.addArgs(&.{ "-O3", "-fvk-use-entrypoint-name", "-target", shader_formats.get(gpu)[0] });
    if (gpu == .metal) slangc.addArg("-DUSE_FP16");
    if (gpu == .vulkan) slangc.addArg("-DWIDE_LIGHT"); // gi.light_size
    if (variant) |v| for (v.defines) |d| slangc.addArg(b.fmt("-D{s}", .{d}));
    addImports(engine, slangc, name);
    slangc.addArg("-I");
    slangc.addDirectoryArg(chosen);
    slangc.addArg("-I"); // where the packages find the engine's modules
    slangc.addDirectoryArg(engine.path("shaders"));
    slangc.addArg("-o");
    return .{ slangc, slangc.addOutputFileArg(b.fmt("{s}{s}.{s}", .{ name, suffix, shader_formats.get(gpu)[1] })) };
}

/// Makes `slangc` wait on every file shaders/<name>.slang imports, at any depth, so that only editing one of those
/// compiles it again. Not with slangc's dep file: Zig hashes the files that lists after the compile, so an edit made
/// during it would leave the old shader in the cache as the new one.
fn addImports(engine: *std.Build, slangc: *std.Build.Step.Run, name: []const u8) void {
    const path = engine.fmt("shaders/{s}.slang", .{name});
    engine.dependOnFileContents(engine.path(path));
    const source = engine.root.root_dir.handle.readFileAlloc(engine.graph.io, engine.pathJoin(&.{ engine.root.sub_path, path }), engine.graph.arena, .unlimited) catch |err| std.debug.panic("{s}: {s}: {t}", .{ slangc.step.name, path, err });
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| if (std.mem.startsWith(u8, line, "import ")) {
        const imported = std.mem.trim(u8, std.mem.sliceTo(line["import ".len..], ';'), " ");
        if (std.mem.eql(u8, imported, "parts")) {
            // `partsModule`'s, which imports any of these; a game's own packages are in its folder's name.
            for (parts.all) |p| slangc.addFileInput(engine.path(engine.fmt("shaders/{s}.slang", .{p.module})));
            continue;
        }
        if (std.mem.eql(u8, imported, "extras")) continue; // likewise
        slangc.addFileInput(engine.path(engine.fmt("shaders/{s}.slang", .{imported})));
        addImports(engine, slangc, imported);
    };
}

/// The engine entry point at `entry`, with the engine and the game wired in, and the names of the game's
/// baked `meshes` and `ground` sets known to the engine, which embeds the blobs too in the browser.
fn entryModule(
    b: *std.Build,
    engine: *std.Build.Dependency,
    game: Game,
    meshes: []const std.Build.LazyPath,
    ground: []const std.Build.LazyPath,
    entry: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    gpu: Gpu,
    loose_shaders: bool,
    baked_light: bool,
) *std.Build.Module {
    const options = b.addOptions();
    options.addOption(Gpu, "gpu", gpu);
    options.addOption([]const u8, "name", game.name);
    options.addOption(bool, "loose_shaders", loose_shaders);
    options.addOption(bool, "baked_light", baked_light);
    inline for (.{ "own_surface", "own_textures", "own_air", "own_lights" }, .{ .surface, .textures, .air, .lights }) |option, part| options.addOption(bool, option, for (game.use) |p| {
        if (p.part == part) break true;
    } else false);

    options.addOption(bool, "spreads", for (game.use) |p| {
        if (p.spreads) break true;
    } else false);
    options.addOption(bool, "planet", for (game.use) |p| {
        if (p.planet) break true;
    } else false);
    options.addOption(bool, "wide_lens", game.extras.wide_lens);
    options.addOption(bool, "plumes", game.extras.plumes);

    const bagel = b.createModule(.{
        .root_source_file = engine.path("src/bagel.zig"),
        .target = target,
        .optimize = optimize,
    });
    bagel.addOptions("build_options", options);
    bagel.addImport("baked", bakedModule(b, engine.builder));
    bagel.addImport("light", lightModule(b, engine.builder));
    bagel.addImport("packages", stepsModule(b, bagel, game, .{ .target = target, .optimize = optimize, .gpu = gpu }));
    const raw = for (game.use) |p| {
        if (p.raw) break true;
    } else false;
    addShaders(b, engine, bagel, gpu, loose_shaders, raw, partsModule(b, game.use, game.clashes, game.extras), game.extras);

    const embedded = gpu == .webgpu;
    const format = worldFormat(b, engine.builder);
    bagel.addImport("world_format", format);
    bagel.addImport("world_files", worldFiles(b, engine.builder, format, if (embedded) game.web_world orelse game.world else game.world, embedded));
    var list: std.Io.Writer.Allocating = .init(b.allocator);
    const w = &list.writer;
    w.print("pub const embedded = {};\npub const names: []const []const u8 = &.{{", .{embedded}) catch @panic("OOM");
    for (game.meshes[0..meshes.len]) |mesh| w.print(" \"{f}\",", .{std.zig.fmtString(mesh.name)}) catch @panic("OOM");
    w.writeAll(" };\npub const blobs: []const []const u8 = &.{") catch @panic("OOM");
    if (embedded) for (game.meshes[0..meshes.len]) |mesh| w.print(" @embedFile(\"{f}\"),", .{std.zig.fmtString(mesh.name)}) catch @panic("OOM");
    w.writeAll(" };\npub const ground_names: []const []const u8 = &.{") catch @panic("OOM");
    for (game.ground[0..ground.len]) |set| w.print(" \"{f}\",", .{std.zig.fmtString(set.name)}) catch @panic("OOM");
    w.writeAll(" };\npub const ground_blobs: []const []const u8 = &.{") catch @panic("OOM");
    if (embedded) for (game.ground[0..ground.len]) |set| w.print(" @embedFile(\"ground/{f}\"),", .{std.zig.fmtString(set.name)}) catch @panic("OOM");
    w.writeAll(" };\n") catch @panic("OOM");
    const baked_meshes = b.createModule(.{ .root_source_file = b.addWriteFiles().add("baked_meshes.zig", list.written()) });
    if (embedded) for (meshes, game.meshes[0..meshes.len]) |blob, mesh| baked_meshes.addImport(mesh.name, b.createModule(.{ .root_source_file = blob }));
    if (embedded) for (ground, game.ground[0..ground.len]) |blob, set| baked_meshes.addImport(b.fmt("ground/{s}", .{set.name}), b.createModule(.{ .root_source_file = blob }));
    bagel.addImport("baked_meshes", baked_meshes);

    const game_module = b.createModule(.{
        .root_source_file = game.root,
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "bagel", .module = bagel }},
    });
    for (game.data) |d| game_module.addImport(d.name, b.createModule(.{ .root_source_file = d.file }));

    return b.createModule(.{
        .root_source_file = engine.path(entry),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "bagel", .module = bagel },
            .{ .name = "game", .module = game_module },
        },
    });
}
