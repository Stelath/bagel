# Bagel

A game engine written in Zig, built for dense, large-scale environments. A game is a separate project that pulls the engine in as a dependency; see [samples/forest](samples/forest).

GPU backends, each written separately so none is held to a common subset:

- Vulkan (Linux, Windows)
- Metal (macOS)
- WebGPU (browser, via a wasm build)

Shaders are written once in Slang and compiled at build time to SPIR-V, Metal shading language and WGSL.

## Run the sample

Needs Zig 0.17.1 or newer.

```bash
cd samples/forest && zig build run
```

From `samples/forest`:

| Command | What it does |
|---|---|
| `zig build run` | Runs with the platform's backend: Metal on macOS, Vulkan elsewhere. The left and right arrows move the time of day. |
| `zig build run -- --smoke` | Runs the engine self-test (GPU culling, cluster selection, occlusion culling, the far field and shading against CPU and forward references) and exits 0 if it passes. |
| `zig build run -Doptimize=ReleaseFast -- --bench` | Runs 300 frames from each of three views (the game's usual camera, eye height inside the trees, then eye height on the highest hill) and prints one line per view: average frame time, GPU time, and what was drawn. `--passes` adds the GPU time of each pass, `--split` where the last frame's triangles went (by mesh, level, distance and size on screen, and how many won no pixel), `--without occlusion`, `instances`, `clusters`, `frustum` or `cones` switches that part of culling off, and `--error PIXELS` draws clusters at that much error instead of one pixel. |
| `zig build run -- --frame out.ppm` | Draws one frame offscreen, read back from the GPU, and writes it as a PPM image. `--view N` picks a bench view, `--look X,Y,Z,X,Y,Z` an eye and a target, `--time HOURS` the time of day, `--size WIDTHxHEIGHT` the size. |
| `zig build web` | Builds the browser version into `zig-out/web`; serve that folder over HTTP. Add `?smoke` to the URL for the self-test. |
| `zig build -Dtarget=x86_64-windows-gnu` | Cross-compiles. `x86_64-linux-gnu` works the same way. |
| `zig build run -Dgpu=vulkan` | Forces Vulkan on macOS (see below). |
| `zig build run -Dassets=<folder>` | Bakes models downloaded to a folder on your machine in place of the stand-in meshes (below). |

`tools/stand_ins.zig` generates trees, shrubs, rocks and their textures at build time. The generated shrub and rock geometry also stand in for the fern and stump. The default build needs no downloaded models. `-Dassets` replaces them with models you download yourself. The folder must hold [Poly Haven](https://polyhaven.com)'s 2k glTF downloads as `polyhaven/models/<name>/<name>_2k.gltf` for `fir_tree_01`, `shrub_02` and `rock_moss_set_02` (with the separate alpha PNGs of the first two in their `textures/` folders), and the 2k PNG texture set `bark_brown_02` in `polyhaven/textures/`, whose colour goes on the generated broadleaf's bark. Where the folder also holds better ones, they are used instead, and the build output says which each kind comes from: `converted/broadleaf.glb`, `converted/conifer.glb` and `converted/shrub.glb` for the trees, and Megascans' Mossy Forest Boulder (its high glTF download unpacked as `fab/mossy_forest_boulder_wfstcdnaw_gltf_high/`) for the rock, with its 4096 textures. The ground's five layers are stand-ins `tools/ground.zig` generates; with `-Dassets` they are Megascans surfaces, each its 4K JPEG download unpacked as `fab/<name>_4k/`: Rocky Forest Floor (`rocky_forest_floor_vl0gbbwo`) under the trees, Forest Floor (`forest_floor_sfjmafua`) in the open, Mossy Forest Floor (`mossy_forest_floor_vfylbge`) where it is wet, River Bank Rocks (`river_bank_rocks_tcnjehgs`) on crags and steep rocky ground, and Pebble Ground (`pebble_ground_uk1medslw`) along the stream, baked at 2048; a layer whose surface the folder lacks stays the stand-in. The browser build embeds every mesh in `game.wasm`, so build it without `-Dassets`.

The converted trees come from Fab's Megaplants USD downloads, by `samples/forest/tools/convert_trees.sh <folder>`, which needs [Blender](https://www.blender.org) and `usdcat` and is only for preparing these files; the build never runs it. It takes the English Oak (`fab/tree_english_oak_forest_01_usd/`) as the broadleaf and the Common Hazel (`fab/tree_common_hazel_01_usd/`) as the shrub, each brought within a triangle budget the renderer's pair lists hold, and dresses them with the Megascans texture sets it finds under `fab/`: bark in a folder named like `*oak_bark*` or `*beech_bark*`, leaves in `*oak_leaves*` or `*hazel_leaves*`, else Poly Haven's `bark_brown_02` and the leaves of `tree_small_02`. Run it again after adding sets. `tools/convert_tree.py` does one tree and says what each reduction removes.

The desktop renderer runs on Metal and Vulkan. The WebGPU sample uses a smaller 2048 m world. Testing Vulkan through MoltenVK on a Mac does not establish performance on native Vulkan hardware.

### Explore the forest

The desktop sample uses the same seed and camera views for each quality setting. In a window, hold the right mouse button to look around, move with WASD and change height with Q and E. From `samples/forest` run

```sh
zig build run -Doptimize=ReleaseFast -- --weather partly --quality balanced
zig build run -Doptimize=ReleaseFast -- --bench --size 1920x1080 --weather partly --quality fast
```

| Setting | Internal scale per axis | Cluster error in pixels | Grass range | Terrain range | Regional canopy starts |
|---|---:|---:|---:|---:|---:|
| auto | 1 up to 4 million pixels, then 2/3 | 1 | 100% | 100% | 1000 m |
| native | 1 | 1 | 100% | 100% | 1000 m |
| high (laptop) | 2/3 | 1.5 | 115% | 82% | 500 m |
| balanced | 0.85 | 1.15 | 90% | 82% | 850 m |
| fast | 2/3 | 2 | 75% | 62% | 680 m |

High targets laptop play at 1920×1080 output. It uses 1280×720 internal rendering with temporal reconstruction, longer grass range and the reference scene's detailed shadows. It moves to voxel trees at 50 projected pixels and allows voxels up to three pixels wide where the available levels permit it. Balanced favours higher internal resolution. The default reference scene remains available for full-detail comparisons.

The canopy distances above are for the desktop forest. To compare transitions use `--handover METRES` between zero (exclusive) and the original handover distance. The renderer still streams the original radius, so changing this value does not require a new world.

Call `app.setQuality(.balanced)` after `drawWorld` to use a preset in a game. Changing it resets temporal history. Explicit `--scale` and `--error` override the preset. Turning off temporal filtering with `--without taa` uses the full output size.

Use `--weather clear|partly|overcast|foggy_morning|after_rain` and optionally `--wind` with a speed in metres per second from 0 to 20. Grass and leaf motion share the weather clock. The benchmark uses a fixed step. Supply `--move DX,DY,DZ,TURN` for translation in metres and yaw in radians per frame, for both frame sequences and benchmarks.

With `-Dassets` the sample uses Poly Haven's fern_02 and the Mossy Tree Stump scan if present. Otherwise it uses the generated shrub and rock geometry. The meadow's `density_flowers` map controls flowering grass tips and the color of distant patches. All downloaded and converted files stay outside the repository.

### Optional summer forest

The original converted assets still work. If the English oak B and European beech B USD models, bark textures and leaf atlases are available in the folders named by the script, run the following from `samples/forest` on macOS. The converter uses Blender and usdcat. It writes separate assets under `converted/summer`. Repeating the command replaces those summer files.

```sh
tools/convert_summer.sh "$HOME/3D Assets"
zig build -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
zig-out/bin/forest --time 11 --weather partly --quality fast --size 1920x1080
```

The sample selects the summer oak if present and mixes in beech where a beech scan is available. The beech uses hazel leaves when a beech atlas is unavailable. For the scanned meshes the bake allows more projected error on wood than foliage. Small ferns, stumps and rocks stop drawing below their minimum apparent diameter. The canopy bake uses the same species assignments as the streamed forest.

### Summer reference environment

The optional desktop scene places a 500 m square meadow, woodland terrace, path and stream bend in the default million-tree world. Wooded ridges extend beyond the site. Keep the default world size and seed and omit `-Dtrees`. The browser retains the smaller procedural world. Build the desktop scene from `samples/forest` with local scans.

```sh
# Run these conversions only once or when the source art changes.
tools/convert_summer.sh "$HOME/3D Assets" --reference
tools/convert_reference.sh "$HOME/3D Assets"
zig build run -Dreference=true -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

Press 1 through 7 for the meadow, woodland, stream, pasture oak, valley path, woodland clearing and open pasture. Hold the right mouse button to look, use WASD and Q/E to fly, and use the left and right arrows for time of day. The matching capture indices are 0 through 6. For example, run `zig-out/bin/forest --frame slope.ppm --view 3 --size 1920x1080`. The default reference scene renders at full size with 0.74 pixels of cluster error, a longer grass range and a 28-pixel voxel switch. The near-field indirect light samples every second render pixel on each axis by default, every third on Balanced and every fourth on High and Fast. Both High and Fast use two indirect lighting cones per side.

For laptop play after conversion, run this from `samples/forest`.

```sh
zig build run -Dreference=true -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets" -- --quality high --size 1920x1080
```

The reference conversion widens the canopy and writes its own oak and beech under `converted/reference`. It retains more lower trunk geometry and uses 2K leaf maps. Keep the same original summer scans and add the English Oak C and Silver Birch A USD files named in `tools/convert_reference.sh`, the high glTF sets for Mossy Tree Log (rdkeg) and Mossy Rock Formation (plfhy), Stones and Pebbles Pack (ukhkbediw), and the 2K Poly Haven models below. Unpack the pebble glTF into `fab/stones_and_pebbles_pack_ukhkbediw_gltf_high/`, keeping its buffer and texture paths intact. If present, the fern and Mossy Tree Stump (qdyf7) replace stand-ins. Optional texture folders under `fab/` are `silver_birch_bark`, `birch_leaves` and `beech_leaves`. Supply PNG or JPEG maps, including opacity for leaves. The defaults use beech bark and hazel leaves.

```sh
dl3d fetch polyhaven:fern_02 polyhaven:celandine_01 polyhaven:nettle_plant polyhaven:grass_medium_02 --res 2k
dl3d fetch polyhaven:dry_branches_medium_01 polyhaven:root_cluster_02 polyhaven:rock_face_02 --res 2k
dl3d fetch polyhaven:bark_debris_01 polyhaven:tree_stump_01 polyhaven:dead_tree_trunk_02 polyhaven:coastal_cliff_04 polyhaven:shrub_sorrel_01 polyhaven:rock_moss_set_02 --res 2k --format gltf
dl3d fetch polyhaven:forest_leaves_03 polyhaven:leafy_grass --res 2k --format jpg
```

The two conversion commands above recalibrate opaque leaf texels in linear light before baking. Rerun them for an older reference conversion. The new default is 08:09 solar time. Use the same view and time to compare the nearby bounce with the voxel estimate alone.

```sh
zig-out/bin/forest --frame woodland.ppm --size 1920x1080 --view 1
zig-out/bin/forest --frame voxel-only.ppm --size 1920x1080 --view 1 --without screen-bounce
zig-out/bin/forest --frame gravel.ppm --size 1920x1080 --look "-2862,127.79,-2432.25,-2860,127.10,-2431.90"
```

The sample checks manually installed files first, then `dl3d/sources/<provider>/<id>/files` under the asset root for matching Poly Haven and Fab files. Use the listed folder names as Fab IDs for optional textures. Keep acquired art, manifests and generated binaries outside Git. The sample bakes its own node selections and budgets. To bake independent assets from another project, run `zig build bakers` at the engine root, then point `dl3d bake` at the resulting `zig-out/bin` with `--bin`.

### Reproduce measurements

Build the sample in ReleaseFast mode and pass its executable to `tools/compare.py` with a new output directory. The tool uses the Python standard library. It runs serially and writes the raw logs, a CSV with GPU and frame times plus geometry counts, and optional sequences for the meadow, wildflower slope, woodland, stream bank and ridge.

```sh
zig build -Doptimize=ReleaseFast
python3 tools/compare.py zig-out/bin/forest .zig-cache/forest-baseline --runs 3 --frames 12
python3 tools/compare.py zig-out/bin/forest .zig-cache/forest-fast --quality fast --sizes 1920x1080
```

Measurements report the output and internal size, average wall and GPU time, and percentiles of CPU-side frame intervals with one frame in flight. Compare each view independently. Check the draw counts, streaming range and indirect lighting list before trusting timing results. The demo routes assume the default 8192 m desktop world and seed 1.

For density experiments use `zig build world -Dworld-size=1024 -Dtrees=28000`. Both options also affect the desktop game build. The generator enforces spacing and reports `NotEnoughRoomForTrees` if the requested count cannot fit. The browser world retains its normal size and tree count.

The first build downloads the official Slang shader compiler for the build machine (60 to 85 MB, once). Nothing else needs installing to build. Build machines can be macOS, Linux or Windows on x86_64 or aarch64; only macOS on Apple Silicon has been run so far.

To run Vulkan on macOS, install MoltenVK and point SDL at the loader:

```bash
brew install molten-vk vulkan-loader
```

```bash
SDL_VULKAN_LIBRARY=/opt/homebrew/lib/libvulkan.1.dylib zig build run -Dgpu=vulkan
```

## Write a game

A game supplies two functions; the engine owns the window, the frame and the GPU. This draws a million boxes, culled on the GPU:

```zig
const bagel = @import("bagel");

pub fn init(app: *bagel.App) !void {
    const box = try app.addMesh(bagel.shapes.box); // or your own vertices and indices
    try app.addInstances(box, instances);           // position, scale, rotation each
}

pub fn update(app: *bagel.App, dt: f32) !void {
    app.camera.position = .{ 0, 40, -120 };
}
```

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

`app.environment` is what the scene is lit by, read every frame: the time of day, date and latitude place the sun, `exposure` is the exposure value (15 for full sun; `environment.meteredExposure()` gives one that follows the sun and sky), and `tone_curve` picks AgX (the default) or ACES.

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

To draw the world, map each kind of the world's index to a baked mesh and name the ground's layers (below). From then on `app.render` draws the terrain and streams the instances in, updating the world itself, so the game stops calling `world.update`; `app.loadWorld()` waits until everything in range is loaded:

```zig
try app.drawWorld(.{
    .kinds = &.{
        .{ .kind = "broadleaf", .mesh = "tree" },
        .{ .kind = "shrub", .mesh = "tree", .scale = 0.25 }, // optional: scales every instance of the kind
    },
    .ground = &.{
        .{ .set = "litter", .map = "ground_litter" }, // a ground set, and the world's map of where it lies
        .{ .set = "meadow", .map = "ground_meadow" },
    },
});
```

Kinds left out are not drawn.

The ground is blended from 1 to 8 layers. Each is a ground set, a tiling surface baked at build time from four square images of one size: base colour, normal map (green up the image, as glTF's), roughness and height, with the metres one repeat covers. The world supplies where each lies: a map per layer, 0 to 1, on the world's map grid; the sample's generator writes them from its own rules (`samples/forest/tools/world/cover.zig`). Where a texel's weights do not add up to 1 they are divided by their sum.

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

Far away, a baked mesh is drawn from a voxel form baked beside its clusters, which costs far less than its triangles. It switches over when the mesh's voxel cube is `app.renderer.far.switch_px` pixels tall (32 by default; 0 keeps clusters at every distance), cross-fading over `app.renderer.far.band` metres (15). A kind can switch at its own size with `.switch_px` in `drawWorld`; the sample gives its rocks a size next to nothing so they stay clusters, since solid shapes lose more as voxels than foliage does. The view's range is `openWorld`'s radius: everything loaded is drawn, as voxels beyond the switch.

`zig build test` at the repo root runs the engine's CPU tests.

## Docs

- [Build plan](docs/plan.md): decisions, layout and milestones.
