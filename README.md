# Bagel

A game engine written in Zig, built for dense, large-scale environments. A game is a separate project that pulls the engine in as a dependency; see [examples/forest](examples/forest).

GPU backends, each written separately so none is held to a common subset:

- Vulkan (Linux, Windows)
- Metal (macOS)
- WebGPU (browser, via a wasm build)

Shared shaders are written in Slang and compiled to SPIR-V, Metal shading language and WGSL. Metal also has native visibility and voxel mesh shaders.

## Start a separate game

The [minimal sample](examples/minimal/game.zig) is a standalone Zig package with its own build script. It draws a rotating colored box with no world or imported assets.

```sh
cd examples/minimal
zig build run
zig build web
```

The [forest scene](examples/forest/src/game.zig) uses the same package. Its [camera](examples/forest/src/camera.zig) owns movement and bookmarks. Its [reference environment](examples/forest/src/reference.zig) chooses habitats, meshes and landmarks. The engine handles rendering, streaming and placement.

## Run the forest

```bash
cd examples/forest && zig build run -Doptimize=ReleaseFast
```

The [forest sample guide](examples/forest/README.md) covers its options, quality settings, optional scans, captures and measurements.

## Run the places

A beach near sunset, a headland in flower and a waterfall in a wood, each made after a photo. Keys 1 to 3 go from one to the next.

```bash
cd examples/places && zig build run -Doptimize=ReleaseFast
```

The repository holds the code that makes them, not their models and textures (about 540 MB), so this shows bare ground, sky and water. The [places guide](examples/places/README.md) says how to make or get the rest, and how to pack a build that runs by itself.

The [backyard](examples/backyard/README.md) is a house and its garden after a path-traced film, which it plays live through the film's own camera, and the [classroom](examples/classroom/README.md) a school room lit by its windows alone; their models too are made from downloads.

## Plough some snow

```bash
cd examples/snow && zig build run -Doptimize=ReleaseFast
```

The [snow sample](examples/snow/game.zig) is a slope and a board that carves down it, in one file with no assets: tracks that stay, banks of what fell, and powder in the sun. [Loose ground and grains](docs/loose-ground.md) says how it works.

## Build

Needs Zig 0.17.1 or newer.

The first build downloads the official Slang shader compiler for the build machine (60 to 85 MB, once). Nothing else needs installing to build. Build machines can be macOS, Linux or Windows on x86_64 or aarch64; only macOS on Apple Silicon has been run so far.

To run Vulkan on macOS, install MoltenVK and point SDL at the loader:

```bash
brew install molten-vk vulkan-loader
```

```bash
SDL_VULKAN_LIBRARY=/opt/homebrew/lib/libvulkan.1.dylib zig build run -Dgpu=vulkan
```

## Write a game

A game supplies two functions. The engine owns the window, frame loop and GPU. Use `addInstances` for static batches and `addInstance` for individually editable objects. Set `Mesh.color` in linear RGB for procedural geometry. The following game has no external assets.

```zig
const bagel = @import("bagel");

pub fn init(app: *bagel.App) !void {
    const box = try app.addMesh(bagel.shapes.box);
    _ = try app.addInstance(box, .{
        .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 },
    });
    app.setEffects(.{ .shadows = true, .temporal_aa = true });
}

pub fn update(app: *bagel.App, _: f32) !void {
    app.camera.position = .{ 1, 1, 3 };
    app.camera.target = .{ 0, 0, 0 };
}
```

Keep the returned `InstanceId` to call `app.updateInstance(id, transform)` or `app.removeInstance(id)`. Removal invalidates that handle. The next spawn of the same mesh can reuse the slot. What a larger scene leaves behind unused is cut off the next time instances or meshes are added, so it costs the frames after nothing. Load baked meshes and large batches at initialization, since growing the baked stream rebuilds its GPU buffers.

After `drawWorld`, call `app.setQuality` and then `app.setEffects` to override specific settings. Effects include shadows, fine casters, indirect light, screen bounce, metering and temporal AA, and `world_scale` for a player much smaller or larger than a person: at a quarter, shadows and bounced light are four times finer and reach a quarter as far, and `near_shadows` makes those next to the eye finer still. Each call resets history, so change settings on transitions. Use `app.cameraCut()` after teleporting, or `app.cameraCutFrom(camera)` for a cut to a camera on the move, with where it was a frame before, for its motion blur.

Three more are off unless a game asks, and take no time until then: `.rooms` for games that go indoors (bounced light that walls stop and that turns corners), `.soft_shadows` (edges that blur with the way to what casts them, as leaf shadows do) and `.contact_shadows` (those too fine for the shadow maps, near the eye; where a card traces rays, all shadows there but those of what the wind moves are traced, as sharp and as soft as real ones). `examples/backyard` and `examples/classroom` use them, the classroom with `.fine_casters` too, or the sun would show through the joints of its ceiling as a line of dashes. Indoors, `.folds` darkens gaps, folds and where things touch; it is on with `.rooms` and can be switched off for a flatter look. `.leaf_folds` does the same for leaves, where a card traces rays: a carpet of herbs or a heap of litter gets its depth from it. `examples/trailer` uses it.

