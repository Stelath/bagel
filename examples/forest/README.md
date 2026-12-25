# Forest sample

A million-tree forest drawn by the engine. The game code is in [src](src): the [scene](src/game.zig), the [camera](src/camera.zig) and the [reference environment](src/reference.zig). The [tools](tools) generate the world and prepare optional scans.

Needs Zig 0.17.1 or newer.

Run everything here from `examples/forest`.

| Command | What it does |
|---|---|
| `zig build run` | Runs with the platform's backend: Metal on macOS, Vulkan elsewhere. The left and right arrows move the time of day. |
| `zig build run -- --smoke` | Runs the engine self-test (GPU culling, cluster selection, occlusion culling, the far field and shading against CPU and forward references) and exits 0 if it passes. |
| `zig build run -Doptimize=ReleaseFast -- --bench` | Runs 300 frames from each of three views (the game's usual camera, eye height inside the trees, then eye height on the highest hill) and prints one line per view: average frame time, GPU time, and what was drawn. `--view N` measures one view alone, `--view N,N` several. `--passes` adds the GPU time of each pass, `--split` where the last frame's triangles went (by mesh, level, distance and size on screen, and how many won no pixel), `--without occlusion`, `instances`, `clusters`, `frustum` or `cones` switches that part of culling off, and `--error PIXELS` draws clusters at that much error instead of one pixel. |
| `zig build run -- --frame out.ppm` | Draws one frame offscreen, read back from the GPU, and writes it as a PPM image. `--view N` picks a bench view (`--view 9,12` draws both from one start, as `out9.ppm` and `out12.ppm`), `--look X,Y,Z,X,Y,Z` an eye and a target, `--time HOURS` the time of day, `--size WIDTHxHEIGHT` the size. |
| `zig build web` | Builds the browser version into `zig-out/web`; serve that folder over HTTP. Add `?smoke` to the URL for the self-test. |
| `zig build -Dtarget=x86_64-windows-gnu` | Cross-compiles. `x86_64-linux-gnu` works the same way. |
| `zig build run -Dgpu=vulkan` | Forces Vulkan on macOS, which needs [MoltenVK](../../README.md#build). |
| `zig build run -Dloose-shaders=true` | For work on the shaders: the game reads them from `shaders/` beside the executable, so a build after editing one takes seconds, compiling only the shaders that use the edited file. |
| `zig build run -Dassets=<folder>` | Bakes models downloaded to a folder on your machine in place of the stand-in meshes (below). |

The trees and shrubs are [plants from code](../../docs/plants.md), grown at build time by the files in `plants/`, a closed wood's with their crowns high up and in three greens; the fern and the rock, which also stands in for the stump, are those of [examples/plants](../plants/README.md). The default build needs no downloaded models. `-Dassets` replaces them with models you download yourself. The folder must hold [Poly Haven](https://polyhaven.com)'s 2k glTF downloads as `polyhaven/models/<name>/<name>_2k.gltf` for `fir_tree_01`, `shrub_02` and `rock_moss_set_02` (with the separate alpha PNGs of the first two in their `textures/` folders), and the 2k PNG texture set `bark_brown_02` in `polyhaven/textures/`, which goes on the broadleaf's bark. Where the folder also holds better ones, they are used instead, and the build output says which each kind comes from: `converted/broadleaf.glb`, `converted/conifer.glb` and `converted/shrub.glb` for the trees, and Megascans' Mossy Forest Boulder (its high glTF download unpacked as `fab/mossy_forest_boulder_wfstcdnaw_gltf_high/`) for the rock, with its 4096 textures. The ground's five layers are stand-ins `tools/ground.zig` generates; with `-Dassets` they are Megascans surfaces, each its 4K JPEG download unpacked as `fab/<name>_4k/`: Rocky Forest Floor (`rocky_forest_floor_vl0gbbwo`) under the trees, Forest Floor (`forest_floor_sfjmafua`) in the open, Mossy Forest Floor (`mossy_forest_floor_vfylbge`) where it is wet, River Bank Rocks (`river_bank_rocks_tcnjehgs`) on crags and steep rocky ground, and Pebble Ground (`pebble_ground_uk1medslw`) along the stream, baked at 2048; a layer whose surface the folder lacks stays the stand-in. The browser build embeds every mesh in `game.wasm`, so build it without `-Dassets`.

The converted trees come from Fab's Megaplants USD downloads, by `tools/convert_trees.sh <folder>`, which needs [Blender](https://www.blender.org) and `usdcat` and is only for preparing these files; the build never runs it. It takes the English Oak (`fab/tree_english_oak_forest_01_usd/`) as the broadleaf and the Common Hazel (`fab/tree_common_hazel_01_usd/`) as the shrub, each brought within a triangle budget the renderer's pair lists hold, and dresses them with the Megascans texture sets it finds under `fab/`: bark in a folder named like `*oak_bark*` or `*beech_bark*`, leaves in `*oak_leaves*` or `*hazel_leaves*`, else Poly Haven's `bark_brown_02` and the leaves of `tree_small_02`. Run it again after adding sets. `tools/convert_tree.py` does one tree and says what each reduction removes.

The desktop renderer runs on Metal and Vulkan. The WebGPU sample uses a smaller 2048 m world. Testing Vulkan through MoltenVK on a Mac does not establish performance on native Vulkan hardware.

## Explore the forest

The desktop sample uses the same seed and camera views for each quality setting. In a window, hold the right mouse button to look around, move with WASD and use Shift to move faster. F switches between walking on terrain and free flight. Q and E change height in flight. From `examples/forest` run

```sh
zig build run -Doptimize=ReleaseFast -- --weather partly --quality balanced
zig build run -Doptimize=ReleaseFast -- --bench --size 1920x1080 --weather partly --quality fast
```

| Setting | Internal scale per axis | Cluster error in pixels | Grass range | Terrain range | Regional canopy starts |
|---|---:|---:|---:|---:|---:|
| auto | 1 up to 4 million pixels, then 2/3 | 1 | 100% | 100% | 1000 m |
| native | 1 | 1 | 100% | 100% | 1000 m |
| high (laptop) | 2/3 | 1.5 | 115% | 82% | 750 m |
| balanced | 0.85 | 1.15 | 90% | 82% | 850 m |
| fast | 2/3 | 2 | 75% | 62% | 680 m |

High targets laptop play at 1920×1080 output. It uses 1280×720 internal rendering with temporal reconstruction, longer grass range and the reference scene's detailed shadows. It moves to voxel trees at 50 projected pixels and allows voxels up to three pixels wide where the available levels permit it. Balanced favours higher internal resolution. The default reference scene remains available for full-detail comparisons.

The canopy distances above are for the desktop forest. To compare transitions use `--handover METRES` between zero (exclusive) and the original handover distance. The renderer still streams the original radius, so changing this value does not require a new world.

Call `app.setQuality(.balanced)` after `drawWorld` to use a preset in a game. Changing it resets temporal history. Explicit `--scale` and `--error` override the preset. Turning off temporal filtering with `--without taa` uses the full output size.

Use `--weather clear|partly|overcast|foggy_morning|after_rain` and optionally `--wind` with a speed in metres per second from 0 to 20. Grass and leaf motion share the weather clock. The benchmark uses a fixed step. Supply `--move DX,DY,DZ,TURN` for translation in metres and yaw in radians per frame, for both frame sequences and benchmarks.

With `-Dassets` the sample uses Poly Haven's fern_02 and the Mossy Tree Stump scan if present. Otherwise it uses the generated shrub and rock geometry. The meadow's `density_flowers` map controls flowering grass tips and the color of distant patches. All downloaded and converted files stay outside the repository.

## Optional summer forest

The original converted assets still work. If the English oak B and European beech B USD models, bark textures and leaf atlases are available in the folders named by the script, run the following from `examples/forest` on macOS. The converter uses Blender and usdcat. It writes separate assets under `converted/summer`. Repeating the command replaces those summer files.

```sh
tools/convert_summer.sh "$HOME/3D Assets"
zig build -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
zig-out/bin/forest --time 11 --weather partly --quality fast --size 1920x1080
```

The sample selects the summer oak if present and mixes in beech where a beech scan is available. The beech uses hazel leaves when a beech atlas is unavailable. For the scanned meshes the bake allows more projected error on wood than foliage. Small ferns, stumps and rocks stop drawing below their minimum apparent diameter. The canopy bake uses the same species assignments as the streamed forest.

## Summer reference environment

The optional desktop scene covers a kilometre square centered on (−2950, −2500) metres in its own world of 530,000 trees, fewer and wider than the default million. Its 500 m core contains meadow, woodland terrace, path and stream bend. The surrounding ridges use slope-directed erosion, rock shelves and downslope debris. The world continues beyond the study area. Keep the default world size and seed and omit `-Dtrees`. The browser retains the smaller procedural world. Build the desktop scene from `examples/forest` with local scans.

```sh
# Run these conversions only once or when the source art changes.
tools/convert_summer.sh "$HOME/3D Assets" --reference
tools/convert_reference.sh "$HOME/3D Assets"
zig build run -Dreference=true -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

Press 1 through 9 for the meadow, woodland, stream, pasture oak, valley path, woodland clearing, open pasture, cliff approach and high ridge. The reference scene opens on foot. Hold the right mouse button to look, use WASD to move, Shift to run and the left and right arrows for time of day. F switches between walking and flying. In flight use Q/E to descend or climb. Ground stops 1–4 and 6–7 start on foot. Elevated stops 5, 8 and 9 start in flight. Walking follows the terrain triangles at a 1.7 m eye height. You can pass through props and enter water. The matching capture indices are 0 through 8. Press 0 for the overlook, a meadow above a wooded valley with a long cliff behind it, and minus for the flowering bank, a steep slope with young trees and a gravel gully. Capture indices 9 through 14 look around from the overlook and 15 through 18 from the bank. For the sunset ridge, use `--view 8 --time 18.8`. For example, run `zig-out/bin/forest --frame slope.ppm --view 3 --size 1920x1080`. The default reference scene renders at full size with 0.74 pixels of cluster error, a longer grass range and a 28-pixel voxel switch. The near-field indirect light samples every second render pixel on each axis by default, every third on Balanced and High and every fourth on Fast. High uses four cones per side for nearby bounce. Fast uses two.

For laptop play after conversion, run this from `examples/forest`.

```sh
zig build run -Dreference=true -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets" -- --quality high --size 1920x1080
```

The reference conversions write oak, beech, birch, pasture oak, field beech and optional black alder and common hazel under `converted/foliage`. Older `converted/reference` trees and `converted/shrub.glb` remain fallbacks. The same script then grows four full-crowned trees with `tools/grow_tree.py` (a dense dome, a round bush, a layered crown and an open one: `dome_tree`, `bush_tree`, `layered_tree` and `airy_tree`), whose leaves are sprigs laid out from the birch or hazel atlas. The converter fits cupped surfaces to the original leaf axes, preserves the scan’s opacity and scales each leaf around its stem. It retains more lower trunk geometry and uses 2K leaf maps. Keep the same original summer scans and add the English Oak C, Silver Birch A and European Beech A USD files (and Black Alder A, for which the field beech otherwise stands in) named in `tools/convert_reference.sh`, the high glTF sets for Mossy Tree Log (rdkeg) and Mossy Rock Formation (plfhy), Stones and Pebbles Pack (ukhkbediw), and the 2K Poly Haven models below. Unpack the pebble glTF into `fab/stones_and_pebbles_pack_ukhkbediw_gltf_high/`, keeping its buffer and texture paths intact. If present, the fern and Mossy Tree Stump (qdyf7) replace stand-ins. Optional texture folders under `fab/` are `silver_birch_bark`, `birch_leaves` and `beech_leaves`. Supply PNG or JPEG maps, including opacity for leaves. The defaults use beech bark and hazel leaves. The low plants under `converted/undergrowth` come from no scan: the same script grows them with `tools/grow_undergrowth.py`.

```sh
dl3d fetch polyhaven:fern_02 polyhaven:celandine_01 polyhaven:nettle_plant --res 2k
dl3d fetch polyhaven:dry_branches_medium_01 polyhaven:root_cluster_02 polyhaven:rock_face_02 --res 2k
dl3d fetch polyhaven:bark_debris_01 polyhaven:tree_stump_01 polyhaven:dead_tree_trunk_02 polyhaven:coastal_cliff_04 polyhaven:shrub_sorrel_01 polyhaven:rock_moss_set_02 --res 2k --format gltf
dl3d fetch polyhaven:forest_leaves_03 polyhaven:leafy_grass --res 2k --format jpg
```

The two conversion commands above recalibrate opaque leaf texels in linear light before baking. Rerun them for an older reference conversion. The reference scene starts at 09:21 solar time. Optional Poly Haven 2K glTF folders for `dandelion_01` and `shrub_02` with their separate alpha maps add meadow and woodland-edge plants. Use the same view and time to compare the nearby bounce with the voxel estimate alone.

```sh
zig-out/bin/forest --frame woodland.ppm --size 1920x1080 --view 1
zig-out/bin/forest --frame voxel-only.ppm --size 1920x1080 --view 1 --without screen-bounce
zig-out/bin/forest --frame gravel.ppm --size 1920x1080 --look "-2862,127.79,-2432.25,-2860,127.10,-2431.90"
```

The sample checks manually installed files first, then `dl3d/sources/<provider>/<id>/files` under the asset root for matching Poly Haven and Fab files. Use the listed folder names as Fab IDs for optional textures. Keep acquired art, manifests and generated binaries outside Git. The sample bakes its own node selections and budgets. To bake independent assets from another project, run `zig build bakers` at the engine root, then point `dl3d bake` at the resulting `zig-out/bin` with `--bin`.

The desktop sample makes its own sound: wind, leaves, water, footsteps, birds and, from dusk, crickets, frogs and an owl. M mutes it and the up and down arrows set the volume. Add `--sound` to `--frame FILE.ppm --sequence N` to write what the sequence sounds like to `FILE.wav`. See [Audio](../../docs/audio.md).

## Temporal rendering

Bagel TAA is the default. Use `app.setUpscaler(.metalfx)` at initialization or pass `--upscaler metalfx` on Metal. The other desktop choices are `taa`, `fsr` and `dlss`. The native methods consume linear HDR color, reversed depth and RG16F motion before display mapping. No frame generation or dedicated ray tracing is required. An unavailable provider falls back to TAA with a warning. The comparison tool rejects fallback runs.

For matched moving tests in the desktop reference build, from `examples/forest`:

```sh
zig-out/bin/forest --upscaler taa --quality high --size 1920x1080 --bench --move 0.014,0,-0.012,0.0012
zig-out/bin/forest --upscaler metalfx --quality high --size 1920x1080 --bench --move 0.014,0,-0.012,0.0012
zig-out/bin/forest --upscaler metalfx --quality high --size 1920x1080 --view 1 --frame wood.ppm --move 0.022,0,-0.018,0.0019 --sequence 180 --stop 126
```

`--stop` holds the camera at the specified zero-based frame while wind and lighting continue. For a recording driven by live game controls, use this from `examples/forest` after building the reference scene.

```sh
zig-out/bin/forest --view 0 --frame walk.ppm --size 2560x1440 --scale 1 --sequence 240 --hold w --stop 209
```

The game receives the held key until frame 209, then releases it. Use `--hold` with `--frame` and a positive `--sequence`. It uses the sample camera and cannot be combined with a custom `--look` or nonzero `--move`. The 16 samples of `--reference` share a simulation instant. The output frames run at 60 simulation steps per second regardless of capture speed.

For extra laptop headroom use `--scale 0.60`. Capture streams use uncompressed PPM, about 1.12 GB for 180 frames at 1080p.

### Optional Vulkan SDKs

SDKs stay outside the repository. The default build requires neither vendor SDK. Use absolute paths to the SDK roots.

- On Windows, `-Dgpu=vulkan -Dfsr-sdk=<FidelityFX-SDK>` expects the FSR SDK 2.4 headers under `Kits/FidelityFX`. Put the Vulkan loader `amd_fidelityfx_loader_vk.dll` and the matching upscaler runtime from the SDK next to the executable.
- On x86-64 Linux, `-Dgpu=vulkan -Ddlss-sdk=<DLSS>` uses NGX and the SDK's `lib/Linux_x86_64/libnvsdk_ngx.a`. Supply `-Ddlss-cxx=<absolute-path-to-libstdc++.so.6>` if the target library is outside the default Debian location. Install the corresponding DLSS runtime beside the executable.
- On Windows the NVIDIA static library needs an MSVC toolchain and its runtime libraries. Use `-Dtarget=x86_64-windows-msvc` with `-Ddlss-sdk=<DLSS>` and the matching `nvngx_dlss.dll`. The Windows GNU cross-link is unsupported for NGX. The sample's project GUID lives in `src/gpu/vulkan/temporal.cpp`; give a separate game its own identifier.

FSR and DLSS still need vendor-hardware playback and performance validation. See [the rendering notes](../../docs/forest-rendering.md) for measured results and limitations.

## Reproduce measurements

Build the sample in ReleaseFast mode and pass its executable to `tools/compare.py` with a new output directory. The tool uses the Python standard library. It runs serially and writes the raw logs, a CSV with GPU and frame times plus geometry counts, and optional sequences for the meadow, wildflower slope, woodland, stream bank and ridge.

```sh
zig build -Doptimize=ReleaseFast
python3 tools/compare.py zig-out/bin/forest .zig-cache/forest-baseline --runs 3 --frames 12
python3 tools/compare.py zig-out/bin/forest .zig-cache/forest-fast --quality fast --sizes 1920x1080
```

Measurements report the output and internal size, average wall and GPU time, and percentiles of CPU-side frame intervals. Metal and Vulkan can have two frames in flight. Compare each view independently. Check the draw counts, streaming range and indirect lighting list before trusting timing results. The demo routes assume the default 8192 m desktop world and seed 1.

With the reference assets built, check woodland motion from `examples/forest` using a fresh output directory.

```sh
python3 tools/compare.py zig-out/bin/forest .zig-cache/woodland-pan --motion-test
```

The test captures two 60-frame pans at High, 960 × 540, with wind at 0 and 2.6 m/s. It tracks scene points under pure rotation, counts changes of at least 12 display luma levels and flags a rate above 0.9%. Real vegetation movement and resampling also count. Review the frames when a change affects density or exposure.

A second pair of 81-frame captures compares a 1.25 m strafe that stops at frame 40 with a fixed camera at the destination. Both use the same wind and clock. The test writes `stop.csv` with luma differences and the ratio of mean horizontal gradients. After 40 stopped frames at most 1% of samples may still differ by 12 levels, with the edge ratio between 0.9 and 1.1. Allow about 440 MB for all four sequences. Use a fresh output folder per run.

For density experiments use `zig build world -Dworld-size=1024 -Dtrees=28000`. Both options also affect the desktop game build. The generator enforces spacing and reports `NotEnoughRoomForTrees` if the requested count cannot fit. The browser world retains its normal size and tree count.