One call to `app.setQuality` sizes everything that has a grain: how closely meshes follow their shape, the sea's own mesh, the live water's cells, foam and drops, and the cells and grains of snow and other loose ground. The meshes and the sea also follow the picture's pixels, so a larger picture gets finer ones without any setting.

Without that call, or with `.auto`, the engine holds `app.frame_rate`, 60 a second unless the game says otherwise. When the graphics card is too slow for it, what is far is simplified first, little by little and never what is near; if that is not enough, the scene is drawn smaller, in three steps down to two thirds. It comes back in the opposite order ([src/render/steady.zig](src/render/steady.zig)).

The quality also sets what light indoors may cost, through `app.renderer.gi.indoors`, whose parts a game can set by itself after `setQuality`:

| | `ultra` | `high`, `balanced` | `native`, `fast` |
|---|---|---|---|
| Pixels between gathered points | 2 | 3 | 4 |
| Tile a probe stands in, pixels at least | 8 | 16 | 24 |
| Frames for a probe to look all ways | 1 | 2 | 2 |
| Rays from the walls' cells | 4 times | 1 | 1 |
| Lines a pixel looks along for folds | 4 | 1 | 1 |

On a card that traces rays (Vulkan with ray queries, such as any GeForce RTX) rays find the bounced light instead, indoors and out, from the scene's own triangles; `app.renderer.gi.rays = 0` or `--rays 0` turns them off.

`native` has more pixels than `high`, so its sparser tiles come to about as many probes. `ultra` is meant for graphics cards well above a laptop's.

A game whose surroundings and sun stand still can have its bounced light baked while it is built, with one line in `build.zig`:

```zig
.baked_light = .{ .centre = .{ 0, 1.5, 0 }, .half = .{ 6, 2, 6 }, .detail = 0.1 },
```

The box is where the game is played; in it light is found every `detail` metres, and coarser the farther out ([src/render/light.zig](src/render/light.zig)). The build runs the game to see what stands about, which needs a graphics card, traces the light's paths on the processor ([tools/light](tools/light)), and installs `<name>.light` beside the executable. It bakes again only when the scene, its light or a mesh has changed. Bake for better light, not for speed: in the squirrel sample on an M1 Pro the lookup takes 0.6 ms where finding the light live took 2.8 ms, but a whole frame of 21 ms gets at most about 0.3 ms shorter, as its time goes to shading, shadows and geometry. The sun, lamps and all shadows stay live, and what moves takes the baked light where it is but casts none of its own back. When the sun has moved by half a degree the live light starts to come in, and by three degrees, or in other weather, it does all the work, as in a game with nothing baked. `-Dbaked-light=false` builds without it and `--without baked-light` runs without it. Only what `addInstances` places is baked: not `drawWorld`'s ground, which games with it cannot bake yet. Browser builds and builds for another machine have the live light.

`app.addGroundCover(mask, layers)` copies a single-channel byte map on the world's grid. Each layer supplies a baked mesh ID and a rule for groups per 8 m square, copies per group, seed, scale, spread radius, slope and ground alignment. A 9 × 9 tile window follows the camera. Only newly exposed tiles are populated. A zero mask excludes roots. The scatter pass also rejects roots at or below the conservative stream level after placement. Use `app.addDetailMesh` for small objects with their own pixel thresholds. Set `.landmark = true` to keep a mesh on clusters beyond the canopy handover. Independently, `.mineral = true` opts a mesh into terrain bedding and moss weathering.

A high-polygon mesh is baked into a cluster hierarchy at build time, with its materials and textures, so the triangles drawn follow its size on screen. Name the glTF (or OBJ) file in `build.zig` and add the mesh by name in the game:

```zig
// build.zig
bagel.addGame(b, .{
    .name = "forest",
    .root = b.path("src/game.zig"),
    .meshes = &.{.{ .name = "tree", .source = b.path("assets/tree.gltf") }},
});

// game.zig
const tree = try app.addBakedMesh("tree");
try app.addInstances(tree, instances);
```

Desktop builds install each baked mesh beside the executable (`zig-out/bin/tree.bglm`) and read it at run time, so keep the two together; the browser build embeds it in `game.wasm`. Material textures must be square with a power-of-two side. The bake halves any larger than 4096 texels (set `.max_texture_size` on the mesh for a lower limit; the browser build bakes again at most 1024) and stores them block-compressed: base colour and metallic-roughness as BC7, normal maps as BC5. Each texture is drawn at its own size, up to `app.renderer.texture_size` texels (4096 unless the game sets it before the first frame); a browser without BC textures gets them decoded at load.

Foliage, the mesh's two-sided alpha-tested materials, is drawn at 1.5 times the error of the rest, so leaves switch to coarser levels sooner while wood, rock and terrain keep one pixel; set `.foliage_error` on the mesh to change that (1 for no difference), and `.wood_error` likewise for the other materials. The summer oak and beech use 2 for foliage and 3 for wood. An alpha test that would pass over at least 99.5% of a material's area is dropped by the bake, which prints each material's share.

`app.environment` is what the scene is lit by, read every frame: the time of day, date and latitude place the sun, `exposure` is the exposure value (15 for full sun; `environment.meteredExposure()` gives one that follows the sun and sky), `follow_scene` is how far the exposure goes along with the picture, as a camera's own does (0, the default, for not at all; 1 for all the way, up to `follow_most` stops), `follow_aim` is the mean of the picture's log2 brightness it aims at and how many stops it may also darken, and `tone_curve` picks AgX (the default), ACES or `cones`, which follows how the eye answers light and has more contrast. `lens` adds what a camera does to that light: glare around the sun and bright sky, depth of field (`aperture`, `focus`), softness, straight lines that bow a little near the edges (`distortion`), the true picture of a fisheye or an action camera, up to half of all there is to see and more (`wide`),`wide`, with `.extras = .{ .wide_lens = true }` in `addGame`), a vignette, the blur of what moves (`shutter`, the seconds it is open: 1/48 for a film's), the sharpening an action camera or a telephone gives its own picture (`sharpen`) and film grain. `grade` colours the finished picture: a mix, slope, offset and power for each channel, and saturation. `eyes` shows a dark room and its bright window together, as someone standing there sees them, and takes dim light for white. `sky_light` makes the sky overhead light things more or less strongly than it looks, and `sky_tint` in another colour. Left at their defaults, none of them changes a pixel or costs anything; `examples/places` sets both for each of its views, and `examples/squirrel` has the shutter. `lamps` and `dust` list the lamps there are and where the air is dusty, for games that use those [packages](docs/packages.md#lamps-and-dust), and `planet` is the whole ball below, for games that [climb off it](docs/packages.md#a-planet).

A project that bakes a mesh also downloads and compiles meshoptimizer for the bake tool, on the build machine only.

A large world is baked ahead of time into a folder of files: a height map, density maps, and the placed instances split into square regions (the formats are in `src/world/format.zig`; a project's own generator imports them with `bagel.worldFormatModule(b)`). Name the folder in `build.zig`, open it in the game, and tell it where the camera is each frame; regions near the camera are loaded on a worker thread and the far ones released:

```zig
// build.zig
bagel.addGame(b, .{ .name = "forest", .root = b.path("src/game.zig"), .world = world_dir, .web_world = small_world_dir });

// game.zig
const world = try app.openWorld(512); // keep regions within 512 m loaded
const changes = try world.update(app.camera.position); // each frame: the slots of world.instances that changed
const ground = world.ground.height(x, z);
```

Desktop builds install the world beside the executable (`zig-out/bin/world/`); the browser build embeds `web_world`, or `world` if that is not set.

To draw the world, map each kind of the world's index to a baked mesh, and name the ground's layers (below) if the game lists `bagel.ground` in its `use`. From then on `app.render` draws the terrain and streams the instances in, updating the world itself, so the game stops calling `world.update`; `app.loadWorld()` waits until everything in range is loaded:

```zig
try app.drawWorld(&.{
    .{ .kind = "broadleaf", .mesh = "tree" },
    .{ .kind = "shrub", .mesh = "tree", .scale = 0.25 }, // optional: scales every instance of the kind
});
try app.extras().ground.draw(app, &.{
    .{ .set = "litter", .map = "ground_litter" }, // a ground set, and the world's map of where it lies
    .{ .set = "meadow", .map = "ground_meadow", .blades = .{} }, // optional: grass grows here
});
```

Kinds left out are not drawn.

The ground is blended from 1 to 8 layers. Each is a ground set, a tiling surface baked at build time from four square images of one size: base colour, normal map (green up the image, as glTF's), roughness and height, with the metres one repeat covers. The world supplies where each lies: a map per layer, 0 to 1, on the world's map grid; the sample's generator writes them from its own rules (`examples/forest/tools/world/cover.zig`). Where a texel's weights do not add up to 1 they are divided by their sum.

```zig
// build.zig
bagel.addGame(b, .{
    // ...
    .ground = &.{.{
        .name = "litter",
        .size = 2.5, // metres
        .base_color = b.path("ground/litter_color.png"), // PNG or JPEG
        .normal = b.path("ground/litter_normal.png"),
        .roughness = b.path("ground/litter_roughness.png"),
        .height = b.path("ground/litter_height.png"),
        .mean = .{ 0.07, 0.055, 0.032 }, // optional: the linear colour to scale the base colour to on average
    }},
});
```

The bake stores each as one baked mesh (`zig-out/bin/ground/litter.bglm`): height in the base colour's alpha, the textures block-compressed and limited as a mesh's are. The terrain tiles the layers in world space, from above and, on steep ground, from the side; each pixel blends the three layers that weigh most there, by height, so stones stand out of litter rather than fading into it. A second, larger and turned repeat takes over as a repeat shrinks on screen, and far away each layer gives way to its mean colour, so hills show no pattern; `.mean` sets that colour, so a world keeps its look whichever surfaces fill it. All layers are drawn at the size of the smallest.

Far away, a baked mesh is drawn from a voxel form baked beside its clusters, which costs far less than its triangles. It switches over when the mesh's voxel cube is `app.renderer.far.switch_px` pixels tall (32 by default; 0 keeps clusters at every distance), cross-fading over `app.renderer.far.band` metres (15). A detail mesh with `.landmark = true` retains its cluster LOD beyond the canopy band. A kind can switch at its own size with `.switch_px` in `drawWorld`; the sample gives its rocks a size next to nothing so they stay clusters, since solid shapes lose more as voxels than foliage does. The view's range is `openWorld`'s radius: everything loaded is drawn, as voxels beyond the switch.

`zig build test` at the repo root runs the engine's CPU tests.

### Change how it looks

A game picks packages for the parts of the renderer, or writes its own: `.use = &.{bagel.cel}` in `build.zig` shades everything as a cartoon and keeps the engine's shadows, bounced light and fog. Two packages for one part stop the build unless the game says what to make of them. See [docs/packages.md](docs/packages.md).

Textures can be made from code instead of downloaded: a short Zig file says how a surface is built up, and `bagel.makeMaterial` runs it when the game is built. See [docs/materials.md](docs/materials.md). Plants can be too, with their leaves and bark: `bagel.makePlant`, see [docs/plants.md](docs/plants.md).

So can people: `bagel.makePerson` makes a head and shoulders with skin, eyes and hair from a seed and a few numbers. See [docs/people.md](docs/people.md).

## Layout

| Folder | What it holds |
|---|---|
| `src/bagel.zig` | The public API a game imports |
| `src/render` | The renderer; each `*test.zig` is a part of the `--smoke` self-test |
| `src/gpu` | The Metal, Vulkan and WebGPU backends behind `src/gpu.zig` |
| `packages` | Packages a game may add: DLSS, FSR and MetalFX ([docs/packages.md](docs/packages.md)) |
| `src/audio` | The mixer and the sound scene every game has |
| `src/world`, `src/platform`, `src/math`, `src/entry` | World streaming and scatter, windows and input, maths, the desktop and browser entry points |
| `extras` | Parts a game may list: the sounds of nature and of footsteps, glass and windows, water, the ground with its grass ([docs/packages.md](docs/packages.md)) |
| `shaders` | Slang shaders for every backend, and Metal's mesh shaders |
| `tools/bake` | The mesh, texture and ground baker, run at build time |
| `tools/material` | Textures from code: what a material file imports, run at build time |
| `tools/plant` | Trees, bushes and flowers from code: what a plant file imports, run at build time |
| `tools/person` | People from a few numbers, run at build time |
| `licenses` | The licences of others' work that parts of this repo are rewritten from |
| `web` | The browser page and its host functions |
| `examples` | [forest](examples/forest/README.md), [places](examples/places/README.md), [backyard](examples/backyard/README.md), [classroom](examples/classroom/README.md), [materials](examples/materials/README.md), [plants](examples/plants/README.md), [people](examples/people/README.md), [plants](examples/plants/README.md), [squirrel](examples/squirrel/README.md), [trailer](examples/trailer/README.md), and [snow](examples/snow/game.zig), [toyworld](examples/toyworld/game.zig) and [minimal](examples/minimal/game.zig) with no assets |

## Docs

- [Build plan](docs/plan.md): decisions, layout and milestones.
- [Materials](docs/materials.md): textures from code.
- [Plants](docs/plants.md): trees, bushes and flowers from code.
- [People](docs/people.md): faces from a seed and a few numbers.
- [Packages](docs/packages.md): changing how surfaces and the air look, with yours or the engine's; lamps and dust.
- [Forest rendering](docs/forest-rendering.md): how the image is made, measurements and limits.
- [Water](docs/water.md): the sea, streams and falls, and what moves them.
- [Loose ground and grains](docs/loose-ground.md): snow, sand and mud that keep their tracks, what flies from them, and what it costs.
- [Audio](docs/audio.md): the mixer, sounds of your own, the sounds of the open air and recording them.
