# Bagel build plan

Bagel is a game engine: a library plus build tooling that separate game projects depend on. The first project, `examples/forest`, is a dense forest rendered with four techniques: clustered LOD near the camera, voxels far away, instance-free regional proxies at the horizon, and hybrid screen-space plus voxel GI with no hardware ray tracing.

## Decided

| Area | Decision |
|---|---|
| Shape | An engine library that game projects pull in as a dependency. No editor UI; everything is driven from code. |
| Language | Zig. Hand-tuned per-CPU code only for loops that have been measured, always behind a portable fallback. |
| GPU | Three separate backends: Vulkan (Linux, Windows), Metal (macOS), WebGPU (browser, wasm build). One is picked at compile time from the build target. |
| Shaders | One Slang source, compiled at build time to SPIR-V, Metal shading language and WGSL. |
| Windows and input | SDL3 on desktop; our own canvas glue in the browser. |
| Calling Metal from Zig | Objective-C message sends from Zig, no Objective-C source files. |
| Mesh processing | meshoptimizer v1.3, unmodified, compiled by `zig build` into the bake tool only. It never ships in a game. |
| Art assets | Real models and textures (trees, grass, flowers, rocks, stream beds) come from Fab (formerly Quixel Megascans), Poliigon and Poly Haven. They are downloaded to a folder outside the repo and are never committed or uploaded: the scene that uses them is local to the machine that has them. The repo keeps generated stand-ins so the sample builds for anyone. |

## Rules

- **Engine features are general.** Culling, clustered LOD, voxels, proxies and GI are open interfaces that work on any mesh and any scene. The forest is only the test case. Anything specific to trees or terrain content lives in `examples/forest`, not in `src/`.
- **Desktop first; the browser runs what it can.** Metal and Vulkan get the fastest and best-looking path available, including features WebGPU lacks (mesh shaders, 64-bit atomics, multi-draw indirect, compressed formats the browser does not offer). The browser build runs the subset WebGPU supports and may look plainer or draw less. Through milestone 3 every feature happens to run on all three; from milestone 5 on, a feature may be desktop-only when that makes the desktop better, and its plan says what the browser does instead.
- **Only `src/gpu/` touches a graphics API.** Everything above it is written once.
- **Order of authority for a design choice.** First what the forest engine this project is modelled on is known to do. Then shipped engines and well-cited published work, recent work included. Then our own invention.
- **Classical first.** Every feature is built and measured with conventional techniques before a learned (neural) version is considered. Learned techniques are listed under "Learned techniques, for later".
- **Few dependencies, and only core ones.** The engine is written by hand on the Zig standard library. A third-party library needs a reason that hand-written code cannot meet, and stays behind one small file so it can be replaced. Today that is SDL3 for windows and input, and two build-time tools that are not part of the game: the Slang compiler, and meshoptimizer inside the bake tool (from milestone 3).
- **Folders appear when their milestone lands.** No empty placeholders.

## How a game uses the engine

A project is its own folder or repo:

```
my-game/
├── build.zig        calls bagel.addGame
├── build.zig.zon    lists bagel as a dependency
├── src/game.zig     declares init and update
├── shaders/         the game's own Slang shaders, if any
└── assets/          source models and data, baked at build time
```

The engine owns the main loop and the entry points, so the same game code runs on desktop and in the browser. `addGame` gives the project `zig build run`, cross-compiling with `-Dtarget`, and `zig build web`. Shader compilation and asset baking will hang off the same call.

## Engine repo layout

```
bagel/
├── build.zig          exports addGame() to projects
├── build.zig.zon      third-party packages
├── src/               the engine library, Zig module "bagel"
│   ├── bagel.zig      the public API a game imports
│   ├── entry/         engine-owned entry points: desktop main, browser exports
│   ├── gpu.zig        picks one backend at compile time
│   ├── gpu/           metal/, vulkan/, webgpu/
│   ├── platform/      window, input, timing
│   ├── render/        culling, clustered LOD, voxels, proxies, GI
│   ├── world/         regions, streaming, terrain, placement, weather
│   ├── asset/         baked file formats and loaders
│   └── math/
├── shaders/           the engine's built-in Slang shaders
├── tools/bake/        asset baker, run by a project's build
├── web/               HTML shell and JavaScript bridge, copied into each web build
├── examples/forest/    the first project
└── docs/
```

## Milestones

Each one ends with something that runs in `examples/forest`.

| # | Milestone | Done when |
|---|---|---|
| 0 | Window and a triangle (done) | The forest sample draws a triangle through the engine on Metal, then Vulkan, then in a browser. Vulkan has only run through MoltenVK so far; the Linux and Windows builds compile and link but have not been run. |
| 1 | Slang in the build (done) | The build compiles one `.slang` file into all three formats and the triangle uses it. slangc has only run on macOS on Apple Silicon; the packages for other build machines are pinned but have not been run. |
| 2 | GPU-driven core (done) | A compute pass culls one million instanced boxes against the view and draws the survivors with indirect draws, on all three backends. Vulkan has only run through MoltenVK; no Linux or Windows machine and no discrete GPU has run it. |
| 3 | Clustered LOD (done) | The bake tool turns any high-polygon mesh into a cluster hierarchy. At run time the triangle count follows the mesh's size on screen. Tested with a generated tree on all three backends. Popping has been judged on still frames only, not yet with a moving camera. |
| 4 | Occlusion culling (done; the frame targets are not met, see its results) | Instances and clusters hidden behind nearer geometry are skipped, using a depth pyramid. Drawn triangles in a ground-level forest view drop, and the image is unchanged. |
| 5 | Materials and shading (done; anti-aliasing softens in motion, see part 3's results) | Textures, several materials per mesh and alpha-tested leaves, with light passing through leaves. The baked format gains texture coordinates and a material per cluster. The shading path is chosen here: a visibility buffer or forward shading. Sun, a sky with atmospheric scattering, haze over distance, anti-aliasing and tone mapping read from one environment state. Tested with a textured tree. |
| 6 | Large worlds (done) | Terrain plus placement data for one million instances, loaded and released by region as the camera moves. Tested with a forest. |
| 7 | Voxel far field (drawn on all three backends; the fix round's results say what is still off) | Distant meshes switch to a voxel form generated by the bake tool. |
| 8 | Regional proxies (canopy built; cost met, skyline at its bound) | The farthest regions draw as one aggregate each and keep no per-instance data in memory. |
| 9 | Shadows (built; two checks open, see its results) | Sun shadows from every representation, plus screen-space shadows for detail too small for a shadow map. |
| 10 | Hybrid GI (built as voxel cones alone; see its results) | Screen-space GI near the camera, voxel GI beyond it, blended. |
| 11 | Grass and ground clutter (see integrated results) | Dense ground cover generated on the GPU from the terrain's density maps, with no stored instances. |
| 12 | Weather and foliage wind (built: fog, clouds, wetness and wind; see integrated results) | Fog, drawn clouds that shade the ground, and wetness, driven from the environment state, so lighting and tone mapping follow the weather. |
| 13 | Water (built; see its results) | A stream with a rock bed runs through the terrain: a water surface that reflects and refracts from the screen, and wet banks. |

### What the target scene needs

The target is a sunlit meadow of dense grass and flowers, single trees with shadows, a stream, forested hills fading into haze, and a sky with clouds. Each part of that picture belongs to a milestone:

| In the picture | Milestone |
|---|---|
| Trees and rocks with full detail up close | 3 |
| Leaf and bark textures, light through leaves, sun and sky, haze over distance, anti-aliasing, tone mapping | 5 |
| Rolling terrain | 6 |
| Forested hills in the distance | 7 and 8 |
| Shadows under trees and across the grass | 9 |
| Soft light inside the canopy | 10 |
| Dense grass and flowers | 11 |
| Clouds and their shadows | 12 |
| The stream | 13 |

The models and textures themselves are art assets; see "Art assets" under Decided. Until milestone 5 the sample draws a generated tree with one flat colour for wood and one for leaves, which tests the geometry path and is not meant to look real.

Milestones 0 to 2 are the engine's foundation. Milestones 3, 7 and 8 each add one representation, nearest first. The order from 4 on can change; each milestone gets its own plan and trial run before it starts.

## Build loop

From milestone 4 on, the milestones are worked in a loop without waiting for a go-ahead between them.

### One pass of the loop

1. **Plan and trial.** Write the milestone's plan section (design table, numbered checks, out of scope) and prove the risky part in a scratch folder outside the repo, on Metal first because desktop is the target that sets the design. This runs while the previous milestone is still being built, since it touches no repo file.
2. **First writer.** One writer adds whatever the GPU interface needs, implements it on Metal, builds the engine feature and its self-test check on Metal.
3. **Parallel writers**, at most three, each owning files nobody else touches:
   - the Vulkan port (`src/gpu/vulkan/`);
   - the WebGPU port (`src/gpu/webgpu/`, `web/`);
   - tools and sample (`tools/`, `examples/`).
   `build.zig` and `build.zig.zon` have exactly one owner at a time. Every writer builds into its own output folder.
4. **Integration.** Rerun every check on Metal, Vulkan and WebGPU, read frames back from the engine and look at them, record the numbers in this file.
5. **Commit and push** to `main`, one commit per milestone, plus a checkpoint commit when a milestone lands in parts.

A milestone is done only when its checks pass on Metal and Vulkan, the browser passes the checks for the subset it runs, and the old checks still pass. Work the checks cannot judge (does it look right) is judged from frames read back through the engine.

### What stops the loop

- A download, a sign-in or a purchase.
- A new third-party dependency.
- A milestone whose checks still fail after two attempts at a fix, or a finding that changes the plan for later milestones.

### Decisions

Answered on 14 December 2026. The loop is running.

| # | Decision | Answer |
|---|---|---|
| D1 | Order of the remaining milestones | Materials (5), terrain (6), then 4, 7, 8, 9, 10, 11, 12, 13: everything later depends on materials and terrain, and the far field is the largest technical risk, so it comes before the cosmetic milestones. |
| D2 | Who makes technical choices inside a milestone (visibility buffer or forward shading, anti-aliasing method, data layouts) | The trial run decides by measurement, and the choice and its numbers are recorded here. |
| D3 | How finished milestones are reviewed | Frames are sent at each milestone and the loop continues; a review can reopen a milestone. |
| D4 | What the browser build must run | Whatever subset it can. The desktop build is never held back to what the browser supports; see "Desktop first" under Rules. The scene made of downloaded assets is desktop-only. |
| D5 | Performance target | On the development Mac (M1 Pro, 16 GB, 3024x1964 display at 120 Hz): the full scene at 60 frames a second at the display's native 3024x1964, and at 120 to 140 at 1920x1080. That is 16.7 ms a frame at native resolution and about 7 to 8 ms at 1080p. A discrete-GPU target is set when such a machine is available. |
| D6 | Which downloaded assets, and whether any are bought | Start with Poly Haven only, which needs no account. One list with sources and sizes is approved before anything is downloaded. Fab and Poliigon follow in one sitting, free items only unless a purchase is approved. This stops the loop. |
| D7 | Asset formats the bake tool reads | glTF 2.0, with a hand-written reader. Assets offered only as FBX are skipped. |
| D8 | Image decoding and what assets are converted to | A hand-written PNG decoder reads sources; anything else is converted once on the build machine. The bake converts every asset to whatever form runs fastest: compressed textures with mip chains, quantised and packed geometry. Baked files are the only thing the engine loads. |
| D9 | Where terrain and placement come from | Generated in code from noise and erosion, behind an interface that also accepts height and density maps from an external tool or real elevation data. |
| D10 | World size | 8 km by 8 km of terrain with one million trees, drawn to the horizon. |
| D11 | Time of day | The sun moves; nothing in lighting is precomputed. |
| D12 | Running on Linux and Windows | A GitHub Actions workflow builds and runs the CPU tests on Linux, Windows and macOS. Vulkan on real AMD or NVIDIA drivers stays unverified until a machine is available. |
| D13 | Where the loop ends | After milestone 13. Cloth, physics, audio, characters and a scene API are planned afterwards. |
| D14 | Branching | Commits go straight to `main`. |

Gaps the loop fills without a decision: a free-fly camera with keyboard and mouse input (milestone 5, needed to judge anything by eye), wind on trees and grass (milestones 11 and 12), and texture compression (measured in milestone 5; uncompressed textures at reduced size until then).

## Milestone 1 plan: Slang in the build

Done when: every backend's triangle shader comes from `shaders/triangle.slang`, no backend contains hand-written shader text, and the three smoke checks still read centre pixel 127, 64, 64.

### Design

| Topic | Choice |
|---|---|
| Where shaders live | `shaders/*.slang` in the engine. A project's own `shaders/` folder is wired in at milestone 2, when a game first has an API to use one. |
| When they compile | At build time, by `slangc` running on the build machine. Its output does not depend on the target CPU, so cross-compiling keeps working. |
| What each build compiles | Only the format its backend needs: SPIR-V for Vulkan, Metal shading language for Metal, WGSL for WebGPU. |
| How a backend gets it | The build embeds the output into the engine module under one name per shader. Every backend reads `@embedFile("shaders/triangle")` and gets its own format. |
| Entry point names | `vs_main` and `fs_main` in every format. |
| Metal | Still compiles shader text when the app starts. Precompiling to a Metal library needs full Xcode, so it waits until start-up time is measured. |
| Platform differences | Handled in the backend, not the shader. Example: Vulkan's flipped Y is fixed with the viewport. |
| Shader errors | A Slang compile error fails `zig build` with slangc's message. |

### Getting slangc

The build downloads the official Slang release for the build machine, pinned by version and hash in `build.zig.zon`, the first time shaders are compiled. A game project needs no manual install. The download is about 60 to 85 MB per platform, once. (Homebrew has no Slang formula.)

### Steps

1. Trial run outside the repo: get slangc and compile a triangle to all three formats. Done; see the results below.
2. Add a shader step to `addGame` in `build.zig` that runs slangc for the active backend and embeds the result.
3. Switch the Metal, WebGPU and Vulkan backends to the embedded output and delete their hand-written shaders.
4. Check: the three smoke checks pass, a search finds no shader source in `src/gpu/`, and a deliberately broken shader fails the build with a readable error.

### Left for later

- Per-backend shader variants, needed once Vulkan or Metal gets a faster path.
- Game-project shaders, needed once the engine has materials.

### Trial run results (Slang v2026.24, macOS on Apple Silicon)

Step 1 is done. A triangle shader was compiled outside the repo with a slangc fetched by `zig fetch`:

- `zig fetch` keeps slangc executable, and it runs with no security prompt.
- Each format comes out as one file holding both entry points, named `vs_main` and `fs_main` in all three, SPIR-V included.
- Apple's Metal compiler accepts the generated Metal text, and the browser's WebGPU accepts the generated WGSL and builds a pipeline from it with no messages.
- The SPIR-V passes `spirv-val`, with two things the Vulkan backend must match:
  - Slang emits SPIR-V 1.5 by default, which needs Vulkan 1.2. Passing `-profile spirv_1_3` makes it valid for Vulkan 1.1.
  - Using `SV_VertexID` adds the DrawParameters capability, so the device must enable the `shaderDrawParameters` feature.

Steps 2 to 4 are done as well. A build from `examples/forest` with an empty package cache fetched only the Slang package for this machine, and a deliberately broken shader failed the build with slangc's own message.

Still unverified: running slangc on Linux and Windows build machines, including whether the Linux binary finds its bundled libraries.

## Milestone 2 plan: GPU-driven core

Done when: the forest sample hands the engine one box mesh and one million instances, a compute pass culls them against the camera, and the survivors are drawn with one indirect draw, on Metal, Vulkan and WebGPU, with the checks below passing.

### What a game writes

```zig
pub fn init(app: *bagel.App) !void {
    const box = try app.addMesh(bagel.shapes.box);   // or any bagel.Mesh: vertices and indices
    try app.addInstances(box, instances);             // position, scale, rotation each
}

pub fn update(app: *bagel.App, dt: f32) !void {
    app.camera.position = .{ 0, 40, -120 };
    app.camera.target = .{ 0, 0, 0 };
}
```

The engine works out each mesh's bounding sphere from its vertices.

The game never sees passes, buffers or culling. **Instances are the open interface**: a mesh plus a list of transforms. Culling works on any mesh's bounds, and later milestones (clusters, voxels, proxies) become other ways the renderer draws the same instance list.

### Design

| Topic | Choice |
|---|---|
| Layers | `src/gpu/` is a thin, backend-specific GPU interface. `src/render/` is written once on top of it and owns culling and drawing. `src/math/` holds vectors, matrices and frustum planes. |
| GPU interface shape | Modelled on WebGPU's objects: buffer, texture, shader, render pipeline, compute pipeline, bind group, and a frame with compute and render passes. WebGPU maps onto it directly; Metal and Vulkan implement the same names. A compile-time check in `gpu.zig` fails the build if a backend is missing one. |
| Culling | One compute pass per mesh: test each instance's bounding sphere against six frustum planes, append survivors to a visible list with an atomic counter. |
| Drawing | The atomic counter is the instance-count field of the indirect draw arguments, so the count never comes back to the CPU. One indexed indirect draw per mesh. |
| Instance format | 32 bytes: position, uniform scale, rotation quaternion. One million instances is 32 MB. |
| Bindings | By declaration order in the Slang file, the same index on all three backends. No reflection step. |
| Shared structs | Declared once in Slang and mirrored as Zig `extern struct`. A test compares the Zig offsets with Slang's reflection output. |
| Depth | 32-bit float, reversed (near is 1, far is 0), no far plane. Chosen now because 15 km scenes need it and changing later touches everything. |
| World conventions | Right-handed, Y up, metres. |
| Camera in the sample | Moves on a scripted path. No input API in this milestone. |

### Checks

1. Count: for three fixed cameras, the GPU's visible count matches a CPU reference of the same test, within 0.1 percent.
2. Image: for the same camera, a frame with culling on is pixel-identical to a frame with culling off.
3. Speed: `--bench` prints average frame time and visible count over 300 frames at 1280x720. Numbers are recorded here for Metal, Vulkan through MoltenVK, and the browser. Target, to be confirmed by measurement: 60 frames per second on this Mac with Metal.
4. The smoke check still exits 0 on all three.

### Work split

1. Contract, one writer: the GPU interface and its compile-time check, `src/math/`, the two Slang shaders, the shared structs, the CPU reference culling with its tests, the culling and drawing core in `src/render/`, and a self-test that runs the count and image checks. The same writer ports Metal to the interface, so the contract is proven by a real backend before anyone else builds on it.
2. Three writers in parallel on separate files: Vulkan and WebGPU each implement the interface and must pass the self-test; the third adds the public API, the sample scene and `--bench` on Metal.
3. One writer: integrate, run the checks on all three backends, record the numbers.

Readbacks in the interface are asynchronous (request, then poll on a later frame), because a browser cannot block waiting for the GPU.

### Results (macOS on Apple Silicon, 14 December 2026)

Checks 1, 2 and 4 pass on all three backends. `--smoke` runs them as a self-test over one million boxes and three cameras:

| Backend | GPU count vs CPU reference | Culling on vs off |
|---|---|---|
| Metal, 1280x720 | equal for all three cameras | 0 pixels differ |
| Vulkan through MoltenVK, 1280x720 | equal, and the same counts as Metal | 0 pixels differ |
| WebGPU in Chrome, 640x480 | equal for all three cameras | 0 pixels differ |

Check 3, the sample scene (one million boxes, about 230,000 visible), release build:

| Backend | Frame time | How measured |
|---|---|---|
| Metal | 8.4 to 9.4 ms | `--bench`, 300 frames |
| Vulkan through MoltenVK | 9.1 to 9.6 ms | `--bench`, 300 frames |
| WebGPU in Chrome | 8.3 ms median | 240 animation frames, debug wasm |

All three sit at this Mac's 120 Hz display rate, so the 60 frames per second target is met, but these numbers are the display's and not the engine's cost. One measurement with Metal's own GPU timer, outside the repo, gave about 4.7 ms of GPU time per frame. A real cost figure needs a GPU timer in the interface.

Known limits, each marked `shortcut:` in the code:

- One frame in flight on Metal and Vulkan, and `writeBuffer` waits for the GPU.
- Vulkan keeps every buffer in CPU-visible memory, which is slow on discrete GPUs.
- The window and canvas size are fixed; no swapchain is rebuilt.
- The Vulkan validation layer's synchronisation check does not notice a missing barrier between the culling pass and the draw. The self-test does.

### Out of scope

Occlusion culling, LOD, materials and textures, game-owned shaders, input, window resizing, lighting beyond one fixed directional term, and batching many meshes into one draw (that arrives with clusters in milestone 3).

### Trial run results (Slang v2026.24)

A culling shader and an instanced mesh shader were written in Slang and compiled outside the repo:

- Both compile to all three formats. Apple's Metal compiler and `spirv-val` accept them.
- In the browser, the generated WGSL culled one million instances against a plane that keeps exactly half; the draw arguments read back as 500,000 instances, with no validation messages.
- Buffer binding indices come out identical on all three formats, in declaration order.
- The atomic counter maps to each format's native atomic add.
- Struct field offsets from Slang's reflection output agree between Metal and WGSL for these structs.

Rules this produced:

- A shader cannot ask a buffer for its length (not available on Metal). Counts are passed in a uniform.
- Always pass `-fvk-use-entrypoint-name`; without it a file with one entry point is renamed to `main` in SPIR-V only.
- The browser allows 128 MB per storage buffer binding, so about four million instances per buffer. Larger scenes split by region, which milestone 6 does anyway.

Settled since: matrices are column-major on both sides (the image check fails on the transposed order), and compute plus indirect draws work through MoltenVK.

## Milestone 3 plan: clustered LOD

Done when: the bake tool turns a high-polygon mesh into a cluster hierarchy, a game adds the baked mesh with one call and places instances of it exactly as in milestone 2, and the number of triangles drawn follows each instance's size on screen, on Metal, Vulkan and WebGPU, with the checks below passing.

### What a game writes (sketch, not final names)

```zig
// build.zig: bake at build time, on the build machine
const game = bagel.addGame(b, .{
    .name = "forest",
    .root = b.path("src/game.zig"),
    .meshes = &.{.{ .name = "tree", .source = tree_obj }},
});

// game.zig
const tree = try app.addBakedMesh(@embedFile("tree"));
try app.addInstances(tree, instances);
```

Instances stay the open interface. A baked mesh is one more kind of mesh, and plain meshes from milestone 2 keep working.

### Design

| Topic | Choice |
|---|---|
| Bake tool | `tools/bake/`, a program for the build machine, run by a project's build. Reads a mesh, writes one binary file: vertices, indices, clusters. |
| Bake input | OBJ with positions, normals and triangles, read by a small hand-written parser. Other formats later. |
| Hierarchy builder | meshoptimizer v1.3 with its `clusterlod.h`, compiled into the bake tool only, behind one Zig file. See "Dependency decision". |
| Cluster size | At most 128 triangles. The vertex limit per cluster is raised above the library default so that leaves, which share no vertices, still fill a cluster. |
| Cluster record | 48 bytes: two bounding spheres with an error each (the group the cluster was simplified from, and the group that replaces it), an index offset and a triangle count. Stored per mesh, sorted by the replacing group's error, largest first. |
| Selection rule | A cluster is drawn when its own error, projected to the screen, is at most one pixel and the error of the group that replaces it is more than one pixel. Errors are projected with the group's sphere, so clusters that share a border decide the same way and no cracks open. |
| Selection pass | The milestone 2 culling pass grows: each instance that survives the frustum test walks its mesh's cluster list and appends (instance, cluster) pairs to a draw list. The sort order lets the walk stop early, so far instances test a handful of clusters. No tree traversal and no indirect dispatch. |
| Drawing | One indexed indirect draw per instance set. Every pair is drawn as one instance of 384 indices; the vertex shader reads the pair, the cluster, its indices and vertices from storage buffers, and collapses the unused tail to a point. The pair counter is the instance count of the draw arguments, as in milestone 2. |
| GPU interface | No new drawing calls: the draw reuses `drawIndexedIndirect` with an index buffer that counts from 0. One addition: the GPU time of the last finished frame, so `--bench` can report cost below the display rate. |
| Draw list | Fixed capacity. Pairs past the end are dropped, and `--bench` reports when that happened. |
| Where baked data lives | Embedded in the game binary for now. Loading by region from files is milestone 6. |
| Test asset | A tree generated by a small program in the sample at build time (trunk and branches as tubes, each leaf one layer of four triangles). No asset files in the repo. |

### Dependency decision

The bake needs three algorithms: splitting a mesh into clusters, grouping neighbouring clusters, and simplifying a group while keeping its border fixed.

Decided on 14 December 2026: **meshoptimizer**, version 1.3, MIT licence, C++ sources with a C header. Its `clusterlod.h` builds exactly this hierarchy, needs nothing else (no METIS), and has options aimed at foliage. It is compiled into the bake tool only: it never ships in a game and never runs per frame. One Zig file wraps it.

The alternative was to hand-write a cluster builder, a partitioner and an edge-collapse simplifier with locked borders. Feasible, but the simplifier is the part that decides whether the result pops, and its quality on thin branches and leaves is hard to match quickly.

What it adds: seven of the library's source files (about 6,700 lines) and `clusterlod.h` (962 lines), fetched as a pinned package like SDL. Package hash for `v1.3`: `N-V-__8AAMexJQB791CEydy9LrMMkHO21qTqFvwU2Lx4R5Oj`.

### Checks

1. Bake, on the CPU in `zig build test`, on a closed test mesh (a bumpy sphere):
   - every cluster has at most 128 triangles, and a replacing group's error is never below the error of what it replaces;
   - at several thresholds, the selected triangles form a closed surface (every edge used exactly twice), which shows no cracks and no surface drawn twice;
   - threshold 0 selects exactly the original triangles;
   - baking twice gives identical bytes.
2. Count: for three fixed cameras, the GPU's pair count equals a CPU reference of the same selection. Part of the self-test, so it runs on all three backends.
3. Image: for the same cameras, a frame at one pixel of error against a frame at full detail. The allowed difference is set from the first measurement and then fixed. The culling on and off check from milestone 2 stays.
4. Scaling: along a fixed camera path that backs away from one tree, drawn triangles fall as the tree shrinks on screen. Triangles per covered pixel are recorded.
5. Speed: `--bench` prints GPU time, frame time and drawn triangles for the sample scene. Recorded here for all three backends.
6. The smoke check still exits 0 on all three.

Popping is finally judged by eye on the moving camera; check 3 is the measurable stand-in.

### Work split

1. One writer, no GPU code: the baked file format, the bake tool, the OBJ parser, the CPU reference selection, and the tests in check 1.
2. Three writers in parallel:
   - the selection and drawing shaders, baked meshes in `src/render/`, the public call, and the self-test, on Metal;
   - the GPU time addition in all three backends;
   - the tree generator, the build integration and the sample scene.
3. One writer: integrate, run the checks on all three backends, record the numbers.

### Results (14 December 2026, Apple Silicon Mac)

All six checks pass on Metal, on Vulkan through MoltenVK and in Chrome. `zig build test` passes, `--smoke` exits 0 on both desktop backends, and `?smoke` reports `ok` with no console errors. Linux and Windows cross-builds succeed and were not run.

The test tree has 658,172 triangles (362,492 of wood, 295,680 of leaves). It bakes in about 1.5 s to 11,820 clusters in 14 levels, ending in one cluster of 74 triangles. The baked file is 67 MB; baking twice gives identical bytes.

**Check 2, pair counts.** The GPU count equals the CPU reference for every camera on every backend.

| Camera | Metal and Vulkan, 1280x720 | WebGPU, 640x480 |
|---|---|---|
| 0 | 5,421 | 2,534 |
| 1 | 1,165 | 595 |
| 2 | 9,799 | 5,615 |

With the draw list cut to 100 pairs, 100 are kept, the rest are dropped and the overflow is reported.

**Check 3, image.** Comparing pixels one by one is useless for foliage, so the check compares how many pixels the trees cover at one pixel of error against full detail. Lost coverage is 0.8%, 8.9% and 0.3% on desktop and 0.6%, 16.2% and 1.1% in the browser. The limit is fixed at 20%.

**Check 4, one tree backing away** (Metal, 1280x720):

| Distance | Triangles drawn | Pixels covered | Coverage lost against full detail |
|---|---|---|---|
| 12 m | 361,752 | 121,535 | 0.2% |
| 24 m | 165,152 | 28,089 | 1.8% |
| 48 m | 40,153 | 6,927 | 2.3% |
| 96 m | 9,314 | 1,601 | 9.6% |
| 192 m | 2,443 | 400 | 8.0% |
| 384 m | 606 | 58 | |
| 768 m | 303 | 10 | |
| 1,536 m and beyond | 74 | 4 or fewer | |

Triangles never rise with distance, and stay at 3 to 6 per covered pixel out to 192 m.

**Check 5, speed.** The sample scene is the million boxes of milestone 2 plus 3,000 trees in a ring around the camera path. Release build, 300 frames:

| Backend | Frame time | GPU time | Cluster pairs | Triangles in clusters |
|---|---|---|---|---|
| Metal | 8.8 ms | 6.1 ms | 6,787 | 589,044 |
| Vulkan through MoltenVK | 8.8 ms | 6.2 ms | 6,787 | 589,044 |
| WebGPU in Chrome, 640x480 | not reliable | 4.8 to 5.3 ms | about 3,400 | about 285,000 |

Frame time on desktop is set by the 120 Hz display. GPU time varies by about 1 ms between runs. The browser pane throttles the page when it is not in front, so no browser frame time is recorded. On Metal the GPU time was 6.2 ms with 10,000 trees and 12 ms with 30,000, so the sample keeps 3,000.

### What was learned

- **Leaves must be one layer of geometry, drawn two-sided.** The first test tree wrote every leaf twice, front and back at the same positions. The simplifier joined them into closed shells of zero thickness and collapsed them at almost no measured error, so at one pixel of error trees lost 75 to 91% of their coverage and looked bare. Baked meshes are now drawn without back-face culling and the fragment shader flips the normal on back faces. Two-sidedness becomes a property of the material in milestone 5.
- **Leaf area has to be kept as leaves are removed.** With one-sided leaves and nothing else, a 6.5 cm leaf survives until it is about a pixel wide, and beyond 30 m canopies thin out (70% and 91% of coverage lost for two of the cameras). The bake therefore turns on meshoptimizer's `simplify_dilate_borders`, which enlarges the leaves that remain.
- **Dilation costs memory.** It moves vertices, so a cluster needs its own copy of each moved vertex: 960,000 of the tree's 1,593,453 baked vertices are such copies, and the baked file grew from 37 MB to 67 MB. It is on for every mesh, which would also grow the open borders of meshes that are not foliage; it becomes a per-mesh option when such a mesh arrives.
- **Mesh bounding spheres are loose** (radius 13 for a test torus that reaches 5.7), because merged group spheres grow at coarse levels and the early stop needs the sphere that large. Frustum culling could use a tighter sphere of the vertices alone.
- **The simplifier sometimes leaves a fin**, a triangle and its exact reverse in one cluster. None was visible in the frames.
- **GPU time.** `Device.gpuTime()` returns each finished frame's GPU time once, then null until the next one. In Chrome about every other frame is timed.
- **The tree generator's output** is identical between runs of one build mode but differs in the fifth decimal between debug and release builds, so the build pins the mode.
- The largest GPU buffer is the tree's vertices at 51 MB, under the browser's 128 MB limit. The browser build's `game.wasm` is 68 MB because the baked tree is embedded in it.

Not done: no Vulkan validation layer run of the cluster path, no moving-camera judgment of popping (it needs a free camera, planned for milestone 5), and no run on Linux, Windows or a discrete GPU.

### Out of scope

Per-cluster frustum and occlusion culling (milestone 4), materials and alpha-tested leaves (milestone 5), loading clusters on demand and compressed vertices and indices (milestone 6), voxels (milestone 7, which will attach them to this hierarchy in the same bake), glTF import, and drawing clusters of different sizes in separate draws.

### Trial run results (Slang v2026.24, Chrome on this Mac)

The selection shader and the drawing shader were written in Slang outside the repo and run in the browser on a stand-in hierarchy (8,191 clusters per mesh in 13 levels, error halving per level), drawing into a 640x480 target:

- Both compile to all three formats. Apple's Metal compiler and `spirv-val` accept them.
- The vertex stage reads five storage buffers; the browser allows eight.
- The GPU's pair count equalled a CPU count of the same rule in every scene.

| Scene | Pairs selected | Triangles drawn | Selection only | Selection and drawing |
|---|---|---|---|---|
| One tree, 20 m away | 16 | 2,048 | 0.5 ms | 0.7 ms |
| One tree, 2 km away | 1 | 128 | 0.4 ms | 0.6 ms |
| 1,000 trees | 5,692 | 728,576 | 0.6 ms | 1.7 ms |
| 100,000 trees | 109,986 | 14,078,208 | 0.5 ms | 9.9 ms |
| 1,000,000 trees | 1,009,797 | 129,254,016 | 1.0 ms | 78.9 ms |

Times are wall-clock per frame, measured by waiting for the GPU, with every instance in view; treat them as rough.

What this shows:

- Selection is cheap even for a million instances, because far instances stop after a few clusters.
- **Clusters have a floor of one cluster per instance.** A tree a few pixels tall still costs 128 triangles, so a million trees cost 129 million triangles. Clustered LOD alone carries roughly a hundred thousand trees on this Mac. Beyond that is the job of the voxel far field and the regional proxies (milestones 7 and 8).
- So the sample in this milestone places a few thousand trees near the camera path and keeps the box field as the stand-in for everything farther.

### Bake trial results (meshoptimizer v1.3, built with `zig c++`)

A test program outside the repo built hierarchies with `clodBuild` at 128 triangles per cluster, then applied the selection rule on the CPU:

| Mesh | Triangles | Clusters | Levels | Coarsest form | Bake time |
|---|---|---|---|---|---|
| Bumpy torus (closed surface) | 524,288 | 8,543 | 13 | 1 cluster, 126 triangles | 0.75 s |
| 100,000 separate leaf quads | 200,000 | 6,743 | 14 | 1 cluster, 24 triangles | 0.37 s |

- The library compiles and links with Zig's bundled C++ toolchain in about 11 seconds. The needed files are `clusterizer`, `partition`, `simplifier`, `meshletutils`, `spatialorder`, `allocator` and `indexgenerator`.
- Triangle count halves at each level on both meshes, and no group failed to simplify.
- No cluster exceeds 128 triangles. A replacing group's error is never below the error of what it replaces, and its sphere always contains the spheres of what it replaces. The early stop in the selection walk relies on both.
- On the torus, the selected triangles form a closed surface at six uniform thresholds and from three camera positions at one pixel of error: no cracks.
- From those cameras the torus needs 96,548, 8,160 and 254 triangles at 8 m, 32 m and 300 m.
- Baking twice gives identical output.
- With the library's default vertex limit, leaf clusters are only half full (63 triangles on average), which is why the plan raises it.

Not covered by either trial: a whole tree rather than a torus and a leaf cloud, and how the thinning of leaves looks to the eye. Leaves simplify by disappearing, and the library's `simplify_dilate_borders` option exists to hide that; whether it is needed is decided by looking at the tree in step 3.

## Milestone 5 plan: materials and shading

Done when: a mesh with several textured materials, baked from a glTF file, is drawn lit by a sun and a sky, with haze over distance, alpha-tested two-sided leaves that let light through, anti-aliasing and tone mapping, at the performance target of D5; and a free camera lets the result be judged in motion.

The milestone lands in three parts, each with its own checks and a checkpoint commit.

| Part | Contents |
|---|---|
| 1. Textures and materials | Textures in the GPU interface, the glTF and PNG readers, baked format version 2, materials on clusters, baked files loaded from disk, a resizable window, keyboard and mouse input, a free camera. Shading stays as plain as it is now, with base colour from a texture. |
| 2. Shading path and lighting | The shading path chosen by the trial, then the material model, sun, sky with atmospheric scattering, haze, light through leaves, exposure and tone mapping, all read from one environment state. |
| 3. Anti-aliasing and compression | Temporal anti-aliasing, stable alpha-tested edges, compressed textures. |

### Trial

Measured on Metal in a scratch copy, at 1920x1080 and 3024x1964:

1. The current path's GPU time at both sizes, as the baseline.
2. Three shading paths on the tree scene with a material shader of realistic cost (several texture reads per pixel): forward; forward after a depth-only pass; a visibility buffer shaded once per pixel. Triangles are already 3 to 6 per covered pixel, which is where forward shading wastes the most work.
3. Which compressed texture formats Metal on this Mac and Chrome's WebGPU offer.
4. Which Metal features outside WebGPU are available and likely to pay here (mesh shaders, 64-bit atomics for a compute rasteriser).

### Trial results (Metal, M1 Pro, 14 December 2026)

From the trial's report; its frames and numbers were not rerun. Two cameras: (a) the bench view, trees on 10% of the frame; (b) at eye height inside the ring of trees, trees on 50% of the frame and about six layers deep. Each number is the median of three runs with no other GPU work, display sync off. The material shader was the same in every path: five texture reads from 2048 by 2048 arrays, normal mapping, one sun and a sky term.

GPU time in ms:

| Camera, size | Triangles | Now (flat shading) | Forward | Depth first, then forward | Visibility buffer | Scene without trees |
|---|---|---|---|---|---|---|
| a, 1920x1080 | 1.2 M | 5.9 | 6.9 | 7.6 | 5.9 | 2.7 |
| a, 3024x1964 | 3.5 M | 12.0 | 13.0 | 16.2 | 12.0 | 3.2 |
| b, 1920x1080 | 3.0 M | 13.1 | 15.5 | 18.0 | 13.8 | 2.2 |
| b, 3024x1964 | 5.9 M | 16.7 | 22.2 | 26.2 | 19.3 | 2.3 |

- **The visibility buffer is chosen for part 2.** It was the cheapest path everywhere, its image matched forward (no pixel differing by more than 24 of 255), and alpha-tested leaves cost it the least at native size (0.3 and 1.7 ms against 1.1 and 2.2 for forward). Depth first was the worst everywhere, because the geometry is drawn twice.
- **The shading path is not the limit; rasterising the clusters is.** Trees with flat shading cost 11 ms at 1920x1080 and 14 ms at native size from camera b. The choice of path moves 2 to 4 ms. Camera b misses the target of D5 on any path (19 ms against 16.7, and 14 ms against 7 to 8) before sky, shadows, anti-aliasing or grass.
- Why the geometry costs so much: the selection draws 3 to 5 triangles per covered pixel, because leaves are many small separate pieces the simplifier cannot merge within one pixel of error; every pair runs 384 vertex shader invocations with no vertex reuse (3.9 per triangle); and nothing hidden behind nearer trees is skipped.
- Forward shading suffers less from overdraw here than expected: Apple's GPU removes hidden surfaces before shading.
- Compressed formats: Metal on this Mac and Chrome's WebGPU both offer BC, ETC2 and ASTC.
- Metal features outside WebGPU on this Mac: mesh shaders, framebuffer fetch, hardware barycentrics and 32-bit texture atomics are available. 64-bit atomics are not (they need a newer GPU), so a compute rasteriser in Nanite's style would need another packing.

What this changes:

| Lever on the geometry cost | Where it lands |
|---|---|
| Skip what is hidden | Milestone 4, as planned; camera b is its test case. |
| Replace distant trees, whose leaves cannot simplify, with voxels and proxies | Milestones 7 and 8, as planned. This is the reason the engine this project follows has them. |
| Transform each vertex once per cluster instead of once per triangle corner | New work in milestone 4: mesh shaders on Metal and on Vulkan where the device has them, compared against indexed draws per cluster. The browser keeps the present path. |
| An error threshold that does not shrink with pixel size on dense screens | Measured in milestone 5 part 3 with temporal anti-aliasing on: at 3024x1964 one pixel is finer than the eye resolves in motion. |

The performance target is judged again after milestone 8, when all four are in. Until then each milestone records camera a and camera b at both sizes.

### Design of part 1

| Topic | Choice |
|---|---|
| GPU interface | Adds 2D textures and texture arrays with mip chains, samplers, and bind groups that take textures and samplers as well as buffers. The drawable can change size; the swapchain and depth texture are rebuilt. |
| Baked format version 2 | Texture coordinates go in the two unused floats of each vertex, which stays 32 bytes. A cluster's material index goes in the unused bits of its triangle count. The file gains a material table and the baked textures. |
| Tangents | None stored. The normal map's frame is computed per pixel from screen-space derivatives. |
| Bake inputs | glTF 2.0 (`.gltf` with `.bin`, and `.glb`) and PNG, read by hand-written code. OBJ stays for meshes without materials. |
| Simplification | Texture coordinates join normals as attributes the simplifier preserves. Clusters never mix materials. |
| Material | Base colour, normal, roughness, opacity for alpha testing, and a two-sided flag, which replaces drawing every baked mesh two-sided. Lighting terms arrive in part 2. |
| Textures on the GPU | Baked with full mip chains, uncompressed in part 1. Grouped into texture arrays by size, so one draw can reach every material without binding per material. |
| Where baked data lives | Desktop loads baked files from a folder at run time; the browser build keeps embedding the stand-in. Real assets are hundreds of megabytes and cannot live in the executable. |
| Window | Resizable, with `--size WIDTHxHEIGHT` for `--bench`. |
| Input | Key and mouse state on the app; the sample turns it into a free camera. `--bench` and `--smoke` keep their scripted cameras. |
| Stand-in asset | The tree generator writes texture coordinates, and the build generates small bark and leaf textures in code, so the repo's sample still needs no download. One downloaded tree is added locally once its list is approved (D6). |

### Checks for part 1

1. In `zig build test`: the PNG decoder against small images embedded in the test (each colour type and bit depth it supports, interlaced rejected with a clear error); the glTF reader against a small embedded file; a version 2 round trip; and texture coordinates surviving simplification within a stated error.
2. In the self-test, on each backend: a texture with a different colour in every mip level is sampled at known sizes and the expected level comes back; a mesh with two materials draws each cluster with its own texture.
3. The old checks still pass.
4. `--bench --size` at 1920x1080 and 3024x1964 is recorded for Metal and Vulkan.
5. Frames of the textured stand-in tree, near and far, are read back and looked at.

Out of scope for part 1: the lighting model, the sky, anti-aliasing, texture compression, and loading by region (milestone 6).

### Results of part 1 (14 December 2026, Apple Silicon Mac)

Rerun at integration on merged `main` unless marked as from a writer's report.

| Check | Result |
|---|---|
| 1. `zig build test` | Passes here and in CI on Linux, Windows and macOS (PNG, JPEG and glTF readers, version 2 round trip, texture coordinates through simplification). |
| 2. Self-test | 25 of 25 lines pass on Metal and Vulkan at 1280x720, 1920x1080 and 3024x1964 (5 runs each) and in headless Chrome. The texture-level check reads 21 of 21 quads in the colour of their level and layer; the two-material check reads 16 of 16 quadrants in their material's texture, factor and alpha test. From the writers' reports: swapping materials, swapping u and v, or removing the discard each makes the two-material check fail. |
| 3. Old checks | GPU pair counts equal the CPU reference; coverage lost between -4.7% and 1.4%. |
| 4. Bench | Below. |
| 5. Frames | Looked at, near and far: bark follows trunk and branches, leaves are cut out by alpha at 14 m and 30 m, the crown stays filled at 120 m and 400 m. Everything is dark until part 2 adds light and a tone curve. Not judged: shimmer in motion. |

`--bench`, offscreen, GPU time per frame, the stand-in tree with textures. View 0 is the old high view; view 1 stands at eye height among the trees, which cover about a quarter of the frame. Other work was using the GPU during these runs; a writer's runs with the machine quiet were within 0.3 ms on Metal.

| | View 0, 1920x1080 | View 1, 1920x1080 | View 0, 3024x1964 | View 1, 3024x1964 |
|---|---|---|---|---|
| Metal | 7.87 ms | 14.85 ms | 15.09 ms | 20.29 ms |
| Vulkan | 7.73 ms | 15.12 ms | 15.09 ms | 21.06 ms |
| Triangles | 1.78 M | 3.29 M | 5.05 M | 7.28 M |

What was learned:

- **Offscreen self-test and bench.** `--smoke` and `--bench` now create no window and present nothing unless `--window` is given, so the numbers measure how fast frames are produced and nothing on screen affects them. A watchdog ends a run after 20 s without a frame.
- **The "stalls" were a script error.** A shell variable holding `--size 1920x1080` reached the program as one argument, replaced the mode and started an ordinary windowed run. Unknown arguments are now refused.
- **Baked files load from disk on desktop** (installed beside the executable) and are embedded in the browser build; the game's call is the same. The executable went from 63 MB to 4 MB.
- **Textures cost about 0.7 ms at 1920x1080 and 1.4 ms at 3024x1964** over flat shading, because every pixel of every triangle samples and tests alpha, bark included. Part 2's visibility pass pays that only for alpha-tested materials.
- **View 1 is the hard case**: 14.9 ms at 1920x1080 against a 7 to 8 ms target. It is the number parts 2 and 3 and milestone 4 are judged by.
- Shortcuts left in place, each marked in the code: one texture size for all layers (default 1024), arrays rebuilt on every `addBakedMesh`, everything still drawn two-sided.
- Open: on Vulkan at 3024x1964 a writer saw the culling-on-versus-off check differ by one pixel in 3 of 100 runs; not seen in 10 runs at integration.

### Design of part 2: shading path and lighting

Done when: the textured tree and plain meshes are lit by a sun and a sky that follow one environment state with a time of day, seen through haze, on all three backends, with the checks below passing.

| Topic | Choice |
|---|---|
| One geometry stream | Every baked mesh shares one vertex, index, cluster and material store, and one selection pass writes one list of pairs for all of them. A second list holds pairs whose material is alpha-tested, so only those pay for a texture read and a discard while rasterising. One mesh kind per draw does not scale to the thirty kinds the scene needs. |
| Visibility pass | Clusters draw depth and one 32-bit id per pixel: the pair in the upper 25 bits, the triangle within its cluster in the lower 7. One-sided materials are back-face culled here, which ends the shortcut of drawing everything two-sided. |
| Resolve | One full-screen pass. For each pixel it finds the triangle from the id, recomputes the barycentric coordinates and their screen derivatives from the camera ray (Burns and Hunt 2013; The Forge's implementation), interpolates texture coordinates and normal, reads the material and its textures with explicit gradients, and lights it. Pixels with no id get the sky. |
| Forward pass | Plain meshes, and later terrain, water and anything transparent, draw after the resolve into the same colour and depth targets with the same lighting code. |
| Colour target | Lighting is computed in linear light into a 16-bit float target at scene-referred units, then a last pass applies exposure and the tone curve and writes the surface. The GPU interface gains the float and integer formats this needs. |
| Material model | Metallic-roughness: base colour, normal map in a frame built per pixel from derivatives, roughness and metallic from the texture. GGX specular with a height-correlated visibility term and Schlick's Fresnel; Lambert diffuse. |
| Leaves | A two-sided alpha-tested material is treated as thin foliage: light arriving on the far side passes through, tinted by the leaf's colour, and the normal faces the viewer. shortcut in the format: foliage is inferred from those two flags, add a transmission colour to the material when an asset needs another value. |
| Sun | One directional light whose colour and strength come from the atmosphere's transmittance towards it, so it reddens and dims at the horizon by itself. No shadows until milestone 9. |
| Sky and haze | Hillaire 2020, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique": a transmittance table, a multiple-scattering table and a sky-view table, recomputed when the environment changes, and a small volume of in-scattering and transmittance over distance that every shaded pixel reads, which is the haze. The volume is a stack of layers in a texture array, blended by hand, so no 3D texture type is needed. |
| Light from the sky | A small table of sky irradiance by direction, integrated from the sky-view table when the environment changes; surfaces read it by normal. It stands in for global illumination until milestone 10. |
| Exposure and tone curve | Exposure is a value in the environment state, set from the time of day by the sample; automatic exposure arrives with weather in milestone 12. The tone curve is AgX (Sobotka), which keeps the hue of bright saturated greens where filmic curves fitted to ACES shift them; frames with both are sent for a decision. |
| Environment state | One structure the game owns and the renderer reads: time of day and latitude giving the sun's direction, the atmosphere's parameters, ground colour, exposure. Weather extends it in milestone 12. The sample binds keys to move the time of day. |
| Browser | The same passes. |

Checks:

1. The resolve matches forward shading: in the self-test, the same scene drawn through the visibility buffer and through a forward reference path differs in fewer than a stated share of pixels by more than a stated amount, with and without alpha-tested leaves.
2. Every id written by the visibility pass decodes to a pair and triangle that exist; a CPU reference rasterises one small mesh and gets the same id at every pixel away from edges.
3. The sky: transmittance at the zenith and the horizon, and the sky's colour at noon and at sunset, fall inside stated ranges taken from the paper's reference values; the sun's colour at noon is near white and at the horizon is red.
4. Energy: a white rough surface facing the sun at noon lands at the expected output value for the chosen exposure; a furnace test of the specular term stays under 1.
5. Haze: a black object's colour approaches the sky's colour at the horizon monotonically with distance.
6. Light through leaves: a leaf lit from behind is brighter than an opaque card in the same position and no brighter than the same leaf lit from the front.
7. `--bench` at both sizes and both views on Metal and Vulkan, against part 1.
8. Frames at morning, noon, sunset and dusk, near and far, read back and looked at, and sent for a look.

Out of scope for part 2: shadows, global illumination, clouds, automatic exposure, anti-aliasing (part 3).

### Results of part 2 (14 December 2026, Apple Silicon Mac)

Rerun at integration on the merged branch unless marked as from a writer's report.

| Check | Result |
|---|---|
| Engine tests | `zig build test` passes (21 tests). |
| Self-test | 43 of 43 lines pass on Metal and Vulkan at 1280x720, 1920x1080 and 3024x1964 (5 runs each) and in headless Chrome (3 runs, no WebGPU warning). The Khronos validation layer reports nothing over a Vulkan self-test. |
| 1. Resolve against forward shading | 16 to 23 of 0.57 to 1.14 million pixels differ by more than 8 of 255; the limit is 0.1%. |
| 2. Visibility ids | Every id decodes to an existing pair and triangle; the CPU rasteriser gets the same id at every pixel away from edges. |
| 3. Sky | Transmittance table within 0.29% of the CPU integration (1% allowed). Sky at noon within 1.1% and at sunset within 3.5% of a 64-bit CPU port of the paper's reference model (2000 steps a ray). Sun at noon (0.933, 0.856, 0.745) of its colour above the air, at 1.9 degrees up (0.284, 0.071, 0.005). |
| 4. Energy | White quad within 1% of the expected value; furnace test peaks at 1.000044 (limit 1.001). |
| 5. Haze | Black at 0.1 to 30 km rises in every channel and stays under the horizon's colour; at 0 m it adds nothing; within 2.2% of the CPU port at 1 and 10 km. |
| 6. Light through leaves | From behind 21949, an opaque card 5002, from the front 24528. |
| Sky irradiance | The sky gives level ground 0.089 of the sun's light at noon (the port: 0.090); at most 0.24% apart across the table's seams. |
| Deliberate breaks | From the writers' reports: 7 in the shading path and 6 in the sky (phase sign, table axes flipped, haze layers reversed, tables not rebuilt when the sun moves, texels off-centre) each fail at least one line. |

`--bench`, offscreen, GPU time per frame, median of 3, other work using the GPU. Pair and triangle counts equal part 1's.

| | View 0, 1920x1080 | View 1, 1920x1080 | View 0, 3024x1964 | View 1, 3024x1964 |
|---|---|---|---|---|
| Metal, part 1 | 7.87 ms | 14.85 ms | 15.09 ms | 20.29 ms |
| Metal, part 2 without the sky | 6.88 ms | 13.01 ms | 13.57 ms | 18.64 ms |
| Metal, part 2 | 7.07 ms | 13.11 ms | 14.67 ms | 18.88 ms |
| Vulkan, part 2 | 7.35 ms | 13.86 ms | 14.59 ms | 19.79 ms |

The sky's own cost, from the writer's report: nothing on a frame where nothing moved, 0.34 ms when the camera moved (the haze), 0.9 ms when the sun moved, 2 ms when the air itself changed.

What was built, where it differs from the design:

- **Four pair lists, not two.** Alpha-tested and two-sided are separate pipeline states, so the selection pass writes four lists into one buffer. Bindings only alpha-tested materials need come last in the visibility shader, so the opaque pipelines bind a prefix; WebGPU's automatic layouts drop unused bindings.
- **Scene light is stored in units of 1024 lux** so a 16-bit float target holds noon sun and dusk alike.
- **The haze is one 2D texture of 32 layers side by side**, not a texture array: one pass per layer cost 2.5 to 3.9 ms, one pass for all costs 0.34 ms. Layer k reaches 32 km times ((k+1)/32) squared.
- **Sky tables**: transmittance 256x64, multiple scattering 32x32, sky view 192x108, irradiance 32x32, all 16-bit float, drawn by full-screen passes through the ordinary interface. Ray marching samples the middle of each step; the reference's 0.3 left the sky 7% off its own model.
- **A surface facing down gets more sky light than one facing up at noon**, because sunlit ground of albedo 0.3 returns about 34,700 lux against 9,400 from the sky. The check is on sun plus sky instead.
- **Exposure** is `Environment.meteredExposure()`: EV = clamp(15 + 0.75 (log2(E / 2.5) - 15), 5, 16) with E the sun and sky on level ground, continuous in time. shortcut: its sky term is a table fitted to the default atmosphere.
- **Vulkan** keeps each texture in one resting layout chosen by its usage and moves it only for the pass that draws or copies it. shortcut: a drawn texture is made visible to later fragment and compute stages, not vertex stages, which saves 0.9 ms through MoltenVK.
- **The culling-on-versus-off check allows one pixel in a million.** One pixel differed once in 5 Vulkan runs at 3024x1964 and in 3 of 100 in part 1; the cause is not found.

What the frames show: blue sky paling to the horizon at noon, a warm band and pink light at sunset, a purple dusk with the Earth's shadow opposite the sun, a white sun disc with a glow. Open flaws:

- Night is black: no moon, stars or sky glow.
- No shadows, so every leaf inside a crown is in full sun and glints; the pale flecks in the canopy are the sun's specular exceeding the dark diffuse, which shadows (milestone 9) remove.
- Clear air removes 2.5% of the light per kilometre, so a scene 1 km across shows almost no haze; depth in the forest will come from weather (milestone 12).
- Sky gradients step one 8-bit code every 4 to 14 rows; the tone pass does not dither yet (part 3).
- Not checked: any of it with a keyboard and mouse, other GPUs, a browser other than Chrome.

### Results: compressed textures and the 4096 limit (14 December 2026, Apple Silicon Mac)

- **Encoders in the bake tool, no dependency**: BC7 mode 6 only for base colour (sRGB) and metallic-roughness, BC5 for normals (x and y; the shaders rebuild z). Every mip is encoded, in integer arithmetic, with identical bytes with or without threads; a fixed hash pins it. Alpha coverage is kept per mip by scaling alpha. Level 0 quality: 39.5 to 54.3 dB on the generated textures, 42.2 to 56.8 dB on scanned bark, rock, leaves and fir at 2048. One 4096 level encodes in about a second.
- **Baked format version 4**: each texture record carries its format, size and mip count; the reader refuses each inconsistency by name.
- **Size classes**: each kind of texture (base colour, normal, metallic-roughness) has up to four texture arrays, one per size, so a 512 texture is never padded to 4096 and the resolve stays within WebGPU's 16 sampled textures. The largest side kept defaults to 4096 on desktop and 1024 in the browser build.
- **GPU interface**: three block formats and `Device.supports(format)`. Without `texture-compression-bc` the browser decodes to `rgba8` at load.
- **Sizes**: GPU texture memory for the default build falls from 55.9 MB to 2.45 MB; with scanned assets, 111.8 MB at 1024 becomes 89.8 MB at 2048. `game.wasm` falls from 101.5 to 94.2 MB.
- Rerun on the merged tree: engine tests 48 of 48 and the sample's tests; the self-test's 239 lines on Metal (2 runs at three sizes) and Vulkan (1 run at three sizes; silent under the validation layer); the browser self-test twice with block compression and once with the feature removed; the self-test with scanned assets.
- Not checked: a real 4096 texture (only an upscaled one; the scanned sets on hand were 2048); frame time, which other GPU work disturbed during the writer's runs (the per-pass times showed no change in the resolve); a GPU that truly lacks block compression.

### Results: scanned trees through a converter (19 December 2026, Apple Silicon Mac)

The scanned trees on hand come as USD: a trunk plus thousands of instanced branch, leaf and bud meshes (leaves are geometry, not cards), 13 to 240 million triangles a tree, with texture coordinates but no textures. `examples/forest/tools/convert_tree.py` (run in Blender; preparation only, never part of the build) flattens one into a `.glb` the bake reads:

| Step | English oak, 15 m | Common hazel, 3 m |
|---|---|---|
| Source | 21.6 M triangles | 13.5 M |
| Pieces under 2 cm dropped (buds) | 15.4 M | 13.3 M |
| Each prototype simplified once and reused | 920 k | 253 k |
| Leaves thinned, survivors enlarged to keep the covered area | 600 k (43% of leaves kept, 1.52 times larger) | 250 k |
| Conversion, then bake | 27 s; 3.9 s and 623 MB | 14 s; 3.6 s and 498 MB |

- **Bark**: a tiling bark set on the tree's own tiling coordinates. **Leaves**: the tree's leaf coordinates were made for a texture that is not shipped, so each leaf prototype is mapped onto one leaf of a leaf atlas, found from the atlas's opacity map, with colour spread past the leaf's edge so nothing turns black. Tested only with a 2K leaf atlas of another species; species-matched 4K sets drop in by folder name.
- `-Dassets` uses a converted file per kind when it is there and says which it took; the conifer stays the scanned fir (a pine of 238 M triangles thins to flat blades) and the rock is a scanned boulder with 4096 textures, the first through that path.
- The bake's glTF reader now accepts an occlusion texture and says it is not drawn.
- **Limits found**: the oak's budget is set by the alpha-tested pair list (2^20 pairs), which overflowed in one flight of the self-test at 950 k triangles; and the engine tells foliage from wood by two-sided plus an alpha cutoff, so geometry leaves still take the alpha-tested path.
- Rerun on the merged tree: engine and sample tests; the default build's self-test, 304 lines on Metal. **With scanned assets the self-test fails 6 lines**: the voxel form of the oak and the fir covers 66 to 210% more pixels than the mesh at 32 pixels (the line allows 50%), so from the air the far forest smears; this goes to milestone 7's fix round. Not rerun by me: Vulkan and the browser with scanned assets.
- What the frames show: real branching and scanned bark inside the forest, thinner crowns with more sky; trees stand in visible rows (the generator's placement), on flat brown ground, without shadows.
- **With species-matched sets (19 December 2026)**: the oak takes a Megascans oak bark and a sheet of 19 single oak leaves, the hazel a beech bark and a sheet of 4 hazel leaves. Three things changed in the converter: a bark scanned 1 m by 2 m comes 2048x4096 and is stretched to the square the renderer takes, repeating by the scan's own width and height; with several matching sets a variable names the folder to use (oak leaves come green, dried and as twigs; twig sheets do not suit leaves drawn without an alpha test); the fill around a leaf's picture is smoothed. The sets' normal maps were checked against their height maps and need no flip. Self-test with these on Metal: 5 lines fail at each of three sizes, all far-field lines of the oak and the fir (brightness or cover), the fix round's work. In the frames the bark is scanned oak; the leaves are scanned but yellow-green, and without shadows or bounce light the whole forest reads olive. Not checked: Vulkan and the browser with these sets, the hazel from close.

### Design of part 3: temporal anti-aliasing

Why now: at one pixel of error the canopy is pixel-level noise in every frame; the voxel band's dither and the splats' stochastic keep are static patterns; and a coarser foliage error (2 pixels) and a lower render scale, the two largest remaining levers on frame time, are only acceptable with it. Standard practice throughout; the writer measures the marked choices and records them here.

| Topic | Choice | Source |
|---|---|---|
| Jitter | The projection is offset by a Halton (2, 3) sequence of 8 samples, within a pixel, for every pass that rasterises or reconstructs a view ray (visibility, terrain, forward, resolve, sky). The depth pyramid and occlusion tests use the jittered depth as it is. | Karis 2014, "High-Quality Temporal Supersampling" |
| Motion | The world is static, so last frame's position of a pixel comes from its depth and the two cameras; no motion-vector target. Wind and moving objects will need one (the id pass can carry it later). | Common practice |
| History | The scene colour before tone mapping, `rgba16_float`, two targets swapped each frame. Sampled with a five-tap Catmull-Rom filter at rest; where it moved, with a Lanczos filter three lobes wide in thirteen taps, held to the four texels about the point. | Jimenez 2016, "Filmic SMAA" (the five-tap bicubic); AMD's FSR 2, which holds a two-lobe one the same way |
| Rejection | History is clamped to the current pixel's 3x3 neighbourhood by variance clipping in YCoCg; dropped where last frame's depth disagrees (disocclusion) and on a camera cut. | Salvi 2016, "An Excursion in Temporal Supersampling" |
| Blend | A twentieth of the current frame where nothing moves, a tenth where the picture hardly does, about an eighth from a quarter of a pixel a frame on, a fifth where a surface moves by itself, weighted by inverse luminance so leaf glints do not flicker. Where the history itself is uneven, as leaves smaller than a pixel are, it may differ from the frame by as much again: the jitter shows such a leaf in some of its eight frames only. What a moving camera still loses the tone pass gives back, within the range of the pixels beside it. | Karis 2014; Yang and others 2009, "Amortized Supersampling" (fewer readings of a moved history) |
| Stochastic patterns | The band's dither, the splats' keep and the alpha test's cutoff take a hash that changes with the frame, so they resolve to coverage instead of a fixed pattern. | Wyman and McGuire 2017, "Hashed Alpha Testing" |
| Render scale | A setting: draw at a fraction of the surface (first tried at two thirds on dense screens) and let the same pass fill the full-size history. Triangle count follows the error in pixels, so this cuts triangles as well as fragments. Kept only if the measured image holds. | Karis 2014; shipped as temporal upsampling in several engines |
| Self-test and stills | The jitter sequence is fixed and restarts, so the self-test stays reproducible; `--frame` accumulates 16 frames. | |
| Browser | Core WebGPU only. | |

Checks:

1. Still camera, 16 frames: the difference from a 4x4 supersampled reference is at most half the one-sample frame's, in both bench views and a single tree against the sky.
2. A slow pan and a walk through the forest (fixed paths): per-pixel brightness change between consecutive frames, after reprojection, falls by at least three times in the canopy against anti-aliasing off; no trails behind trunks against the sky.
3. A camera cut: the first frame equals the unfiltered frame.
4. Sharpness: the accumulated still keeps at least 80% of the reference's high-frequency energy.
5. Cost: at most 0.5 ms at 1920x1080 and 1.2 ms at 3024x1964; memory stated.
6. With it on: foliage error at 2 pixels and render scale at two thirds, each with frame time, triangles and the image difference from full quality.
7. The self-test passes unchanged in count on all three backends, with new lines for 1 and 3.

### Results of part 3: temporal anti-aliasing and render scale (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Built as designed**: 8 Halton offsets less their mean on every rasterising pass, the occlusion pyramid drawn and tested under the same jitter, the sky and the shadow cascades given the unjittered view; a resolve pass after shading that reprojects from depth, reads an rgba16f history at output size with a 5-tap Catmull-Rom filter, and blends 0.1 in compressed light; the alpha test's cutoff, the band's dither and the splats' keep vary by frame; `--frame` accumulates 16 frames. A game sees `renderer.smoothing.on`, `renderer.smoothing.scale` (null: automatic) and `renderer.smoothing.cut()`; the sample takes `--without taa`, `--scale F`, `--reference`, `--sequence N --move DX,DY,DZ,TURN`.
- **Departures**: the history is clipped to the 3x3 neighbourhood's range in YCoCg and while things move to two sigmas about its mean instead (one sigma on a still camera kept 51% of the reference's high-frequency energy, the range alone 93 to 94%; one sigma on the move flickered in thin grass, and boxes of 17 or 25 samples gave leaves that pass others ragged edges). Render scale is automatic: two thirds above 4 million output pixels, 1 otherwise.
- **Checks**: still camera against a 4x4 supersampled reference, error ratio to no anti-aliasing 0.35 / 0.39 / 0.55 in views 0 to 2 (bound 0.5: **view 2 misses**, at leaf edges against the sky, where blending compressed light differs from the reference's displayed values); a pan steadies 2.97 times (**3 asked**); after a cut 0 pixels carry the old view; sharpness 93 to 94% still, **41 to 46% while moving** (80% asked: the history is resampled every frame); no trails seen in a 3.7 pixel a frame pan.
- **Foliage error 2** holds with anti-aliasing on the stand-ins (canopy brightness within 1%, detail 97%, triangles 3.96 / 8.36 / 1.41 M against 5.30 / 9.37 / 1.47 M) and is now the sample's default for them; the scanned meshes stay at 1.5, not measured at 2.
- Six new self-test lines, each failed under a deliberate break; the lines that compare exact pixels run with anti-aliasing off. Two breaks were not caught: testing occlusion with the unjittered matrix, and a cut that resets only the frame index.
- **Merged onto shadows** (rerun): cascades are fitted to the unjittered view; the shadow filter's disc turns each frame and counts the scene's pixels; the shadow test draws without anti-aliasing and the anti-aliasing test without shadows; the desktop self-test may run 2000 frames. Engine tests 49 of 49 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 331, 331 and 330 lines, none failing, and with scanned assets 331, 330 and 329; Vulkan's validation layer loaded and silent; the browser 628 lines with and without compressed textures. Frames looked at: views 0 and 1 at noon and view 1 at 07:00, shadows where they belong, edges smooth, shadowed ground near black.
- **Clean benchmarks of the merged tree** (rerun; Metal, idle GPU, median of 3, GPU ms, views 0 / 1 / 2; every run within 0.3 ms of its median but two of 1.2 and 0.5):

| Build, size | Shadows and anti-aliasing | Without shadows | Without anti-aliasing | Scale two thirds | Scale 1 |
|---|---|---|---|---|---|
| Default, 1920x1080 | 13.9 / 12.0 / 4.7 | 13.3 / 11.5 / 4.3 | 13.2 / 10.9 / 4.0 | 7.7 / 8.2 / 3.1 | as the first column |
| Default, 3024x1964 | 19.0 / 14.9 / 6.7 (two thirds, automatic) | 18.3 / 14.4 / 6.3 | 34.5 / 19.1 / 8.6 | as the first column | 36.7 / 21.9 / 10.6 |
| Scanned, 1920x1080 | 12.0 / 23.0 / 5.0 | | | 6.8 / 13.0 / 3.5 | as the first column |
| Scanned, 3024x1964 | 16.6 / 28.8 / 7.1 (two thirds, automatic) | | | as the first column | |

- **Against the targets** (7 to 8 ms at 1920x1080, 16.7 ms at 3024x1964): cached shadows cost 0.3 to 0.7 ms and anti-aliasing 0.7 to 1.2 ms at 1920x1080. At 3024x1964 the default build misses in view 0 (19.0) and the scanned build in view 1 (28.8). At 1920x1080 only the hilltop is inside at scale 1; at two thirds the default build is at 7.7 / 8.2 and the scanned forest at 13.0. **The scanned forest view is the worst case: its first visibility pass draws 15.4 million triangles for 2 million pixels** (the stand-ins 7.2 million), which is what has to come down next.

## Milestone 6 plan: large worlds

Done when: an 8 km by 8 km terrain with one million placed trees, rocks and shrubs is generated at build time, drawn from the ground and from the air, and its placement data is loaded and released by region as the camera moves, with the checks below passing. Trees beyond the range that clusters can carry are not drawn yet; they arrive with milestones 7 and 8.

### Design

| Topic | Choice |
|---|---|
| Where the world comes from | A world bake tool, run by the project's build, writes everything ahead of time; nothing is generated while the game runs. The engine this project follows worked the same way with an external terrain tool: precomputed height, colour and density maps, and placement points saved in a simple binary format. |
| Interface | The tool's input is a set of maps (height, and one density map per kind of object) plus placement rules. The sample's generator is one producer of those maps; an external tool or real elevation data is another. |
| Sample terrain | Layered noise shaped into rolling hills, then eroded by simulated water, at 2 m a sample (4096 by 4096, 16 bits). Water flow gives a stream valley, kept for milestone 13, and a moisture map. |
| Sample placement | Density maps from slope, height, moisture and noise: forest on the hills, open meadow with single trees, nothing on steep ground or in the stream. Points are drawn from the density with a minimum spacing per kind, then given scale and rotation. One million trees in total. |
| Regions | A square grid (256 m to a side, so 1,024 regions). Each region is one file: its instances grouped by mesh, and its bounds. |
| Streaming | Regions within a radius of the camera are loaded on a worker thread and uploaded into fixed-size slots of one instance buffer; regions that fall outside are released. The radius is the range clusters are drawn at. |
| Selection | Unchanged from milestone 3: one pass over the loaded instances. Culling whole regions before their instances is added if measurement shows the pass over loaded instances costs enough to matter. |
| Terrain drawing | A quadtree of square patches chosen by distance, all drawn as instances of one grid mesh whose heights come from the height texture, with vertices blended between levels so no cracks or pops appear (Strugar 2009, "Continuous Distance-Dependent Level of Detail for Rendering Heightmaps"). The trial compares this against baking terrain tiles into clusters like any other mesh. |
| Terrain material | Ground textures from milestone 5 blended by slope, height and the masks. |
| Height on the CPU | The height map stays in memory so the camera and anything else can ask for the ground height. |
| Browser | A smaller world (2 km by 2 km), embedded, with the same code. |

### Checks

1. In `zig build test`: the generator gives identical bytes for the same seed; no instance stands on ground steeper than its rule allows or in the stream; the instance count is one million; a region file survives a round trip; the CPU height query matches the map.
2. Terrain: from fixed cameras, with only terrain drawn, no pixel below the horizon is left at the clear depth (no cracks or holes), and the triangles drawn stay under a stated bound.
3. Instances stand on the ground: each instance's height matches the terrain under it.
4. Streaming, on a scripted flight across the world: loaded regions and memory stay under stated bounds, every region inside the radius is loaded within a stated number of frames, and no frame exceeds a stated time because of loading.
5. The GPU pair counts still equal the CPU reference on the loaded set.
6. `--bench --size` at both target sizes from the ground and from the air, on Metal and Vulkan.
7. Frames from the ground, from a hilltop and from the air are read back and looked at.

### Trial

- The generator, run on the CPU alone: time to build, and shaded images of the height map, each density map and the placement, to judge whether it reads as hills, meadow, forest and a stream.
- Terrain drawing on Metal at both target sizes: patch quadtree against baked clusters.
- How long loading and uploading one region takes, to size the per-frame budget.

Out of scope: drawing the far forest (milestones 7 and 8), grass (11), water (13), cliffs and overhangs, editing the world at run time.

### Trial results: the generator

A CPU-only prototype, outside the repo, of everything the world bake tool writes. From its report; the images were looked at, the numbers were not rerun.

| Question | Result |
|---|---|
| Erosion method | Uplift against stream-power erosion with hillslope diffusion (Braun and Willett 2013; Cordonnier et al. 2016), on a 16 m grid with a margin outside the world, upsampled to 2 m with a cubic B-spline plus small detail noise. The noise is the uplift, not the terrain. Eroding a noise terrain directly gave flat lake plains and straight streams; droplet erosion was skipped because it streaks and is hard to make deterministic in parallel. |
| Determinism | Debug, ReleaseSafe and ReleaseFast give the same SHA-256 over all outputs. Only +, -, *, /, sqrt, floor and round reach the outputs; random values are hashes of seed and cell; threads write disjoint rows. Not checked: other thread counts, other seeds, x86. |
| Time and memory | 9 s in ReleaseFast on 10 cores (erosion 3.9 s, flow 1.9 s, placement 2.3 s), 63 s in Debug, 1.07 GB peak. The build runs it in a release mode. |
| Terrain | 110 to 383 m; 70% of the ground under 10 degrees, the rest under 25. |
| Stream | The largest drainage path and its three largest tributaries, smoothed, with a bed that never rises downstream, a carved channel 1 to 4.4 m wide and a flattened valley floor; saved as polylines for milestone 13. |
| Density maps | Six (broadleaf, conifer, shrub, rock, grass, flowers), 2048 by 2048 at 4 m, 8 bits. |
| Placement | One blue-noise layer of tree candidates at 3.6 m spacing; each gets the key u / density and the million smallest keys are kept, which hits the count exactly. 596,113 broadleaf, 403,887 conifer, 835,006 shrubs, 13,369 rocks. Mean nearest trunk inside forest 4.0 m. 44% of the world is forest. |
| Regions | 1,024 files of 256 m, a 48-byte header and 32-byte instances grouped by kind; median 2,220 instances, densest 4,036; 59 MB in total. |

Software-rendered views read as the target: forested hills fading into haze, a meadow valley with single trees, a stream with shrubs and rocks along it.

To fix when it moves into the sample: forest edges follow slope contours too closely and clearings are round blobs (add valley distance, aspect and a coarser warped noise); nothing is steeper than 25 degrees, so add some outcrops for rocks and conifers; conifers and broadleaf mix grain by grain where they should form stands; flatten the floors of all larger valleys; free the flow arrays before placement to cut peak memory. Density of instances per region sets the streaming budget: about 4,000 instances, 128 KB, for the densest region.

### Results: the world bake tool (14 December 2026, Apple Silicon Mac)

The generator is in the sample as `examples/forest/tools/world/` (standard library only). `zig build world` runs it into the build cache with `-Dworld-seed` and `-Dworld-size`; `zig build test` in the sample runs its tests in Debug and ReleaseFast. Tests and the full-size run through the build were rerun at integration and the images looked at; the other numbers are from the writer's report.

| Item | Result |
|---|---|
| Files | `index.bin` (seed, sizes, map names, kind names, totals; readers take names and sizes from it), `height.r16` (4096 by 4096 at 2 m, 16-bit, 0.01 m steps), seven 8-bit maps at 4 m (six densities and moisture), `stream.bin` (polylines with bed height and half width), `regions/rZZ_XX.bin` (version 2: header, per-kind counts, 32-byte instances grouped by kind). Each layout is written at the top of the file that reads and writes it. 128 MB in total for the 8 km world. |
| Counts, seed 1 | 1,000,000 trees exactly (745,645 broadleaf, 254,355 conifer), 777,283 shrubs, 230,095 rocks. Densest region 4,883 instances. |
| Time and memory | 11.8 s in ReleaseFast on 10 cores, 693 MB peak (was 1.07 GB). |
| Determinism | The same hash over every output in Debug, ReleaseSafe and ReleaseFast, and at 1, 3 and 10 threads. A stored hash of a 1 km world is tested in both modes, which CI runs on Linux and Windows. |
| Fixed from the trial | Forest edges cross the contours and clearings are lobed (forest share calibrated to 42%); conifers stand in patches on higher, steeper, north-facing ground at 25% of trees; crags, outcrops and harder rock give ground over 40 degrees; valley floors are flattened along every larger channel; flower drifts reach 150 m and more. |
| Browser world | `-Dworld-size=2048`: 1.0 s, 45 MB, reads as hills, forest, meadow and one stream. |

Still artificial, to revisit when the engine draws it: crag faces in a patch run parallel and look like combs from above; flattened valley floors cut narrow treeless lanes through forest; ground over 25 degrees is only about 2% of the world; shrubs scatter evenly over meadows.

For the engine side: steep crag faces need a rock blend in the terrain material; the streaming budget is sized for 4,900 instances a region; the height map's last row and column sit one sample short of the far edge, so queries clamp as `Ground.height` does.

### Trial results: terrain drawing (Metal, M1 Pro, 14 December 2026)

Throwaway code outside the repo, on the generated 8 km world, from three cameras (ground, hilltop, air). From the trial's report; the frames were looked at, the numbers were not rerun. Other work shared the GPU, so trust the ranking more than the milliseconds.

| | Patch quadtree, 32 by 32 quads, first range 900 m | Baked clusters, 256 m tiles, 1 pixel |
|---|---|---|
| GPU time, 1920x1080 | 1.0 to 1.5 ms | 1.9 to 2.6 ms, of which selection is about 1.1 ms |
| GPU time, 3024x1964 | 1.4 to 2.1 ms | 2.2 to 3.1 ms |
| Triangles | 0.96 to 1.2 million, one instanced draw of 450 to 590 patches | 0.26 to 0.61 million |
| CPU selection | 0.15 to 0.2 ms | none (on the GPU) |
| Error at 1920x1080 | 99.9% of samples under 0.95 pixels; worst 2.7 pixels, at crags | worst 1.4 pixels |
| Moving 500 m | largest change of any vertex per step 0.02 pixels: morphing, no pops | pops of up to 0.8 pixels |
| Memory and disk | 32 MB height texture, no bake, nothing new on disk | 1.37 GB on disk and about 1.4 GB on the GPU |
| Holes | none | none with tile borders locked; real cracks without |

**The patch quadtree is chosen**, as planned: seven levels, ranges doubling from 900 m, morphing over the last third of each range, level-0 quads of 2 m, normals by central differences of the height texture in the fragment shader (no normal map, and lighting does not change as geometry morphs). Patches of 64 by 64 quads gave the same error and were 15 to 50% slower. A first range of 2000 m brings the worst error under 1.4 pixels for 2.5 to 4.4 ms, which is not worth it. At 3024x1964 the same ranges give about 1.8 times the error in pixels; the range scales with the projection if that shows.

What the engine needs: an `r16_unorm` texture format on all three backends; a shared terrain shader file (height and normal lookups that match the CPU height query); per-frame patch selection on the CPU over a min/max height pyramid built at load, writing 16 bytes a patch; one instanced draw with no vertex buffer.

Loading one region file and copying it into a GPU buffer takes 0.02 ms warm and 0.1 to 0.2 ms cold at the median, with a worst case near 10 ms cold, so reading belongs on a worker thread and the upload itself needs no budget.

The frames showed the generator's crags as parallel terraces from the air. Their levels now come mostly from noise instead of height, which breaks them into irregular clusters of short faces; judged from the relief image only, to be looked at again once the engine draws the terrain.

### Results: world formats, ground height and region loading (14 December 2026)

The CPU side of this milestone is in `src/world/`. Tests, both builds, the self-test on Metal, Vulkan and in headless Chrome, and the bench (draw counts unchanged) were rerun at integration; timings are from the writer's report.

| Item | Result |
|---|---|
| Formats | The engine owns them (`src/world/format.zig`, a module the generator imports): strict readers with named errors and the writers. `index.bin` is version 2: it gained the instance count of the densest region, so slots can be sized without opening every region file. |
| A game writes | `.world` and `.web_world` folders in `addGame`; `app.openWorld(radius)`; `world.update(camera)` each frame; `world.ground.height(x, z)`. Desktop installs the folder beside the executable; the browser build embeds the index, heights and regions. |
| Ground | Heights decoded to 32-bit floats (64 MB for the 8 km world), bilinear and clamped; the generator uses the same code, so instances sit on it to the bit. |
| Loading | One worker thread reads and checks region files into fixed slots of one instance array (40 slots of 4,928 instances, 6.2 MB, at a 512 m radius); the main thread never reads the disk. 32 m of hysteresis; nearest first; at most 4 regions made visible per update. Each update reports the slots that changed, for the renderer to upload. |
| Checks | Readers round-trip and reject every corruption tried with its named error. On a scripted flight (3,336 updates, from files and from memory) every region in range loaded within 6 updates, nothing stayed loaded out of range, slots never exceeded the bound, loaded instances equalled the files, and sitting on a border caused no changes. 50 runs under the thread sanitizer and 200 in ReleaseSafe were clean. |
| Timings | One region read, checked and copied: 21 microseconds warm, 179 at first read (worst 1.8 ms). `update` with nothing to do: 0.08 microseconds; when showing regions: under 12. A fresh view at 512 m fills in 5 updates. |

Left for the next step of this milestone: the renderer's instance buffer mirroring the slots, kinds mapped to baked meshes, and terrain drawing. Not checked: truly cold disk reads; the browser path beyond loading and drawing without errors.

### Results: the world drawn (14 December 2026, Apple Silicon Mac)

Milestone 6 is done: the sample is now the generated world. Rerun at integration on merged `main` unless marked as from a writer's report.

| Check | Result |
|---|---|
| 1. Tests | `zig build test` passes at the root and in the sample. |
| Self-test | 115 of 115 lines pass on Metal and Vulkan at 1280x720, 1920x1080 and 3024x1964 (5 runs each); 97 of 97 in headless Chrome on the 2 km world (3 runs). From the writer's report: the Vulkan validation layer is silent over a self-test and a bench. |
| 2. Terrain holes | From a ground, a hilltop and an air camera, no pixel whose ray dips below the ground is left at the clear depth; 2.2 to 2.6 million terrain triangles at 3024x1964 against a bound of 9.9 million. |
| 3. Instances on the ground | All 30,752 loaded instances' stored heights equal the CPU ground height to the bit; the GPU's ground under them is within 0.03 mm. Height recovered from depth is within 1.1 mm of the CPU's. |
| No pops | Walking 500 m in 2 m steps, drawn terrain at 1,000 fixed points moves at most 0.007 pixels in a step (CPU mirror of the vertex morph). |
| 4, 5. Streaming | On a scripted flight the GPU pair counts match the CPU reference over the loaded set within 0.01% (563,204 against 563,203), and no pair names an instance from a released slot. The 0.01% allows for rounding kilometres from the origin flipping a few clusters at the threshold. |
| Deliberate breaks | From the writer's report: morph off in the shader, morph off in the CPU mirror, wrong kind-to-mesh entry, a slot uploaded one instance off, released slots not re-uploaded, height texel off by one: each fails at least one line. |
| 7. Frames | Looked at from the air, the ground inside the forest and a meadow: forest, shrubs, boulders, meadow, stream valley and crags under the real sky. Flaws below. |

`--bench` in the 8 km world, offscreen, GPU time per frame, median of 3, from the writer's report with every kind drawn as the tree. Single runs at integration with the four real meshes, while other work used the GPU, gave the same pair counts within 2% and times from the same to three times these. View 0 looks across forest and meadow from 150 m up; view 1 stands at eye height in dense forest. Clusters draw to 512 m.

| | View 0, 1920x1080 | View 1, 1920x1080 | View 0, 3024x1964 | View 1, 3024x1964 |
|---|---|---|---|---|
| Metal | 24.6 ms | 106.2 ms | 72.8 ms | 257.6 ms |
| Vulkan | 24.5 ms | 106.9 ms | 72.9 ms | 258.2 ms |
| Cluster pairs | 204 k | 759 k | 523 k | 1.56 M |
| Triangles | 16 M | 67 M | 41 M | 141 M |
| Loaded instances | 35,989 | 52,383 | 35,989 | 52,383 |

Draw radius, Metal, view 0 then view 1 at 1920x1080: 256 m 11.8 and 94.0 ms; 512 m 24.6 and 106.2 ms; 768 m 34.2 and 114.5 ms.

What was learned:

- **The target is 13 to 15 times away in the forest.** View 1 draws 67 million triangles for a 2 million pixel frame, and most of its pairs come from trees within 256 m. Terrain, sky, resolve and tone together cost about 1 ms at 1920x1080 and 2 ms at 3024x1964. Closing the gap is the job of occlusion culling (milestone 4), a coarser error threshold on dense screens (part 3 of milestone 5) and the far field (milestones 7 and 8), in that order of expected gain inside a forest.
- **Height texture is `r16_uint`**, read with `Load` and interpolated by hand in the same arithmetic as the CPU. `r16unorm` needs an optional feature in Chrome.
- **Terrain ranges scale with the projection**, so the error in pixels is the same at both sizes. Seven levels at 8 km, five at 2 km, at most 8,192 patches.
- **A game writes** `app.drawWorld(.{ .kinds = ..., .ground = ... })` mapping each kind's name to a baked mesh; `render` then updates the world and uploads changed slots itself. The sample maps broadleaf, conifer, shrub and rock to four generated stand-in meshes, or to local downloads with `-Dassets=<folder>`.
- **`--frame FILE.ppm`** draws one view offscreen and writes the frame read back from the GPU, with `--view`, `--look`, `--time` and `--size`.
- **`--show TYPE,TYPE`** with `--frame` draws one part of the picture in its place, a file for each type: `picture`, `plain` (scene light before the print), `colour` (the materials' own), `normals`, `roughness`, `depth`, `clay` (everything grey under the scene's light), `direct`, `indirect` and `cascades`. With a photograph beside them they tell a wrong material from wrong light: set the colour right first, then the light, and the print last.
- **The browser build's stack is 8 MB.** The default megabyte overflowed in the Debug self-test once the sky and the world were both in it.
- The browser download is 101 MB, because every mesh and the 2 km world are embedded.

Open flaws, each with the milestone that owns it:

- Forest ends at the 512 m draw radius; beyond it hills show bare forest floor (7 and 8).
- The ground is flat colour from the maps, with no texture or detail (ground textures; grass in 11).
- No shadows, so the forest floor is as bright as the meadow (9).
- The real fir and shrub from the local downloads are sparse at distance, by the content writer's account.
- Vulkan's frame of view 0 looks the same as Metal's: 7,129 of 2.07 million pixels differ, 1,005 by more than 8 of 255.
- Not checked: flying with a keyboard and mouse, cold disk reads, frames from the browser.

### Results: textured ground layers (19 December 2026, Apple Silicon Mac)

- **Interface**: a game lists 1 to 8 ground sets in `addGame` (`.ground`: base colour, normal, roughness and height images, the metres one repeat covers, an optional mean colour the bake scales the surface to) and names each with a weight map of the world in `drawWorld`. The sample's world tool writes the five maps (litter, meadow, moss, rock, pebbles); the rules that were in the terrain shader are now in the tool, with a test.
- **A ground set is a baked mesh holding one tile**: base colour BC7 with height in its alpha, normal BC5, roughness BC7; no new file format.
- **Shader**: per pixel the three strongest layers, less the fourth's weight so the result does not depend on layer order; blended by height near, by plain weight far; a second projection on steep ground; a second repeat 4.37 times larger and turned takes over as the first shrinks from 128 to 24 pixels, then fades to the layer's mean. Mip levels come from the view ray and the smooth normal: hardware derivatives broke at patch edges.
- **With `-Dassets`** five of the six 4K ground scans are used at 2048 (about 1 mm a texel; 16.8 MB and 4.6 s a set, against 67 MB at 4096), scaled to the stand-ins' mean colours so the hills keep their look from afar. The sixth scan is an atlas of grass blades, not a tile.
- **Cost, from the writer's interleaved medians on a shared GPU**: the resolve and terrain pass at 1920x1080 goes 1.66 to 1.99 ms in view 0, 1.20 to 1.48 in view 1 and 0.82 to 1.35 on the hilltop; at 3024x1964 2.13 to 3.50 on the hilltop. Up to 48 texture fetches a pixel near, 18 far. Memory: 80 MiB of ground textures with scans (5 with stand-ins), a 42.7 MiB weights texture for the 8 km world (the old maps took 21.3).
- **Self-test**: five new lines (a far layer against its mean, weights that do not add to one, layer order, seams at patch edges and repeats), each seen to fail under a deliberate break; one break (dropping the per-step divisions) is not caught.
- **Found on the merged tree**: the browser trapped at start: the new self-test multiplied past 32 bits, which wasm's `usize` is; fixed.
- **Lost**: the old meadow's dry-to-lush and flower tints; one meadow layer now.
- Rerun on the merged tree: engine tests 43 of 43 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 309, 309 and 307 lines, none failing; the browser 584 lines with and without compressed textures; with scanned assets 4 lines fail, the far-field ones of milestone 7's fix round. In the frames the forest floor is scanned litter and roots; the meadow from the air is close to before.
- **Vulkan's validation layer had never been loading**: the installed manifest names its library by a relative path that fails. Every earlier "validation layer silent" line in this plan checked nothing. Run with a manifest carrying the absolute path, and the loader's log confirming the load, this tree's self-test prints no validation message.

### Results: trees placed without rows (19 December 2026, Apple Silicon Mac)

- **Cause, measured**: the sampler threw darts cell by cell in nine fixed phases; the first phase's darts sit three cells apart and never conflict, so it laid a jittered lattice of 7.64 m pitch that the later phases filled around. The structure factor in a 200 m window of dense forest peaked at 33 on the diagonals (wavelength 5.4 m) against 1.3 to 5 elsewhere; 60% of trees had their nearest neighbour between 3.6 and 4.0 m; sizes ran only 0.87 to 1.13 and every tree stood upright.
- **Now**: candidates are a Poisson process, each with a radius and a random priority, kept unless a kept one is closer than the two radii added; decided in rounds so the result is that of one dart at a time on any thread count (Blelloch, Fineman and Shun 2012). A tree's spacing is 1.6 m times its scale; sizes come from stands 15 to 60 m across with a spread inside each and 4% large old trees, older stands holding fewer trees (self-thinning, Yoda 1963); a noise field opens gaps 10 to 30 m across; every instance leans a little (broadleaves up to 5 degrees). Sizes now run 0.74 to 1.77.
- **Kept**: exactly 1,000,000 trees; shrubs -0.7%, rocks -2.0%; the generator's time (about 12 s) and memory; determinism across 1, 3 and 10 threads and both optimisation modes. Only the stored world hash changed. A new test fails on the old placement (pair directions near grid lines 1.110 of isotropic against a bound of 0.95 to 1.05; size spread 1.30 against 1.4).
- Rerun on the merged tree: engine tests 43 of 43 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 315, 315 and 314 lines, none failing; Vulkan's validation layer loaded and silent; the browser 596 lines with and without compressed textures. In the frames of view 1 the rows are gone: trunks stand irregularly, at different sizes.
- **Open**: with scanned assets at 3024x1964 one more line fails beside the four far-field ones: over the self-test's shots 18,622 far instances are culled where the reference finds 38,922 hidden, under the half the line asks for (47.8%). It passes at the other sizes and with the default assets. To be looked at with the voxel fix round's merge.

## Milestone 4 plan: occlusion culling

Built after milestone 6, so it is tested where it matters: at ground level inside a forest on hilly terrain.

Done when: instances and clusters hidden behind nearer geometry and behind hills are skipped, the image is unchanged, and GPU time in a ground-level forest view drops by a measured amount.

### Design

| Topic | Choice |
|---|---|
| Method | Two passes, as in Haar and Aaltonen 2015 and Nanite. Pass one draws what was visible last frame. A depth pyramid is built from that depth. Pass two tests everything else against the pyramid and draws what passes. Nothing visible is ever missed, because the test in pass two uses this frame's depth. |
| Depth pyramid | Each level keeps the farthest depth of the four texels below it (the smallest value, since depth is reversed). Built in a compute pass per level. |
| What is tested | An instance's bounding sphere first, then each selected cluster's sphere, each against the pyramid level where the sphere covers about two by two texels. |
| Visible last frame | One bit per instance and per cluster pair, written by this frame's selection and read by the next. |
| Terrain | Drawn in pass one always, so hills hide the forest behind them from the first frame. Terrain patches are themselves tested in pass two only if measurement shows a gain. |
| Per-cluster rejection | Frustum test per cluster, and a normal-cone back-face test for clusters of one-sided materials. |
| Browser | The same passes if they fit WebGPU's limits; otherwise the browser keeps frustum culling only. |

### Checks

1. For fixed cameras, the frame with occlusion culling on equals the frame with it off, pixel for pixel, on the first frame after a camera cut and on later frames.
2. A CPU reference: every cluster pair the reference marks as visible, by rasterising bounding spheres against the read-back depth, is in the GPU's drawn set.
3. Drawn triangles and GPU time, with culling on and off, from the ground inside the forest, from a hilltop and from the air, at both target sizes.
4. A camera that turns quickly and one that passes through a trunk show no missing geometry in read-back frames.
5. The old checks still pass.

Out of scope: occlusion from the voxel far field and proxies (their milestones add themselves to pass one), and software occluders.

### Results (14 December 2026, Apple Silicon Mac)

Built as designed, with one simplification: nothing records what was visible last frame. Pass one tests each instance's sphere, then each selected cluster's sphere, against last frame's pyramid seen with last frame's camera; what that hides goes to a retest list, which pass two tests against this frame's pyramid. Only the pyramid survives a frame and it can only cause a retest, so camera cuts and reused streaming slots cannot hide anything. The pyramid is a storage buffer of floats holding every level, each texel the farthest depth. Terrain now writes its depth and an id in the first visibility pass and is shaded in the forward pass. Clusters get a tight sphere and a normal cone at load; the baked format is unchanged.

GPU ms per frame in the forest sample, before and after, median of 3 from the writer and rerun once more on the merged tree:

| View, size | Before | After | Pairs before, after | Triangles before, after |
|---|---|---|---|---|
| 150 m above ground, 1920x1080 | 26.3 | 25.3 | 204 k, 189 k | 15.6 M, 14.6 M |
| In dense forest, 1920x1080 | 112.7 | 25.9 | 743 k, 209 k | 65.6 M, 19.2 M |
| 150 m above ground, 3024x1964 | 90.3 | 76.9 | 522 k, 476 k | 41.6 M, 38.2 M |
| In dense forest, 3024x1964 | 269.6 | 45.5 | 1.54 M, 314 k | 140 M, 30 M |

- **The targets are not met**: 7 to 8 ms at 1920x1080 and 16.7 ms at 3024x1964. The dense view is 4 to 6 times faster and still three times over; the view from above gains nothing, because little in it is hidden.
- **Leaves do the occluding.** A pyramid built from terrain and opaque surfaces only leaves the dense view at 84 ms; from everything, 26 ms.
- **The dense view is bound by alpha-tested overdraw, not triangles**: at 1.5 pixels of error its triangles fall from 19.2 M to 12.3 M and the time stays at 26 ms; the first visibility pass is 23.7 of it. Layers of leaf cards that discard pixels defeat the GPU's own hidden-surface removal. The view from above is bound by triangles, about 7 a pixel.
- **The test is conservative**: a CPU reference finds 20 to 55% of the drawn pairs truly unhidden. A finer test (one level lower, four by four texels) is the next step if occlusion is worked on again.
- **By part** at 1920x1080 in the dense view: without cluster occlusion 68 ms; without instance occlusion 26.4 (no change on top of clusters); without the cluster frustum test 27.8; normal cones cull 5 pairs. Selection with 32 threads sharing an instance's clusters costs 1.1 ms where one thread an instance cost 14.6.
- **Error threshold**, measured and not shipped, 1 then 1.5 then 2 pixels: above ground 25.8, 21.3, 15.8 ms at 1920x1080 and 80.4, 35.8, 24.6 at 3024x1964; dense forest 26.6, 26.1, 20.3 and 50.2, 34.1, 28.1. At 2 pixels the view from above is barely distinguishable in stills.
- **What will close the gap**, in order: the voxel form for leaves at range (milestone 7) with an earlier switch than 32 pixels where frames allow; the error threshold on dense screens with anti-aliasing to hide it; proxies beyond 1 km (milestone 8).
- **Checks**: the self-test grows from 115 to 239 lines. Culling on equals culling off within 2 pixels on the first frame after a cut and the next, in the self-test forest and the world; a CPU reference that tests spheres against read-back depth finds no undrawn visible pair in 14 cases; eight quarter turns and a walk through a trunk; streaming flights with slot reuse. Five deliberate breaks fail 9 to 51 lines each.
- **Interface**: a `depth32_float` texture may be sampled; a `greater_equal` compare; optional per-pass GPU times (Metal only, null elsewhere).
- Rerun on the merged tree: engine and sample tests pass; 239 of 239 lines on Metal and Vulkan, 2 runs each at three sizes; Vulkan under the validation layer exits 0 with 239 lines and no message; the browser self-test passes twice. Vulkan at 1920x1080: 24.7 and 25.5 ms with the same pair counts to within 0.2%.
- Not checked: motion; any Linux, Windows or discrete GPU run beyond CI; the browser's frame rate.

### Trial: the cost of near and mid foliage (Metal, M1 Pro, 14 December 2026; from the trial's report)

Measured with fragment and triangle counters in a scratch copy, the GPU shared with other work throughout (smallest of 3 interleaved runs; the 3024x1964 timings are unreliable).

- **Both bench views are bound by triangles**, at about 1.0 to 1.2 ms a million at 1920x1080. In the dense forest 19.2 M triangles are drawn and 2.1% reach a pixel: 12.8 triangles per visible mesh pixel, half of them under a pixel, and the 16 to 64 m bands hold 64% of them. From above, the 256 to 512 m band holds 10.6 M of 14.6 M triangles for trees 22 to 44 pixels tall. Canopies have gaps, so they never fill the depth pyramid.
- **The alpha test costs 4 to 6 ms at 1920x1080** and discards only 0.7 to 2.2% of what it shades: the generated broadleaf's and shrub's leaf alpha matches their leaf polygons exactly.
- **Simplification does work on leaf cards**, but only through border dilation (without it covered area falls to 14 to 27% below 256 pixels). The scanned fir keeps only 30 to 45% of its covered area at 64 to 128 pixels.

| Change | Dense forest, 1920x1080 | Above ground, 1920x1080 | Image difference of 255 | Needs |
|---|---|---|---|---|
| As merged | 27.2 ms | 27.0 ms | | |
| A material whose alpha passes over at least 99.5% of its triangle area is baked opaque | 22.8 | 20.8 | 0.07 to 0.14 | Bake only |
| and leaf clusters drawn at 1.5 pixels of error | 17.4 | 12.4 | 1.4 and 4.8 | Bake only (scale leaf-material cluster errors) |
| and 2 pixels | 13.3 | 9.1 | 2.8 and 5.8 | Temporal anti-aliasing to hide it |

- **Rejected by measurement**: a depth-only pass before the ids (+15 ms), reordering the lists, front-to-back buckets in selection, alpha test at a low mip, meshoptimizer's prune and sloppy options, a whole-tree triangle budget (near leaves turn into triangles), hash-based card thinning.
- **What a cheap tree is**: leaves as opaque leaf-shaped polygons at least about 25 cm long, alpha cards only where the alpha really cuts; wood under a third of the triangles (8 to 12 sides on the trunk, 3 on twigs, ring spacing scaled with radius); coverage-preserving alpha mips for needles. The generated broadleaf spends 362 k of its 658 k triangles on wood, with a trunk ring every 5 cm.
- **Not reached**: about 4 ms for the near and mid field needs about 3 M foliage triangles a frame; no bake setting tried gets there without visible loss. Temporal anti-aliasing is needed regardless: at 1 pixel the canopy is already pixel-level noise.
- Checks for the bake change: drawn triangles and time fall as in the table with a mean difference under 0.2 of 255; every material that keeps its alpha test discards at least 1% of what it shades; at 1.5 pixels the near-leaf close-ups are unchanged; the bake reports covered area per level and warns under 85%.

### Results: the bake's foliage changes (19 December 2026, Apple Silicon Mac)

- **Alpha test dropped**: per alpha-tested material the bake measures the share of its full-detail area whose texture alpha passes; at 99.5% or more it is baked without the test. A two-sided one keeps its cutoff negated in the file, which nothing discards on and the lighting still reads as foliage, so light keeps passing through the leaf; the first version wrote 0 and the canopy went dark (mean difference 3 to 9 of 255). Geometry leaves, as the converted oak and hazel have, pass 100% and leave the alpha-tested lists.
- **`foliage_error`** (`MeshSource.foliage_error`, `--foliage-error`, default 1.5): a foliage material's stored cluster errors are divided by it. The bake builds each material's hierarchy on its own with the seams locked, so parents still carry at least their children's error; a test checks it. At 1 the bytes are as before (pinned hash). Close-ups are byte-identical at 1.5.
- **Covered area per level** is printed for alpha-tested and foliage materials, with a warning under 85%: the scanned fir's twigs fall to 56 to 81% over levels 1 to 9 and the scanned shrub to 55% (the alpha test eats thin needles as they are simplified); the stand-ins grow to 126 to 200%. Not fixed here: alpha mips that keep coverage.
- **Foliage** is a material two-sided and alpha-tested in the file; two-sided alone is not (scanned bark and rock are marked two-sided).
- **Stand-ins as cheap trees**: broadleaf 658 k to 104 k triangles, fir 126 k to 70 k, shrub 100 k to 9 k, wood at 21 to 34%. The shrub is visibly coarse from close.
- **Frame time, Metal, from the writer's one quiet round** (others' GPU use 0 to 9% before each run; not a median, to be measured again on an idle machine): at 1920x1080 view 0 32.8 to 22.2 ms, view 1 28.4 to 12.3, view 2 3.8 to 3.6; at 3024x1964 view 1 53.9 to 19.7 and view 2 9.8 to 7.7. Triangles drawn at 1080p: view 0 8.2 M to 3.8 M, view 1 19.6 M to 8.6 M. The dropped alpha test and the 1.5 error each gave less than the trial predicted (about 1 to 5 ms each); the stand-ins gave the rest.
- Rerun on the merged tree with the lighting fix: engine tests 41 of 41 steps, sample tests 7 of 7; self-test on Metal and Vulkan at three sizes, 304, 304 and 302 lines, none failing; Vulkan's validation layer silent; the browser 574 lines with and without compressed textures. With scanned assets 4 lines fail (far-field lines of the oak and fir, milestone 7's fix round). Not rerun: the image differences with the fix, benches, the check that every material keeping its test discards at least 1%.

### Results: foliage keeps its covered area (19 December 2026, Apple Silicon Mac)

- **Where it was lost, measured on the scanned fir's twigs**: simplifying the cards cost 20 to 45% of their passing area from level 1 on, and the alpha test against the mip a level is drawn with cost 4 to 96% more from level 2 on; together a level kept 76% at level 1, 17 to 26% at levels 3 to 6 and nothing from level 9. The old mip scaling kept the count of passing texels over the whole texture, which is neither what a bilinear read sees nor what one card of an atlas keeps.
- **Geometry**: after the hierarchy is built each group's simplified clusters are scaled, each connected piece about its own centre and at most twofold, until they cover the area the clusters they replace cover where the alpha test passes; locked seams and group borders do not move. This also replaces the over-growth of opaque leaves (stand-in tree 200%, oak 153%).
- **Mips**: alpha scaled per level (Castaño 2010) so the covered share holds, weighted by where the mesh's alpha-tested triangles read the texture, measured with bilinear reads after BC7 encode and decode, aimed again once if compression lands off.
- **Now** every foliage material holds 100% at every level by the bake's own count (fir, scanned shrub, oak, hazel and the three stand-ins), and the fir's mips hold 99 to 108% down to 2x2. The fir's voxel form covers 13 to 16% more than the supersampled mesh at 32 pixels, against 45 to 50%. Files grow 5 to 10% for the scanned trees (moved copies of vertices); bake time is unchanged within noise.
- **Limit left**: a one-texel mip passes all or nothing, so cards under a pixel still over-cover (the stand-in conifer reads 153% at levels 4 to 9); that needs a hashed alpha test in the shader, with anti-aliasing. One-sided alpha-tested materials are untouched.
- Two new tests fail on the old code (a card atlas through its mips: 110, 70, 22%; a card hierarchy: 116 to 259%). One pinned hash changed.
- Rerun on the merged tree: engine tests 43 of 43 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 315, 315 and 314 lines, none failing, and with scanned assets 315, 314 and 314; Vulkan's validation layer loaded and silent; the browser 596 lines with and without compressed textures. Not rerun by me: the per-level tables, frames of the fir.

### Results: the scanned forest's wood (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Where view 1's 15.37 million triangles were** (scanned build, 1920x1080, from a new `--split` that reads the frame's ids back and counts triangles by mesh and material, level, distance, on-screen area and pass): the oak's wood 11.67 million (76%), 26.5 triangles for each pixel it wins, 74% of them under a quarter pixel and 99% covering no pixel; the oak's leaves 3.35 million at 3.8 a pixel. The scan's twigs are far under a pixel wide and several pixels long, so an error of one pixel keeps them: removing a twig costs an error about its length.
- **Change**: the bake takes a wood error beside the foliage error, dividing the stored errors of the materials that are not foliage; the sample sets 2 for the two converted scans only, so every other mesh bakes the same bytes. No format change, no pinned hash changed.
- **Now** view 1 draws 7.66 million triangles (rerun), views 0 and 2 1.64 and 0.18 million (2.17 and 0.20 before), shadow cascade 0 in view 1 0.72 million (1.76). Wood is at 9.2 triangles a pixel.
- **Picture**: covered area within 0.25% and covered luminance within 0.91% in views 0 to 2 at noon and 07:00; crops of trunks and mid canopy indistinguishable; a 90-frame walk shows no pop; twig shadows on the ground near the camera change slightly more from frame to frame (mean 7.06 to 7.13 of 255).
- **Tried and not kept**: foliage error 2 for the scans alone (14.15 million); wood 2 with foliage 2 (6.29 million, mid canopy 1.2% darker and flatter); an edge-length limit on error, pruning disconnected pieces, and dropping seam protection on wood (little or risky). Wood 3 with foliage 2 gives 4.24 million and was not picture-checked.
- **What is left in that view**: 59% of pass one's triangles are in clusters that win no pixel; about 2.4 million leaves and 0.7 million wood triangles are truly behind nearer leaves, which the depth pyramid cannot use because a canopy's gaps keep its farthest depth far. Scanned triangles also cost more each than the stand-ins', probably from smaller coarse clusters (about 85 triangles against 128).
- **Timings were all taken on a shared GPU** (16.1 to 16.6 ms at best in view 1 against 23.0 before; one shared run of mine 11.1 / 15.3 / 4.9 for views 0 to 2); clean ones are owed.
- Rerun on the merged tree: engine tests 49 of 49 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 331, 331 and 330 lines, none failing, and with scanned assets 331, 330 and 329; Vulkan's validation layer loaded and silent; the browser 628 lines with and without compressed textures.

## Milestone 7 plan: voxel far field

Done when: every tree, shrub and rock between the range clusters carry and the range regional proxies take over (milestone 8) is drawn from a voxel form baked beside its clusters, lit by the same sun and sky, with no visible switch, and the checks below pass.

### Design

| Topic | Choice |
|---|---|
| Structure | Per mesh, levels of 4x4x4 bricks, each a 64-bit occupancy mask and a base index into a compact array of voxel records; every level halves the voxel size, down to one voxel. Baked with the clusters; the baked format becomes version 3. No 3D textures. |
| Voxel record, 16 bytes | Albedo; coverage along each axis (from alpha-tested point samples); the second moment of the normals inside, weighted for two-sided foliage; the mean normal of opaque surfaces; mean roughness. The record holds the combined appearance of what the voxel replaces, not only occupancy (Loubet and Neyret 2017; Zhou et al. 2024). |
| Shading | Analytic, nothing precomputed for a time of day: sun from the second-order normal density weighted by what the viewer sees, sky from six irradiance samples along the instance's axes, a widened specular lobe around the mean normal, then the shared haze. |
| Drawing | Splats through the GPU-driven path: a compute pass picks a level per instance and appends it to that level's list; one indirect draw per level draws camera-facing quads. A splat under a pixel is grown to one pixel and kept with probability equal to its area by a hash stable per instance and voxel. |
| Level | The coarsest level whose voxel is at most the larger of one pixel and a sixteenth of the object's size on screen. |
| Switch | When the object is about 32 pixels tall: about 440 m at 1920x1080 and 800 m at 3024x1964 for a 15 m tree. Rocks stay clusters to about 8 pixels. |
| Transition | Clusters and voxels keep complementary pixels of a 4x4 ordered-dither mask over a band of about 30 m. |
| Hand-over to proxies | Set by the band costs below: voxels cannot carry the world past 1 to 2 km inside the frame budget. |
| Browser | The splat path fits core WebGPU. |

### Checks

1. The bake gives every kind levels down to one voxel; the reader rejects corrupt bases and counts with named errors.
2. At 32 pixels, for every kind at noon, at a low sun and backlit, the voxel form's blurred difference from a supersampled mesh is no worse than the one-sample mesh's own plus 0.5 of 255.
3. The object's brightness is within 10% of the mesh's at noon and backlit and within 20% at a low sun.
4. Frames show no moire lines or stripes in crowns.
5. The cross-fade costs under 1 ms at 1920x1080, and frames along a fly-through show no pop.
6. Far-field time per distance band from the ground, a hilltop and the air at both sizes, with instance and voxel counts.
7. The splat path runs in the browser without optional features.
8. List memory is at most 8 bytes per instance.

### Trial results (Metal, M1 Pro, 14 December 2026; from the trial's report)

Three ways to draw the same bricks were measured on the real world's 1.99 million instances: splats, ray-marching a two-level grid, and ray-marching per brick. Far field only, GPU ms per frame, smallest of 3 where other work disturbed the runs:

| View, size | Splats | Ray-march, grid | Ray-march, per brick | Clusters for everything |
|---|---|---|---|---|
| Ground, 1920x1080 | 35.6 | 35.2 | 34.4 | 193 |
| Hilltop, 1920x1080 | 32.9 | 38.4 | 34.8 | 161 |
| 300 m up, 1920x1080 | 35.1 | 56.6 | 44.5 | 119 |
| Ground, 3024x1964 | 73.9 | 83.2 | 89.4 | 297 |
| 300 m up, 3024x1964 | 79.5 | 138.1 | 116.9 | about 256 |

Splats were chosen: never clearly slower, deterministic (the ray-marched forms pick normals stochastically and shimmer without temporal anti-aliasing), and they need no depth written from the fragment shader. Splat cost follows the voxel count, about 1.2 ns a splat.

Splat cost by distance band from the ground at 1920x1080, each including a 1.2 ms floor: 300 to 500 m 2.7 ms; 0.5 to 1 km 6.0; 1 to 2 km 11.4; 2 to 4 km 16.7; beyond 4 km 5.0. At 3024x1964 the 2 to 4 km band alone is 44.6 ms.

- **The budget is not met by voxels alone**: 3.4 to 5.5 times cheaper than clusters, and still 35 ms at 1920x1080. The bands beyond 2 km are 60 to 70% of that, so proxies with no per-instance cost must start at 1 to 2 km; milestone 8 is not optional polish.
- **Occlusion matters for the far field too**: from the ground almost all of it is hidden behind near trees and terrain, and is drawn anyway. Milestone 4's pyramid must cull far instances.
- A two-pixel voxel threshold is about three times cheaper but turns an 8-pixel tree into a blob; kept as a lever.
- **Image difference**, blurred, of 255, mesh then voxels: broadleaf at 32 pixels 3.99 and 1.96 at noon, 3.36 and 2.80 at a low sun, 3.06 and 2.45 backlit; at 64 pixels the voxel form loses at a low sun (3.13 and 5.24), which is why the switch is at 32. Rocks are poor as voxels (0.56 and 4.01 at 32 pixels).
- **Brightness** of the broadleaf's own pixels at 128 pixels against the mesh: +0.4% at noon, -10.5% at a low sun, -0.5% backlit; a plain diffuse model was 10 to 18% dark. At coarse levels the low-sun case is 15 to 22% dark: open.
- **Memory**: 5.0 MB on the GPU for all four kinds (broadleaf 111 k voxels, 2.66 MB). Bake: 0.13 to 4.2 s a mesh on one thread, 273 MB peak for the broadleaf from a dense accumulation grid.
- Seen in frames: crowns denser and more opaque than the mesh, trunks blockier; a moire line from one-pixel splats falling between pixel centres, removed by growing them to a pixel; some vertical striping left on trees of about 40 pixels; conifer tips breaking into dashes far away.
- Not checked: popping in motion, any backend but Metal, the recommended 32-pixel switch at scale (the scale runs switched at about 48), terrain as an occluder.

### Results: the voxel bake (14 December 2026, Apple Silicon Mac)

The bake tool voxelises each mesh from its full-detail triangles, and the baked format is version 3 (levels, 16-byte bricks, 16-byte voxel records; the reader refuses each kind of corrupt voxel data with its own named error). Nothing draws the voxels yet.

- **Finest level**: the longest side of the mesh's box divided by 16, in a centred 16-voxel cube, so every mesh has 5 levels. The level rule never asks for a voxel under a sixteenth of the object, so finer levels would never be drawn.
- **Size**: 343 to 1,902 records a mesh, 7 to 32 KB of voxel data, against the trial's 0.07 to 2.1 MB for levels that were never drawn. At the same voxel size the counts match the trial's (broadleaf 808 against 796).
- **Cost**: 0.02 to 0.2 s a mesh on one thread (0.4 s for a million-triangle scanned fir), under 1 MB peak for the voxel bake itself.
- **Identical bytes** on arm64 and x86-64 in Debug and ReleaseFast: sums are fixed-point integers, coarser levels are exact sums of the same samples, and the sRGB table is built at compile time. The hashes of two test shapes are fixed in a test.
- **Changed from the trial**: a brick's base indexes the whole record array; no stored splat positions (derived from brick and bit); coverage at coarser levels is the exact union of the finest sub-cells rather than a product, so crowns should come out less opaque.
- Rerun on the merged tree: engine tests 44 of 44, the forest self-test 115 of 115 lines on Metal (2 runs at three sizes) and Vulkan (1 run at three sizes), the browser self-test passes. The browser's `game.wasm` grows by 83 KB.
- Not checked: any run on Linux or Windows beyond CI; the voxel pictures of the scanned shrub against its mesh.

### Results: voxels drawn (14 December 2026, Apple Silicon Mac)

**What is drawn.** A compute pass picks a voxel level for every instance under the switch size, tests it against the frustum and the depth pyramid in both occlusion passes, and a counting sort turns the survivors into one indirect draw per level. Splats write an id into the visibility buffer in the first visibility pass, so voxels occlude, and the resolve shades a splat from its record, found from the id by a binary search over the far list. Clusters and voxels keep complementary pixels of the dither mask over the band. Defaults: switch at 32 pixels, band 30 m, rocks at 8 pixels; the forest sample now draws instances to 1024 m (was 512 m), the hand-over point to milestone 8's proxies.

- **Level**: the coarsest level whose voxel is at most the larger of one pixel and the finest voxel. Each splat sits at a hashed spot inside its voxel's square; without that, voxels a few pixels wide drew stripes.
- **Memory**: 8 bytes per far instance (check 8). The four generated kinds hold 4,174 voxels in all.
- **GPU interface**: no additions. The resolve now uses 8 storage buffers, WebGPU's limit per stage.
- **Two portability bugs found**: Slang's SPIR-V vertex index excludes the base vertex where Metal's and WGSL's include it, so each splat slot is encoded in its own indices (96 bytes of index per voxel record: a known limit, marked in the code); and a buffer the self-test reads back needs the copy-source usage on WebGPU and under Vulkan's validation layer.

**Cost** (the writer's interleaved runs, median of 3; GPU ms at 1920x1080 on Metal; other GPU work disturbed every run, and my own reruns on the merged tree were too disturbed to use):

| View | Before, to 512 m with clusters | Voxels, to 512 m | Voxels, to 1024 m (default) | Voxels, to 2048 m |
|---|---|---|---|---|
| Above ground | 25.4 | 21.3 (7,250 far instances, 4.9 M splats) | 33 to 38 (28,952; 16.9 M) | 41.0 (55,056; 25.9 M) |
| Dense forest | 26.4 | 27.4 | 28.3 | 28.7 |
| Hilltop meadow | | 2.9 | 4.0 to 4.4 | 5.7 |

- From the air a splat costs about 1 ns: 0.5 to 1 km costs about 12 ms and 1 to 2 km about 8 ms. From the ground almost every far instance is occluded (1,820 drawn).
- Switch size from the air: 38.2 ms at 32 pixels, 25.5 at 48, 21.4 at 64, with the image difference growing at each step. A bake with 32 voxels a side costs 16 to 26 ms more at every switch size and was dropped.
- The cross-fade band costs about 2 ms (check 5 asks for under 1).

**Checks.** 1, 7 and 8 hold; 4 holds by eye (no stripes; the dither is a visible static pattern close up); 6 is the table above. Not met:

- **Check 2** (blurred difference from a supersampled mesh, of 255, at 32 pixels): holds in 8 of 12 cases. Every rock case fails (4.4 to 7.3 against the mesh's 0.9 to 1.5).
- **Check 3** (brightness): fails in 7 of 12 cases, up to +41% for the conifer and shrub at a low sun. With the sun's specular off the error falls to between -18% and +7%, so the voxel's grazing highlight is the main cause; voxel crowns also cover 5 to 33% more pixels than the mesh.
- **Check 5**: the band's cost, above; no fly-through has been judged.

What the frames show: from above, the far forest is paler and flatter than the cluster version and the conifer stand thins into separate spikes; single trees at 32 pixels are nearer the supersampled reference than the one-sample mesh is, with a blocky trunk.

Rerun on the merged tree (with compressed textures): engine and sample tests; the self-test's 304 lines on Metal and Vulkan at three sizes, 2 runs each (302 at 3024x1964, where two lines print only with far instances in view), silent under Vulkan's validation layer; the browser self-test, 574 lines, twice with block compression and once without. The browser's self-test frame limit went from 1000 to 3000 frames: the flights now load to 1 km and need more frames.

Not checked: popping in motion; a clean bench on the merged tree; why two of the writer's eighteen self-test runs hit the 20-second no-frame watchdog with no line failing (none of my twelve did).

### Results: the fix round (19 December 2026, Apple Silicon Mac)

The baked format did not change; the values in it did.

- **Brightness** (check 3): normals are drawn from an SGGX distribution (Heitz 2015) built from the stored second moment, the matrix sharpened so its own moment matches, each sample given the mesh's GGX highlight. The main fault was that the 8 samples were the same in every voxel, so every voxel shared one error; they are now shifted per voxel. Against the supersampled mesh the stand-ins pass 11 of 12 cases (5 before), the scanned set 6 of 12 (3 before).
- **Thin surfaces by geometry**: a material is thin when it is two-sided and open (over 10% of its edges border no other triangle), not by its alpha flag; the scanned boulder and fir bark are two-sided but closed. A test covers it.
- **Cover**: coverage from rays through sub-cell centres with a correction per column, blocked area from optical depth; the reference now draws its finest clusters. Over the supersampled mesh the stand-ins are within 10% at 16 to 64 pixels bar two cases, the scanned oak within 14% bar 16 pixels (was +41 to 90%). **The scanned fir is still +45 to 50%**: with its alpha read at full detail the mesh covers what the voxels do; the mesh's mipped alpha loses about 27% of its needles at distance. That is the bake's alpha mips, and until they keep coverage the fir gets denser at the switch.
- **Rocks stay clusters at every distance** (the game's choice of switch size): their voxel form failed the image check even at 8 pixels, and clusters cost under 0.1 ms.
- **Cost**: voxels drawn no finer than 2 pixels (splats in view 0 14.2 M to 6.9 M) and one triangle a splat. Not kept: a switch at 48 pixels (the shrub fails there), dropping hidden voxels (none are enclosed).
- **Band** 15 m instead of 30: 0.72 ms.
- **Check 2** (image difference at 32 pixels) holds for every tree, conifer and shrub case in both builds; the three rock cases are moot.
- **Still off**: the stand-in conifer at noon is 20% too bright; from the air the voxel canopy is 8% brighter than clusters and flatter (contrast 12.9 against 19.7), and the band's edge shows as a change of texture. The cover line's 50% bound only catches gross errors. The self-test now measures 16, 32, 48 and 64 pixels only, to fit its frame limit.
- Rerun on the merged tree: engine tests 43 of 43 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 315, 315 and 314 lines, none failing; Vulkan's validation layer loaded and silent; the browser 596 lines with and without compressed textures; **with scanned assets nothing fails any more** (315, 314 and 313 lines), the far-instance culling line included.
- **Frame time on an idle GPU, merged tree, Metal, median of 3** (ms of GPU time; all three runs within 0.6 ms):

| Build | Size | View 0, air | View 1, forest | View 2, hilltop |
|---|---|---|---|---|
| Default | 1920x1080 | 14.1 | 11.1 | 3.6 |
| Default | 3024x1964 | 39.7 | 18.0 | 8.1 |
| Scanned | 1920x1080 | 10.4 | 22.0 | 3.9 |
| Scanned | 3024x1964 | 32.6 | 43.8 | 8.4 |

  The targets are 7 to 8 ms at 1920x1080 and 16.7 ms at 3024x1964: met on the hilltop only. No shadows, anti-aliasing or render scale yet.
- Not checked: a flight for popping at the 15 m band, other machines.

## Milestone 8 plan: regional proxies

Done when: all forest beyond the hand-over distance is drawn with no per-instance work and no per-instance data in memory, lit by the same sun and sky, inside the budget below, and the checks pass.

### Design

| Topic | Choice |
|---|---|
| Proxy | A canopy layer on the terrain. Per-instance voxels end at the hand-over. |
| Stored | One `rgba8` world texture of 2 m texels (4096 squared for the 8 km world, 64 MB, 90 MB with mips): crown-top height times cover, cover, conifer share, shrub share; plus crown albedo. Material and structure only, nothing lit. |
| Baked | By the world tool from the placement and each kind's voxel form, about 4 s; overlapping crowns combine as transmittance. |
| Drawn | A second pass over the terrain's patch grid at twice the density, beyond the hand-over only, displaced up to the crown top. |
| Lit | Gap fraction (Bruneton and Neyret 2012): the ground shows through with probability exp(-k / cos view), k = -ln(1 - cover); crowns as two-sided foliage with the voxel form's sun and sky terms; optional crown-on-crown shading with a hot spot; the shared haze. |
| Hand-over | 1 km at both sizes, hidden by the ordered-dither mask over a band narrower than 100 m. |
| Streaming | The texture is resident for the whole world; region instance slots are needed only within the hand-over plus the band (about 58 regions). |
| GPU interface | Nothing new. Core WebGPU. |
| Fallback | One voxel aggregate per region, drawn by the splat path: measured below as the accurate and expensive choice. |

### Checks

1. At 1920x1080, from a hilltop, 300 m up and a ridge view, the canopy pass costs at most 2 ms over a frame without it, and the dither band at most 1 ms.
2. At 3024x1964 the canopy pass costs at most 4 ms.
3. Forest against the sky disagrees with per-instance voxels drawn to the horizon on at most 15% of pixels in every view. Needs the largest crown-top height per texel, not the mean.
4. Blurred difference at most 5 of 255 and brightness within 5% at noon, a low sun and backlit. Needs albedo and shading statistics per texel from the voxel bake, not constants per kind.
5. Single trees in meadows stay visible beyond the hand-over.
6. No bare ground under forest beyond the hand-over.
7. The pass runs in the browser without optional features.
8. The canopy casts and receives sun shadows once milestone 9 lands.

### Trial results (Metal, M1 Pro, 14 December 2026; from the trial's report)

GPU ms added to a frame that draws nothing beyond 1 km, two clean runs where given:

| View, size | Frame without | Dither band, 100 m | Canopy | Aggregate, 2 px | Aggregate, 4 px | Per-instance voxels |
|---|---|---|---|---|---|---|
| Hilltop, 1920x1080 | 10.6 | 1.7 / 1.6 | 2.3 / 1.2 | 6.0 / 6.0 | 3.9 | 35.3 |
| 300 m up, 1920x1080 | 17.0 | 1.6 / 2.7 | 4.1 / 1.7 | 10.2 / 8.5 | 3.2 | 33.7 |
| Ridge, 1920x1080 | 15.9 | 1.7 / 2.3 | 0.7 / 1.1 | 5.6 / 6.3 | 2.4 | 26.7 |
| Hilltop, 3024x1964 | 25.3 | 5.7 / 6.0 | 2.0 / 2.3 | 20.5 / 17.8 | 6.4 | 106.9 |
| 300 m up, 3024x1964 | 33.2 | 10.9 / 12.1 | 4.8 / 4.0 | 21.9 / 22.9 | 10.8 | 112.5 |
| Ridge, 3024x1964 | 34.5 | 3.7 / 6.2 | 0.2 / 3.0 | 12.8 / 16.6 | 4.1 | 83.0 |

- **The canopy is the only candidate near the budget, and the least accurate.** Blurred difference from per-instance voxels: canopy 6.5 to 10.3 of 255 on the large views and 13 to 15 on forest edges; aggregate 1.9 to 3.9 and 4.4 to 5.3. Forest-against-sky pixels that disagree: canopy 19 to 28% (37 to 48% before a 4 m lift), aggregate 11 to 19%. Neither passes everywhere; checks 3 and 4 are the canopy's designed, untested fixes.
- **The engine this project follows draws its farthest range from voxels**, which is the aggregate. The splat path here is bound by fill: at matching quality it costs 6 to 10 ms at 1920x1080 and 13 to 23 ms at 3024x1964, and 1.19 GB for the world (2 to 32 m levels). That is why the plan departs; if the canopy fails checks 3 and 4, the aggregate at a coarser rule beyond 2 km is next.
- **Seen in the frames**: the canopy's broadleaf areas are flatter and more saturated, conifer belts lose their spikes, single trees become soft bumps, and the dither band shows as a checker in stills. The aggregate is nearly identical to the voxels. In the overview sheets the three read as the same landscape.
- **Single trees**: 5,964 of a million trees stand more than 15 m from any other. Dropping them empties meadows visibly, so they stay in the proxy.
- **The dither band is expensive**: 100 m of instances kept alive costs 1.6 to 2.7 ms at 1920x1080 and 3.7 to 12 ms at 3024x1964.
- **Instances left in the voxel range** with the hand-over at 1 km: 8 to 15 thousand, against 0.44 to 0.84 million when voxels run to the horizon.
- **The frame is over budget before any far forest**: 25 to 36 ms at 3024x1964 with nothing beyond 1 km. Occlusion culling and the error threshold have to pay for that, not the proxy.
- Not checked: the fixes in checks 3 and 4, a narrower band, motion, any browser run, shadows, 4 m texels; the streaming sizes are estimates.

### Results: the canopy built (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Before this, nothing was drawn past the loading radius of 1024 m**: the far hills were bare ground. The canopy is what puts forest on them, so it adds cost to every earlier figure rather than replacing a dearer far field.
- **Built**: the world tool bakes two maps from the placement and each kind's voxel form in 0.8 s: a shape map of 2 m texels (highest crown top above the ground, cover, and two statistics of the voxels' normals) and a look map of 4 m texels (albedo and roughness). The canopy is a second pass over the terrain's patches beyond the hand-over at twice the grid, in the visibility and forward passes with an id of its own, lit as two-sided foliage with the shared haze. The hand-over is 1 km with a 100 m band on the frame-varying dither; instances past the band are culled and their regions never loaded. A game names the maps and the hand-over in `drawWorld`; the sample takes `--without canopy`, which loads every region and draws voxels to the horizon.
- **Departures**: two maps for the plan's one, with shading statistics a texel instead of kind shares; shrubs left out of the bake (with them meadows painted as forest); height mips that keep the largest crown top; a relief march of 6 steps under that envelope through crowns whose optical depth is spread over their height, which is the gap fraction looking down and stops lone trees turning into solid cones at grazing angles.
- **Check 1 fails**: the canopy costs 3.2 / 1.7 / 2.2 ms at 1920x1080 in views 0 to 2 (2 asked); the band 0.34 / 0 / 0.07 (1 asked, met). **Check 2 fails in view 0**: 4.2 / 2.3 / 2.7 ms at 3024x1964 (4 asked). Vertex work dominates: at the terrain's own grid it would cost 1.4 / 0.65 / 0.85 and pass, with check 3 worse (15.0 to 19.3%).
- **Check 3 fails in two views**: skyline pixels only one of canopy and per-instance voxels covers, 16.1% on the hilltop, 12.4% from 300 m up, 17.4% in view 0 (15 asked); the measure's own floor, the same reference drawn two ways, is 10 to 13%. **Check 4 holds**: blurred difference 2.61 to 4.25 of 255, brightness 0.962 to 1.050. Checks 5 and 6 are self-test lines; 7: the browser runs it. **Check 8 half met**: the canopy receives the terrain's swept shadow and casts none; beyond the cascades' 1000 m nothing shades it but hills.
- **Clean benchmarks** (the writer's, no other process running; Metal, GPU ms, views 0 / 1 / 2): default build 17.2 / 13.8 / 6.8 at 1920x1080 and 23.1 / 17.3 / 9.3 at 3024x1964 (13.9 / 12.0 / 4.7 and 19.0 / 14.9 / 6.7 before); voxels to the horizon instead cost 28.1 / 19.9 / 13.0 at 1920x1080 with 1.98 million instances loaded against 137 thousand.
- **Memory**: the maps are 84 MB on disk and about 112 MB on the GPU with mips.
- **Seen**: from 300 m up (looked at, rerun) forest now reaches the horizon where there were bare hills; the far canopy is smoother than the near crowns, so the hand-over reads as a change of texture, and far lone trees cast no shadow. The writer reports pink-brown specks of forest floor through far crown gaps that shimmer in motion, blunter conifer skylines, and no pop in a flight across the hand-over.
- Six new self-test lines, five seen to fail under a deliberate break (the line counting cluster pairs past the band did not).
- **Rerun on the merged tree**: engine tests 52 of 52 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 337, 337 and 336 lines, none failing, and with scanned assets 337, 336 and 335; Vulkan's validation layer loaded and silent; the browser 640 lines with and without compressed textures.
- **Owed**: the cost (patches with no cover skipped, the dense grid only where the skyline needs it), the specks, shadows cast.

### Results: the canopy's second round (19 December 2026; the writer's numbers unless marked rerun)

- **Its own patches**: the canopy chooses patches over the terrain's quadtree itself, at the terrain's ranges near and twice the reach for levels past twice the terrain's first range, so the far skyline gets quads half as wide. Cells holding no crowns, and cells wholly inside the hand-over, are not drawn; a table keeps each cell's highest crown top with its neighbours'. Skipping empty cells saves only 0.2 to 0.5 ms: the world is mostly forest.
- **Specks gone**: past about one shape texel a pixel, crowns are blended over the ground by their cover (1 less the transmittance through the crowns) in place of one or the other chosen a pixel, reading the shape at texels four pixels wide; a pixel keeps the canopy's id only where the cover is whole. In 8-frame flights the share of far-ridge pixels changing by more than 16 levels a frame falls from 1.62% to 0.17% from the air and from 1.01% to 0.61% from 300 m up. No halo at the skyline, no change at the hand-over's band. Far forest reads a little darker and more even.
- **A blend flag on render pipelines** (colour blended by source alpha, the target's alpha kept), on all three backends, with a self-test line of its own seen to fail two ways.
- **Checks 3 and 4, all nine cases**: skyline disagreement 10.6 to 15.1% (15 asked; the hilltop at noon misses by 0.1), 1.5 to 3.7 points better than the first round in every case; blurred difference 2.77 to 3.99 of 255; brightness 0.950 to 1.042.
- **Cost not settled**: other writers held the GPU. The two undisturbed runs, at 3024x1964 with blending off, give 2.04 / 0.84 / 1.13 ms over no canopy (4 asked); disturbed medians say about 1.7 / 0.4 / 1.2 at 1920x1080 (2 asked) and that blending costs nothing measurable. The first round cost 3.5 / 1.9 / 2.2 and 4.0 / 2.3 / 2.7. The terrain's own density everywhere costs 1.4 / 0.8 / 0.9 at 1920x1080 and loses 2 to 3.6 points of skyline; it is the fallback if a clean run misses.
- **Cast shadows tried and dropped**: a second swept height field of ground plus crown top times cover cost 1.6 ms a sweep (0.3 allowed) and darkened far forest at 07:00 to 0.954 to 0.968 of the reference, which has no tree shadows that far out either. Beyond 1000 m the canopy is shaded by the terrain's swept layer and its own foliage shading only.
- The self-test line counting cluster pairs past the band is gone: it could not fail. The line on instances drawn as voxels past the band covers the cull.
- **Rerun on the merged tree** (with the stream's water bake): engine tests 52 of 52 steps, sample tests 21 of 21; self-test on Metal and Vulkan at three sizes, 337, 337 and 336 lines, none failing, and with scanned assets 337, 336 and 335; Vulkan's validation layer loaded and silent; the browser 640 lines with and without compressed textures. The final frame from 300 m up looked at: the far ridges are smooth, with no specks.
- **Owed**: a clean cost; the hand-over still reads as a change of texture from crowns to a smooth layer.

## Milestone 9 plan: sun shadows

Done when: every representation (clusters, voxels, terrain) casts and receives sun shadows on all three backends, inside the budget below, and the checks pass.

### Design

| Item | Design | From |
|---|---|---|
| Ground clutter (grass, small plants) | Not drawn into the shadow map; shadowed in screen space, at milestone 11 | The engine this project follows |
| Cascades | 4 square cascades centred on the camera, radii 12 / 52.4 / 228.9 / 1000 m, 2048 texels each (1.2, 5.1, 22.4 and 97.7 cm a texel), one 32-bit depth array, reversed depth | Cascaded shadow maps; the layout by measurement |
| Stability and cache | A cascade's centre snaps to a sixteenth of its radius; it is redrawn only when that centre or the sun moves, at most one cascade a frame | Texel snapping is common practice; the cache follows virtual shadow maps' rule that only what moved is redrawn |
| Caster selection | The existing GPU selection run against a sun eye 100 km away, so the error is counted in shadow texels; caster error 4 texels | Own, on the engine's selection; 2 and 8 measured and rejected |
| Caster culling | Instances and clusters swept down-sun and tested against the camera's frustum; casters wholly inside the finer cascade are skipped | Shadow-caster culling (Bittner et al. 2011); the ring is own |
| Far cascade | The 1000 m cascade draws voxel splats, 4 texels wide | Own, on milestone 7's path |
| Filter | 8 taps on a Vogel disc, 1.5 texels, turned per pixel by interleaved gradient noise, hardware compare | Jimenez 2014 |
| Bias | 1 texel along the geometric normal plus 1 texel of depth | Normal-offset shadows |
| Terrain | A 2048 height field swept along the sun when the sun moves gives the terrain's shadow; terrain is not drawn into the cascades | Timonen and Westerholm 2010 |
| Leaves | Light through a leaf takes the same visibility as direct light | Measured; a thickness term showed blocks |
| Contact shadows | Built in the trial, add nothing to trees (cascade 0 already resolves trunk contact); kept for grass | Measured |

### Checks

1. At noon in bench view 1 the cascades hold, within 10%: 83 instances and 2.30 M triangles; 712 instances and 1.50 M; 9,700 instances, 1.03 M triangles and 0.10 M splats; 102,211 voxel instances and 2.3 M splats.
2. At 07:00 in view 1 cascade 0 holds at most 5.1 M triangles, and no pair list overflows in any bench view at noon or 07:00.
3. Ground shadows at caster error 4 cannot be told from error 1 in view 1 at noon.
4. Uncached, the shadow passes cost at most 1.5 times the main visibility pass's time per million triangles in the same run.
5. With a still camera nothing is redrawn after the first frame; no frame redraws more than one cascade.
6. A cascade-tint frame shows straight borders; the shaded frame shows no seam or light leak at them.
7. No acne on trunks or terrain at noon and 07:00, and no gap between a trunk and its shadow.
8. At 06:00 in view 0 hills shadow the valley; a sweep costs at most 2 ms and runs only when the sun moves.
9. The resolve keeps to 16 sampled textures and 8 storage buffers, and the browser creates its pipeline.
10. Vulkan and the browser match Metal's frames for views 0 to 2 at noon and 07:00.

### Trial results (Metal, M1 Pro, 19 December 2026; from the trial's report, on a GPU shared with other work)

- **Layout**: 4096 maps overflow the pair lists and cost 3 to 4 times as much; three cascades leave half-metre texels at 230 m; five add nothing. Each cascade's selection costs 0.5 to 0.7 ms even when empty.
- **What makes it affordable**, shadow triangles in view 1 at noon: 131 M at error 1 with no culling; 17.5 M at error 4; 6.4 M with culling; 5.9 M with the ring. Error 8 visibly coarsens leaf shadows. Opaque leaves in the shadow pass save 1 to 3 ms and turn dappled light into blobs: rejected.
- **Far cascade**: as voxels at one texel it is 42 to 44 M splats and 47 to 50 ms; at 4 texels 2.3 M splats and 4.4 to 5.6 ms, and looks the same as clusters (8 to 10 ms).
- **Cost at 1920x1080**: all four cascades redrawn in one frame 5.9 / 23.5 / 8.2 ms for views 0 / 1 / 2 at noon, 9.9 / 24.1 / 5.2 at 07:00; shading adds 1.4 to 2.4 ms every frame (3.5 to 5.5 at 3024x1964). Cached at walking pace the cascades redraw 2.2, 0.51, 0.11 and 0.02 times a second (simulated), about 0.25 ms a frame at 60 fps; one cascade a frame caps the worst frame near 10 ms.
- **Wind** that moves casters in the two near cascades would redraw them every frame, 11 to 16 ms in view 1: wind must stay out of the shadow pass or out of those cascades. Decided at milestone 12.
- **Memory**: about 124 MiB at 1080p (maps 64, terrain field 16, pair lists 32 that could be 8, far list 4, mask 8).
- **Bindings**: the resolve stands at 15 textures and 8 storage buffers; shadows need the terrain visibility written into one screen mask and the sky tables merged into one atlas to stay inside the browser's limits.
- **GPU interface** needs compare samplers, depth-only pipelines and passes, a depth target on one layer of an array, and a depth bias; all core on the three backends. In Slang the map is a `DepthTexture2DArray` (a float array fails WGSL generation).
- Shadowed ground is near black: there is no sky occlusion or bounce light before milestone 10.
- Not checked in the trial: Vulkan and the browser, the rasteriser's depth bias, a moving camera's cache, low sun on trunks, 4096 maps after the voxel merge. Every millisecond was taken on a shared GPU and is to be measured again.

### Results: the GPU interface for shadows (19 December 2026, Apple Silicon Mac)

- **Added to `gpu.zig` and all three backends**: `SamplerDesc.compare` (a comparison sampler; with reversed depth `greater_equal` means lit), a null `RenderPipelineDesc.color_format` and a null `RenderPassDesc.color` for depth-only drawing, `DepthTarget.layer` to draw into one layer of a depth array, `DepthState.bias` and `slope_bias` (negative pushes away from the eye). No new binding kind: a comparison sampler is a sampler and a depth texture a texture.
- **Self-test**: six lines from one frame that clears layer 0 of a 2-layer 512 depth array, draws a level and a sloped quad into layer 1 with bias, and reads ten probes back: the layers hold what they should, the constant bias moved the depth by -3.815e-6 and the slope bias by -1.957e-3 as expected, compare gives 1 and 0 either side, a filtered compare a quarter texel past an edge gives 0.75. The values are the same on Metal, Vulkan and in the browser. Three deliberate breaks on Metal each failed the lines they should.
- Rerun on the merged tree: engine tests 43 of 43 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 315, 315 and 313 lines, none failing; Vulkan with the validation layer loaded (the loader's log says so), no message; the browser 596 lines with and without compressed textures; with scanned assets the same 4 far-field lines fail.
- Not checked: depth arrays with mip levels, a discarding fragment in a depth-only pass (alpha-tested leaves will need it), a row flip of the depth array (the test is symmetric), a Vulkan driver other than MoltenVK.

### Results: sun shadows built (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Built as designed**: four cached cascades in one depth array with the terrain's swept height field in a fifth layer, caster selection from a far sun eye at 4 texels, caster culling and the ring, alpha-tested leaves kept in the shadow pass, the rotated 8-tap compare filter, shadows received by clusters, voxel splats and terrain, on all three backends (the browser with no cuts). A game sees `renderer.shadows` (`enabled`, `cache`, `tint`); the sample takes `--without shadows`, `--without shadow-cache`, `--tint-cascades`, and `--time` now sets the bench's hour.
- **Departures**: the normal offset grows from 1 texel facing the sun to 3 edge-on; far splats are 2 to 4 texels, since voxels are now drawn no finer than 2 pixels; a cascade is kept for the camera frustum widened 10% with its apex a snap step behind the eye, so the cache and caster culling agree; the terrain layer is written by its own shader reading heights read-only (Vulkan's validation rejected a writable buffer in a fragment stage); shadow passes use no occlusion culling.
- **Checks**: 2, 3, 5, 6, 7, 8 and 9 met (07:00 cascade 0 at 2.14 M triangles; no overflow; a still camera redraws nothing and a walk at most one cascade a frame; a sweep 1.3 ms; the resolve at 16 textures and 8 storage buffers). **Check 1's counts are stale**: placement and the bake changed the scene; view 1 at noon now holds 91 / 365 / 3,895 / 38,777 instances. **Check 4 not met**: uncached, shadow time per million triangles is 2 times the main pass's in view 1 and far more where a cascade is nearly empty, since each cascade costs 0.3 to 1.5 ms fixed. **Check 10**: Vulkan matches Metal within 0.10% of pixels; browser frames not compared (no frame readback there), its self-test values track Metal's.
- **Cost, all on a shared GPU, to be measured again**: cached, shading adds 0.9 to 2.7 ms at 1920x1080; a frame redrawing one cascade adds up to about 2.2 ms; the first frame's four cascades 5.8 to 7.7 ms. Memory: 80 MiB of depth array, 8 MiB of pair lists and 16 MiB of heights a renderer.
- Eight new self-test lines, each failed under a deliberate break. The desktop self-test now uses 924 of its 1000 frames.
- Shadowed ground is near black: no sky occlusion or bounce light before milestone 10.
- **Rerun on the merged tree**: engine tests 46 of 46 steps, sample tests 9 of 9; self-test on Metal and Vulkan at three sizes, 325, 325 and 324 lines, none failing, and with scanned assets 325, 324 and 324; Vulkan's validation layer loaded and silent; the browser 616 lines with and without compressed textures. Not rerun: frames looked at, benches.
- **Rerun on an idle GPU after anti-aliasing merged**: cached shadows add 0.6 / 0.5 / 0.3 ms at 1920x1080 and 0.7 / 0.6 / 0.4 ms at 3024x1964 in views 0 to 2, inside the 2.5 ms budget.

### Work split

1. GPU interface: `src/gpu.zig` and the three backends, with self-test lines. Touches nothing the other writers hold, so it starts first.
2. Shadow passes, shaders and the cache on Metal, then Vulkan and the browser: after milestone 7's fix round is merged, since both change the selection and voxel shaders.

## Milestone 10 plan: indirect light

Done when: the unoccluded sky term is replaced by light gathered through a voxel clipmap of the world, so foliage and ground see only the sky they see and sunlit surfaces light their neighbours, inside the budget below, and the checks pass.

Today the only indirect light is the sky's irradiance with nothing in its way, plus the ground as a lit plane: crowns look flat and the forest interior is as bright as open ground in shade. A trial compared a screen-space visibility bitmask alone, voxel cones alone, and both. **Voxel cones alone are chosen; the screen-space part is left out**: it cost 0.5 to 1.2 ms, more than the cached voxel part, and changed the image by less than 0.5 of 255 on top of it. That departs from the milestone's name and from the engine this project follows, which traces the screen first; the trial's numbers are below, and the screen part can return for contact-scale detail if grass or interiors need it.

### Design

| Topic | Choice |
|---|---|
| World structure | Six nested levels of 64 x 32 x 64 cells, 1 to 32 m, centred on the camera and snapped to their cell, the coarsest reaching 1 km; beyond it cones end in the sky table. A cell holds extinction per metre and the light it scatters, 16 bytes. Five levels left a band where the clipmap ended. (Crassin et al. 2011; Panteleev 2014; McLaren, GDC 2015; the engine this project follows shares its GI voxels with its far field.) |
| Build, on the GPU | A list pass keeps the instances inside the coarsest level. A splat pass adds each one's baked voxel records to every level holding it, from the coarsest voxel level no larger than the cell: extinction from coverage, and extinction times albedo, by fixed-point atomic adds. An inject pass gives each cell the sun's scattered light through the shadow cascades, and the ground's share of a cell from the terrain heights as a medium lit by sun and sky. The CPU writes six corners. |
| Further bounces | The inject pass also adds the light the last build's clipmap gathered at the cell, so bounces accumulate over rebuilds. Not trialled. |
| Update | A level is rebuilt when its corner moves or the sun moves: toroidal (only the new slab), one list a level, at most one level a frame. |
| Gather | A pass at a quarter of the scene's resolution on each axis. A pixel takes its normal from depth and a foliage flag, and casts 2 cosine-distributed cones (tangent 0.6, a fixed rotation a pixel stepped along the R2 sequence each frame, at most 20 steps of a cell, starting 1 m out and 0.5 m along the normal), reading the level whose cell matches the cone's width; foliage gathers both sides. Output: irradiance and distance from the eye. |
| Sky visibility | From the cones: the leaves' own extinction hides the sky. |
| Apply | Shading takes its diffuse irradiance from the gathered texture in place of the sky table, sky specular scaled by the share of open sky kept; a 4-tap lookup weighted by depth through the sky's shared bindings, so clusters, splats and terrain all get it. |
| Temporal | A history of its own for the gathered light: reprojected, rejected by depth, 8 to 16 frames. Anti-aliasing alone did not average 2 cones. |
| Exposure | The forest interior is about 1.7 EV below what a sky-metered exposure expects: the meter must follow the scene, or forest views read black. |
| Bindings | The resolve would need a 17th texture: the haze atlas moves into the sky tables' texture to free one. Storage buffers stay at 8. |
| Browser | The same passes; the atomic adds must compile to WGSL (not checked). |
| Memory | About 30 MB: the grid 12.6, its accumulation 12.6, the list 4, the gathered texture about 1. |

### Checks

1. Camera still: at most 1.0 ms added at 1920x1080 and 1.5 ms at 3024x1964 in every bench view.
2. Camera moving, a level rebuilt each frame: at most 2 ms and 3 ms.
3. Open ground: with no instance within 30 m, gathered irradiance on level ground within 5% of the sky table's.
4. White furnace: uniform sky radiance, every albedo 1, no sun: irradiance equals pi times the radiance within 5% at every pixel.
5. Noise: 2 cones with the history against 64 cones, root-mean-square error at most 10% of the mean.
6. Stability: still camera, mean difference between frames at most 1.5 times that without; walking at 3 m/s, no visible pop when a level snaps.
7. Reference: one tree on flat ground; a CPU path tracer (triangles, alpha-tested leaves, sky and one bounce) at 50 points under and inside the crown against the cones: mean ratio 0.8 to 1.25, no point off by more than twice.
8. Leaks: at 07:00 ground in the shadow of a dense stand is no brighter than an open shaded patch; leaf undersides above 2 m get no more ground bounce than the closed form.
9. No band where levels change or the clipmap ends, from the air.
10. Look, three views at noon and 07:00: crowns show depth with sunlit tops within 5%; open meadow changes at most 3%; under the canopy 1 to 3 EV below open ground once exposure follows the scene.
11. The browser creates the pipelines within its limits, the resolve at 16 textures.

### Trial results (Metal, M1 Pro, 19 December 2026; from the trial's report; the first two rows on a mostly free GPU, the rest shared)

GPU ms added to the frame, views 0 / 1 / 2:

| Variant | 1920x1080 | 3024x1964 |
|---|---|---|
| Voxel cones, 2 cones, clipmap cached | 0.42 / 0.49 / 0.0 | 0.65 / 0.77 / 0.51 |
| Voxel cones, clipmap rebuilt whole every frame | 1.26 / 1.93 / 0.92 | 1.99 / 1.96 / 1.46 |
| Screen bitmask and cones, cached (lowest runs) | 0.88 / 1.07 / 0.90 | 1.04 / 1.44 / 0.91 |
| The same at half resolution | over budget | over budget |

- **A whole rebuild** costs 0.05 ms for the list, 0.65 to 1.11 for the splat and 0.20 to 0.29 for the inject.
- **From the air** (looked at): crowns read as forms, undersides and the side away from the sun dark, sunlit tops kept; the largest gain is at 07:00. Mean of the frame 98.9 to 91.8 of 255 at noon.
- **In the forest** (looked at): the flat green glow is gone and sun flecks stand out, but at the sky-metered exposure the frame falls from 45 to 8 of 255 and is near black at 07:00; 1.7 EV up it looks plausible. Trunks lose their shape and the inner canopy is grainy at 2 cones.
- **Hilltop**: open meadow unchanged within 3.7%, most of it the trees.
- **Checks**: 1 and 2 pass (2 is tight at 3024x1964 before per-level rebuilds); 3 within about 3%; **5 fails** (23% with anti-aliasing alone); **6 fails in view 1** (3.2 times); 9 passes with six levels. Not run: 4, 7, 8, 11.
- **Largest risk**: a cell is treated as a uniform medium while real foliage is clumped with gaps, so the darkening may be too strong; check 7 decides, and per-axis extinction from the voxels' per-axis coverage or a clumping factor is the fix to try.
- **Bugs the trial met**: a hash reseeded each frame left noise the history cannot average (a fixed rotation stepped along R2 does); testing the terrain at every cone step was three times slower than storing the ground as a medium; cones starting inside the pixel's own cell over-darkened.

### Work split

1. `src/render/gi.zig`, `shaders/gibuild.slang`, `shaders/gi.slang`; small edits to the shared structs, the sky's bindings (the haze atlas into the tables' texture), the lighting, the renderer and both entries; scene-metered exposure.
2. Left out: the screen-space part, specular beyond the scaled sky, moving objects, anything past 1 km, a spatial denoiser.

### Results: indirect light built (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Built**: the clipmap of six levels of 64 by 32 by 64 cells from 1 to 32 m, each cell scattered light and extinction, built on the GPU in five passes (list, splat with fixed-point atomic sums, inject, bounce, commit), at most one level a frame after the first; a sun or world change marks all stale. The gather runs at quarter resolution with 2 cones a side into a history of its own; `shade` and the canopy's shading take the gathered light for the sky's and scale the sky's specular by the open sky kept. The haze atlas moved into the sky's table texture, so the resolve stays at 16 textures and 8 storage buffers. Memory about 28 MB.
- **Departures**: cells out of view take the sun's visibility from a cone through the clipmap, since the cascades hold only casters in view; the inject is three passes, since WebGPU will not read and write one buffer in a dispatch; a voxel blocks the share of its cell's face it covers in place of spreading its extinction over the cell, which darkened clumped foliage; the history blends over 16 frames, is kept while depth is within 20% (5% dropped jittered foliage so often that noise stayed over the bound) and needs a copy pass.
- **Further bounces kept**: each bounce pass reads earlier builds through six cones it needs anyway for the sky's occlusion. 9% more light in view 1 at noon, 12% at 07:00, 0.4% from the air; three more sweeps change nothing.
- **Scene-metered exposure**: one compute pass takes the mean log luminance of the exposed scene on a 64 by 32 grid; scenes darker than open ground are followed by `Environment.follow_scene` of the difference (0 by default; the sample sets 0.75), capped at `follow_most` (3 EV by default; the forest sets 6), adapting a sixtieth a frame. The tone pass applies it.
- **The darkening the trial feared was mostly a bug**: the instance list's count was never reset, so every build splatted every instance once more. Ground under a lone tree went from 0.26 of the path tracer's light to 1.04.
- **Interface**: `renderer.gi.enabled`, `renderer.meter.on`, `Environment.follow_scene`; `--without gi` and `--without meter`.

| Check | Result |
|---|---|
| 1. Camera still | **Met, rerun on an idle GPU** (medians of 3, runs within 0.2 ms): 0.92 / 0.86 / 0.58 ms added at 1920x1080 and 0.93 / 0.93 / 0.68 at 3024x1964 in views 0 to 2 |
| 2. A level rebuilt every frame | Not measured cleanly; a level's build read 1.4 to 2.1 ms on a shared GPU |
| 3. Open ground | 0.29% off (5 asked) |
| 4. White furnace | 0.03% off |
| 5. Noise | 5.5 / 4.7 / 8.5% at the three sizes (10 asked) |
| 6. Stability | Still camera 1.2 times the difference without (1.5 asked); an 80-frame walk shows no pop |
| 7. Reference | **Changed**: mean ratio 1.105 (0.8 to 1.25 asked); ground points all within twice, worst 1.17; crown points are taken in the crown's air, those inside a clump refused, and not bounded one by one (worst 2.68). A leaf's own cluster hides most of its sky within centimetres, which metre cells cannot hold. On the scanned tree the check passes as written: mean 1.040, crown worst 1.58 |
| 8. Leaks | The stand's floor at 07:00 keeps 20% of its sky light, an open shaded patch 94%; leaf undersides not measured |
| 9. No band from the air | None in a 60-frame flight; the clipmap's 1 km edge not framed |
| 10. Look | Meadow +0.5% at noon, +0.1% at 07:00; under the canopy 2.3 and 2.8 EV below its sky-lit brightness, 0.3 EV below the old look with the meter; **sunlit crown tops 6.3% darker at noon (5 asked)**, 3.2% at 07:00 |
| 11. Browser | Runs; the resolve at 16 textures and 8 storage buffers |

- **Seen** (view 1 at noon looked at, rerun): where every trunk and leaf was lit alike, crowns now have depth, trunks stand in shade with flecks of sun, and the stand reads as an interior. The floor is close to black, the litter's texture being dark already.
- Seven new self-test lines, each seen to fail under a deliberate break. The self-test renderers that compare exact pixels run with the indirect light off; no bound was loosened.
- **Clean benchmark with it** (rerun, idle GPU, Metal, GPU ms, views 0 / 1 / 2, default build): 16.43 / 13.56 / 6.25 at 1920x1080 and 21.70 / 16.68 / 8.38 at 3024x1964; before it 15.51 / 12.70 / 5.67 and 20.77 / 15.75 / 7.70. The latter settles the canopy's cost too: 1.6 / 0.6 / 1.1 ms at 1920x1080 and 1.7 / 0.8 / 1.1 at 3024x1964 over the writer's clean figures without it (2 and 4 asked), so the canopy's checks 1 and 2 are met.
- **Rerun on the merged tree**: engine tests 55 of 55 steps, sample tests 21 of 21; self-test on Metal and Vulkan at three sizes, 344, 344 and 343 lines, none failing, and with scanned assets 344, 343 and 342; Vulkan's validation layer loaded and silent; the browser 654 lines with and without compressed textures.
- **Owed**: check 2's cost; the history's copy pass (0.6 ms in the pass timings, a ping-pong would drop it); crown interiors over-lit at clumps under a metre; sunlit crown tops; leaf undersides; the meter's open-ground level was set from the sample's views.

## Milestone 11 plan: grass and ground clutter

Done when: the ground layers a game says grow grass are covered by blades generated on the GPU each frame, with nothing stored per blade, inside the budget below, and the checks pass.

### Design

| Topic | Choice |
|---|---|
| Blade source | A compute pass each frame, one workgroup per 4 m tile. The CPU picks tiles: a grid inside the radius, each box tested against the frustum, at most 4096. The pass reads the height field and the ground weights the terrain already binds. (Sucker Punch, GDC 2021; Guerrilla, GDC 2017.) |
| Where blades go | Each tile runs a low-discrepancy sequence with its own offset, its points jittered in their cells; a blade is kept while its index is under the tile's quota, density at that distance times area times the layer weight. Nearer, blades are only added, and each grows in over the last quarter of the quota. |
| Clumps | A 0.9 m Voronoi grid sets a height factor and a lean away from the clump's centre, with soft borders. |
| Blade shape | A quadratic Bezier strip with tapered width and normals rounded across the blade and towards the ground's up (Jahrmann and Wimmer 2017). 15, 7 and 3 vertices, switching at 6 and 18 m scaled by the projection; 16 blades an instance. |
| Density | 400 blades a square metre to 4 m, then falling as 4 m over distance while width grows, so coverage holds. |
| Far end | 60 m scaled by the projection. Over the last quarter blades shrink, their colour goes to the layer's mean, which the ground texture already fades to, and their normal to up. |
| Target | A new id class in the visibility buffer drawn as the terrain is: ids and depth in visibility pass one, shaded in the forward pass at equal depth; the resolve discards it. Grass pipelines carry their own bindings; the terrain's forward pipeline gains one texture. |
| Anti-aliasing | Blades are static, so reprojection from depth holds. Wind (milestone 12) enters at the blade's tip control point in the vertex shader and will need motion vectors. |
| Shadows received | The cascades, with the offset along the ground's up; plus ambient occlusion inside the sward. |
| Shadows cast | Not in the shadow maps. A screen-space contact pass: 8 steps over 0.5 m towards the sun, for terrain and grass pixels within 60 m. |
| Clutter | The same generator as a second kind at low density writes position, yaw and scale into reserved instance slots of the cluster path (ferns, logs, stumps, stones). Second part; not trialled. |
| What a game writes | A ground layer names what it grows: blades with density, height and colour, and meshes with a count per 100 square metres. |
| Browser | The same passes; each level's start comes from a uniform, since core WebGPU has no first instance. A smaller radius and density for the web world. |
| Memory | 16-byte blades, 256 thousand far, 64 thousand mid and 16 thousand near slots: 5.2 MB. Blades past capacity are dropped and counted. |

### Checks

1. A meadow at eye height: at most 2.0 ms added at 1920x1080 and at 3024x1964.
2. Views with no grass near (bench views 0 and 1): at most 0.5 ms added; the hilltop at most 2.0 ms.
3. The contact pass: at most 0.5 ms at either size.
4. Blade counts printed by the benchmark: the meadow at most 200 thousand at 1920x1080, none dropped.
5. No line where grass ends: grass less ground luminance in 20-row bands changes at most 5 of 255 between neighbours; in a moving sequence the fade band differs frame to frame no more than the near field.
6. Still camera under anti-aliasing: frame to frame at most 1.5 of 255 on average and at most 1% of pixels off by more than 8.
7. Blade roots on the drawn terrain triangles within 1 mm.
8. Nothing where the maps say none: views 0 and 1 identical to grass off; at most 0.1% of grass where rock or pebbles weigh over 0.3; at most 5% where tree density is over 0.5; none in the stream.
9. Shadows on grass: shadowed over lit luminance at most 0.5 on the hilltop.
10. The browser draws grass inside check 1's budget at its size.

### Trial results (Metal, M1 Pro, 19 December 2026; from the trial's report, on a GPU shared with other work, lowest of 5 runs)

Frame GPU ms in a meadow at eye height:

| Configuration | 1920x1080 | added | 3024x1964 | added |
|---|---|---|---|---|
| No grass | 11.59 | | 14.83 | |
| Id class, 1 blade an instance | 13.70 | 2.12 | 16.78 | 1.92 |
| Id class, 16 an instance | 12.72 | 1.13 | 16.00 | 1.17 |
| Forward, 16 an instance | 12.63 | 1.04 | 15.80 | 0.97 |
| **Id class, 16, contact shadows of 8 steps** | **13.14** | **1.55** | **16.44** | **1.61** |
| The same at 800 blades a square metre | 14.34 | 2.75 | 17.70 | 2.87 |

- **The id class is chosen over forward** though forward is 0.1 to 0.2 ms cheaper: contact shadows need grass depth before shading, the resolve has no binding room, and terrain under grass is not shaded twice.
- **Bench views** gain 0.13 / 0.25 / 1.41 ms at 1920x1080. View 1 spends 0.18 ms generating nothing over 211 tiles and 0.17 ms in the contact pass: tiles with no weight must leave early and the contact pass be skipped when nothing is near.
- **Generation** costs 0.36 ms for 144 thousand blades. Batching 16 blades an instance saves about 1 ms; 32 saves no more.
- **Contact shadows are needed**: without them sunlit ground shows as pale gaps between blades.
- **Seen in the frames**: a convincing sward to about 45 m, fading without a line (largest band step 4.3 of 255). At 200 blades or with density falling as distance squared, rows show at 30 to 50 m. Clump borders read as bare stripes close up. Grass in shadow is too bright: shadowed over lit 0.72 as patched, 0.56 with normals rounded towards up, against the bare ground's 0.23; ambient occlusion is still owed.
- **Checks measured**: 1 (1.55 / 1.61), 2, 3 (0.32 / 0.40), 4 (144 thousand), 5's still part, 6 (1.25, 0.94%), 8 (views 0 and 1 bit-identical; 0.095% on rock; 3.4% under trees). Not checked: motion and popping at the level switches and the fade, the browser, Vulkan, clutter, streams and steep slopes, a height readback.

### Work split

1. Blades: `src/render/grass.zig`, `shaders/grassgen.slang`, `shaders/grass.slang`, `shaders/contact.slang`, with small edits to the shared shaders, the terrain, the renderer, the game interface and both entries. After milestone 8's canopy lands, since both touch the terrain.
2. Clutter from scanned meshes through the same generator.

### Results of part 1: grass blades built (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Built** as the design says: a CPU pick of 4 m tiles in the frustum; a compute pass that makes the blades each frame from the height field and the ground weights (16 bytes a blade, three lists, blades past a list's capacity dropped and counted); quadratic Bezier strips of 15, 7 and 3 vertices switching at 6 and 18 m, 16 blades an instance, drawn as an id class of their own and shaded forward; 400 blades a square metre to 4 m, thinning with distance, out to 60 m; a screen-space contact pass of 8 steps over 0.5 m for terrain and grass near the camera. A ground layer says what it grows (`blades`: density, height, colour); the sample's meadow grows grass; `--without grass`.
- **Second round, for the cost**: mid and far blades are lit once a blade at root and tip by a compute pass after the cascades and the gather, and the forward pass interpolates; only the near level shades a pixel. Past the mid level blades thin to 35% and widen to keep their cover. The contact pass runs at half size with a fixed offset a pixel (an offset a frame failed the still-camera line). Vertex outputs shrank, which mattered as much as the light pass.
- **Under indirect light** grass gathers with the ground's up normal and is not splatted into the clipmap; the sward's own occlusion of the sky was dropped. Blades keep a quarter of their specular near the eye and none once they have the ground's look, which removes a white sheen on backlit grass at 07:00; they fade to the ground's look over the whole radius.

| Check | Result |
|---|---|
| 1, 2, 10. Cost added (2.0 ms asked) | Meadow 1.62 to 1.67 ms at 1920x1080 and 1.89 to 1.94 at 3024x1964 (one run 2.0); hilltop 1.54 to 1.57 and 1.79; views 0 and 1 within noise; the browser's meadow 0.75. Lowest of 2 to 3 runs on a shared GPU. First round: 2.4 to 2.75 |
| 3. Contact pass | 0.18 ms at 1920x1080 |
| 4. Blades | 93,347 in the meadow at 1920x1080, none dropped; lists sized from the surface's height at creation |
| 5. Fade | Steps between bands 4.74 and 4.22 (5 asked) |
| 6. Still camera | Mean 0.41 to 0.52 of 255; 0.48 to 0.70% of pixels over 8 (1 asked) |
| 7. Roots | Within 0.15 mm of the drawn terrain |
| 8. Placement | First round: views 0 and 1 unchanged but for 8 pixels by 1; grass weight 0.1% where rock shows, none on the stream's bed. Not remeasured |
| 9. Shadowed over lit | 0.20 (0.5 asked; 0.47 in the first round) |

- **Found in the merge's rerun and fixed here**: the light pass packed its colours with `f32tof16`, for which slangc declares 16-bit float and integer types in SPIR-V; the validation layer reported 4 errors (a Vulkan device need not have them). Half floats are now packed by hand. A variable slangc warned might be read unset is set.
- Ten new self-test lines, each seen to fail under a deliberate break but one: with blades already wearing the ground's look at the radius, nothing fails when the shrink at the far end is removed.
- **Seen** (the meadow at noon and a stream's bank looked at, rerun): a continuous sward that passes into the ground's texture with no line; the bed bare, grass on the banks. Sparse blades stand in the water's shallow edge, where the ribbon reaches past the bare bed: generation does not know the water's level. The writer reports the contact shadows at one's feet as a fixed fine grain that will slide over the ground as the camera moves (not looked at in motion), and a fast run smearing under anti-aliasing in the middle distance.
- **The browser's stack was raised from 8 to 9 MB**: its Debug build overflowed before the grass's test ran and the cause was not found; main alone is within about 256 KB of the old limit.
- **Rerun on the merged tree**: engine tests 61 of 61 steps, sample tests 21 of 21; self-test on Metal and Vulkan at three sizes, 360, 360 and 359 lines, none failing, and with scanned assets 360, 359 and 358; Vulkan's validation layer loaded and silent after the fix; the browser 686 lines with and without compressed textures.
- **Owed**: blades in the water's edge; what fills the browser's stack; lists that follow a window made taller; clean costs; wind (milestone 12); scanned clutter (part 2).

## Milestone 12 plan: weather

Done when: one weather value on the environment drives fog, a cloud layer with its shadow on the ground, wet surfaces and wind in the trees; clear weather costs and looks what it does today; and the checks pass.

### Design

| Topic | Choice |
|---|---|
| State | `Environment.weather`: cloud cover, cloud depth (optical thickness) and height, fog and mist density, base and falloff, wetness, snow (a dusting of single grains, by the share of level ground they hide), wind speed and direction; `Environment.seconds` in 64 bits drives drift and wind. Presets (clear, partly, overcast, foggy morning, after rain) are plain values and a transition blends them field by field. Cover and depth change in steps of about half a second, since each change rebuilds the sky's view and irradiance tables (0.9 ms). |
| What follows by itself | The sun under cloud is the mean transmittance over the cloud map and scales direct light in haze and fog; the sky's irradiance blends its upper directions to the cloud base; the cloud base is lit by the sun through it (two-stream diffuse transmission) and the ground below; the exposure meter counts all three. |
| Fog | Exponential height fog and a second thin mist layer in closed form a pixel, inside the haze every pass already shares, so water and grass get it too. Lit by the sun's share with a forward lobe and an even field from sky and ground. Written with two exponents, since the plain form gives NaN looking far down onto fog from above. No froxels. (Wenzel 2006; Quilez.) |
| Clouds | One flat layer at a height. A tiling noise map in spare rows of the sky's table texture over a 12 km tile, scrolled by an offset the CPU wraps in 64 bits and never rebuilt. Drawn in the sky's radiance: meet the plane, read the thickness, thin it towards edges, blend to the mean by 40 km. No ray march. (Unity's cloud layer; volumetric clouds are a later desktop upgrade at about 2 ms.) |
| Cloud shadow | The sun's visibility times the cloud's transmittance read from the same map along the sun: shading only, cascades untouched, and the shadow agrees with the drawn clouds by construction. |
| Wetness | One value in shared shading: albedo darkened by porosity taken from roughness, roughness pulled towards a water film, leaves half as much, more on faces that look up; the ground has its own rule (albedo times 0.45, roughness to 0.75). Puddles left out until there are reflections. No rain particles. (Lagarde 2013.) |
| Wind | Displacement in the visibility pass's vertex stage and identically in the resolve's rebuild of the triangle, with no baked weights: a bend along the wind growing with height squared, a scrolling gust field of 40 m cells, a phase from the instance's position, branches bobbing with distance from the trunk's axis, flutter on leaf materials. Phases computed on the CPU in 64 bits. Fading to nothing by a distance (not trialled). (Sousa 2007; Ghost of Tsushima 2021.) |
| Wind and bounds | Instance spheres grow by the reach at their top; cluster spheres move with the wind at their centre and grow by the bend's spread: 10% more pairs drawn at 1920x1080 and 17% at 3024x1964, against 27% for a constant growth a material. Far voxels bend with their plant. |
| Wind and shadows | Cached cascades stay still and the resolve looks shadows up at the rest position, so a swaying leaf keeps its light (Unreal's rigid cache behaviour). Wind in the cascades costs 6 ms more in view 1. Since 27 December 2026 the cascades are drawn as the wind stands: the finest every frame while it blows, of the others the one furthest behind ([forest-rendering.md](forest-rendering.md)). |
| Wind and anti-aliasing | Last frame's wind recomputed from the id in the anti-aliasing pass on top of depth reprojection; grass can reuse it. |
| Bindings | The resolve stays at 16 textures and 8 storage buffers; anti-aliasing gains the ids and two buffers. Memory about 150 KB. |

### Checks

1. Clear weather with no wind: the frame bit for bit what it is today in views 0 to 2 with anti-aliasing on and off, and within 0.1 ms. This needs shader variants without weather and without wind: a uniform branch is not enough.
2. Fog against a numeric integral within 1e-5 at known distances, and no NaN or infinity from 0 to 20 km, 0 to 2 km above the base, in every direction.
3. Overcast noon (cover 1, depth 30): the sun's transmittance under 0.01 and the meter 1.0 to 2.5 EV down.
4. Cloud drift equals wind times time wrapped by the tile; with a still camera the cascades are redrawn no more than the first 4 times.
5. Wind bounds: no pixel differs between culled and unculled at 20 m/s over 4 frames in views 0 to 2.
6. Still camera under wind: fine detail (mean of 4 times a pixel less its 4 neighbours, on luminance) at least 0.9 of the windless value, and at most 0.2% of pixels changing by more than 8 levels a frame.
7. Moving camera under wind: no trail more than 2 pixels behind leaf edges against the sky.
8. The browser runs all of it.
9. Cost at 1920x1080 and 3024x1964 in views 0 to 2: fog, clouds with their shadow, and wetness at most 0.4 ms each; wind at most 0.5 ms in views 0 and 2 and 1.5 ms in view 1.

### Trial results (Metal, M1 Pro, 19 December 2026; from the trial's report, other agents sharing the GPU, so the steadier 3024x1964 figures are the ones to read)

GPU ms added over the trial's own build with weather at zero, views 0 / 1 / 2 at 3024x1964:

| Part | Added |
|---|---|
| Weather at zero, over the build without it | 0.60 / 0.65 / 0.34 |
| Fog (morning mist) | 0.31 / 0.15 / 0.14 |
| Clouds at 0.45 cover with their shadow | 0.39 / 0.16 / 0.29 |
| Wet 1 | 0.09 / 0.02 / 0.11 |
| Wind 10 m/s, moved spheres | 1.0 / 3.1 / 0.5 |
| Wind in the cascades, no cache, over the build without weather | 5.2 / 9.8 / 3.5 |

- **Check 1 not met by uniform branches**: 0.6 ms at zero, and 3 pixels differ in view 1 (the source not found); a table height that is not an exact multiple shifted about a thousand pixels.
- **Check 2 met**: 2e-8 to 9e-7 in 6 cases; the plain form gave NaN from 1060 m above a mist. **Check 3 met**: 15.34 to 13.69 EV. **Check 4 met**: 4 redraws under clouds and wind, 1224 with wind in the shadows. **Check 5 met** but for one pixel the baseline itself flips.
- **Check 6 fails**: a still camera under wind keeps 0.76 of its fine detail in view 1, with or without wind in the reprojection (which does cut changing pixels from 0.228% to 0.152% for 0.2 ms). Sway and branches cause it, not flutter; distant canopy goes soft.
- **Check 9**: fog, clouds and wetness are inside their bound; wind is far outside in view 1.
- **Seen** (fog and partly cloudy from the air looked at, rerun): the morning mist is right, lying in the valley under a clear ridge with trees standing out of it. The clouds are flat hard-edged cut-outs that turn to streaks near the horizon, and need soft edges and shading of their own before they pass. The trial reports: overcast right but the forest floor too bright, since the sky's light has no occlusion until milestone 10; wet ground right only with the second rule; ground shadows staying still under swaying crowns is not distracting at 10 m/s.
- Not checked: the browser, Vulkan, a moving camera under wind (check 7), the wind's fade distance.

### Work split

After milestone 10 lands, since both rewrite the sky's tables and the shared shading:

1. State, presets, the meter, fog, clouds with their shadow, wetness, and the variants that keep clear weather free (checks 1 to 4, 8, 9). The clouds get soft edges and self-shading.
2. Wind: displacement, bounds, the resolve's rest position, reprojection, the fade distance, a wind response a material (checks 5 to 7, 9). After grass, which shares the reprojection. If check 6 cannot be met, swaying pixels take less history.
3. Left out: rain and snow particles, lightning, puddles (after water's reflections), seasons, volumetric clouds, froxel fog.

### Results of part 1: fog, clouds and wetness built (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Built** as the design says. `Environment.weather` holds cover, depth, height, fog, mist, wetness and the wind's speed and direction, with presets (clear, partly, overcast, foggy morning, after rain) and a blend between two; `Environment.seconds` drives the drift. The sample takes `--weather NAME`; clear is the default.
- **Clouds**: one layer, its map made once into spare rows of the sky's table texture (now 256x536), drifting by an offset wrapped in 64 bits on the CPU, shading the ground through the sun's visibility. Lit from below by a two-stream rule with single scattering through thin parts: darker where thick, lighter at thin edges, fading into the haze at the horizon. Cover and depth are held in half-second steps so the sky's irradiance and the indirect light are redrawn only on those steps. The sun's mean share scales the haze, the fog, the meter and the indirect light's inject; the water reflects the clouds.
- **Fog**: the closed two-exponent form in the shared haze, lit by the sun's share with a forward lobe and an even field computed on the CPU (grey; a marked shortcut: reading it from the table cost 0.14 ms in clear weather too). Not shadowed by trees.
- **Wetness** in the shared shading: the ground darkens to 0.45 and smooths to roughness 0.75, leaves take half, faces that look up take more. No puddles, no particles.
- **Grass** has weather variants of its draw and of its per-blade light pass.
- **Departures from the design**: overcast's depth 60, not 30 (at 30 the meter fell 1.4 stops); 549 KB more sky texture against 150 KB planned; clouds seen from below only.

| Check | Result |
|---|---|
| 1. Clear weather unchanged | Views 1 and 2 identical to main's build but for 2 pixels by 1 at 3024x1964 with anti-aliasing, within main's own run-to-run difference; view 0 differs by what main differs from itself. Cost within 0.1 ms but one median (+0.12, view 1 at 1920x1080) |
| 2. Fog against a numeric integral | Worst error 1.8e-5 over 3,116 cases, none not finite |
| 3. Overcast | Sun's share 0; the meter 2.06 stops down |
| 4. Drift and the cascades | Drift fits R2 0.997; no cascade redrawn by weather |
| 5. Cloud shadow against a probe | R2 0.9955 over 5,100 points |
| 6. Wetness on probe cards | Ground 0.50, a card facing up 0.72, a standing card 0.83 of dry |
| 8. Cost over main (GPU ms, views 0/1/2) | Clouds with shadow 0.25/0.22/0.26 at 1920x1080 and **0.44 to 0.6**/0.23/0.29 at 3024x1964 (0.4 asked); fog 0.18/0.20/0.20 and 0.19/0.16/0.22; wetness 0.09/0.11/0.12 and 0.12/0.06/0.11; overcast, all together, 0.36/0.32/0.32 and 0.45/0.19/0.40. Medians of undisturbed runs among six, on a GPU others used at times |

- Seven new self-test lines, each seen to fail under a deliberate break.
- **Seen** (rerun: partly cloudy from the air, and a foggy morning in the meadow, from the merged build): soft-edged clouds with darker centres, their shadow dimming the slopes; fog thickening through the trees with the grass taking it. From the writer's frames: after rain the hilltop's grass is very dark; the silver lining toward the sun is weak; a foggy morning on the hilltop looks nearly clear because the fog lies low. **Overcast from the air shows dark stripes along the terrain's contours on the forest**: the indirect light's, there before this part and plain once all light is indirect (see the validation log).
- **The browser's stack was raised again, to 10 MB**: the self-test's setup holds 7.75 MB of frame in a Debug browser build on main.
- **Rerun on the merged tree**: engine tests 61 of 61 steps, sample tests 21 of 21; self-test on Metal and Vulkan at three sizes, 367, 367 and 366 lines, none failing, and with scanned assets 367, 366 and 365; Vulkan's validation layer loaded and silent; the browser 700 lines with and without compressed textures.
- **Owed**: clouds' cost in view 0 at 3024x1964; the even field's colour; clouds from above; fog shadowed by trees; browser frames not looked at; wind (part 2).

### Results of part 2: wind built (20 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Built** as the design says. Trees, bushes and grass bend with height squared, gust in a 40 m value-noise field that scrolls with the clouds, sway at a phase each instance, bob at their branches and flutter at their leaves; the visibility pass's vertex stage and the resolve's rebuild of the triangle run the same `windOffset` (`shaders/shared.slang`). Time is wrapped in 64 bits on the CPU (`src/render/wind.zig`).
- **A response for each material**: `Renderer.setWind(mesh, material, Response)`, which a game sets through `WorldKind.wind`. The sample's broadleaf, conifer and shrub have wood and foliage values; rocks stay still.
- **Bounds**: instance spheres grow by the reach of their top; cluster spheres move with the bend at their centre and grow by its spread; the cone test widens by the tilt the wind can give a surface. Far voxels, the canopy and the level of detail stay at rest.
- **Shadows and indirect light** are looked up at the rest position and the cached cascades stay still. Grass leans and ripples in the same gust field, its lean packed in 10 bits a blade at generation so every distance and the per-blade light agree.
- **Anti-aliasing**: the wind variant recomputes last frame's wind from the pixel's id on top of the depth reprojection; swaying pixels take at least 0.2 of the current frame.
- **No wind costs nothing**: every wind pipeline is a variant of its own, built on the first windy frame. The sample takes `--wind SPEED` in metres a second; the presets carry their own wind and clear has none.
- **Departure**: the wind fades out by 120 m at a 1080-pixel projection (further on taller views) over a 25% band. Against displacement everywhere at 10 m/s, 990 pixels of view 1 differ by more than 8 levels at 120 m, 16,925 at 60 m and 87 at 240 m. Chosen on those counts, not on cost. Gone since 27 December 2026: trees that stand still beyond a line show more than their cost.

| Check | Result |
|---|---|
| 1. Clear and still unchanged | Views 1 and 2 identical to main's build, with anti-aliasing on and off; view 0 differs by 1 to 5 pixels, as main does from itself. Rerun cost on a free GPU, medians of 3, views 0/1/2: 17.30/14.01/8.11 against 17.22/13.87/8.16 at 1920x1080 and 22.42/17.28/10.38 against 23.07/17.63/10.36 at 3024x1964 |
| 5. Culled against unculled at 20 m/s, 4 frames | Views 1 and 2: no pixel differs. View 0: 0 to 2 pixels by 1 level, where two identical culled runs differ by 42 to 60 |
| 6. Still camera | **Not met.** Without wind 0.41% (view 1) and 0.88% (view 2) of pixels already change by more than 8 levels a frame, over the 0.2% asked. At 10 m/s detail is 0.931 and 0.954 of windless with 3.4% and 1.36% changing; at 20 m/s 0.919 and **0.858** with 5.3% and 1.8% |
| 7. Moving camera | No more than 1 pixel of 4,500 to 13,400 in open sky over 2 pixels from a leaf differs by more than 16 levels, at 0, 10 and 20 m/s |
| 8. Browser | 710 lines with and without compressed textures (rerun) |
| 9. Cost of 10 m/s over still (rerun, free GPU, GPU ms, views 0/1/2) | +0.02/+1.41/+0.27 at 1920x1080; **+0.55/+2.39/+0.68** at 3024x1964, against 0.5/1.5/0.5 asked. View 1 draws 9% more cluster pairs under wind (grown spheres, wider cones), and fewer far trees as voxels |

- Five new self-test lines, each seen to fail under a deliberate break: the bindings' limits, culled against unculled under wind, shadows looked up at rest, reprojection under wind, and still air bit for bit on the windless variants.
- **Seen** (rerun, from the merged build): at 20 m/s on the hilltop the grass leans downwind and the near branch droops a little while the conifer hardly bends and the trees' shadows stay where they were; the meadow's grass lies over in waves. From the writer's frames: inside a crown at 20 m/s with the camera moving, close leaves show stepped edges and blotches, which a frame without anti-aliasing shows too (the alpha test's hash).
- **Rerun on the merged tree**: engine tests 61 of 61 steps (31 tests), sample tests 21 of 21; self-test on Metal and Vulkan at three sizes, 372, 372 and 371 lines, none failing, and with scanned assets 372, 371 and 370; Vulkan's validation layer loaded and silent; `leaks` at exit of a windy benchmark: none.
- **Owed**: the cost in view 1 and at 3024x1964; check 6, whose 0.2% limit the windless frames do not meet either; close leaves in a moving, windy crown; checks 6 and 7 measured at 1920x1080 and one place only.

## Milestone 13 plan: water

Done when: the world's streams carry water that sits level between its banks, shows the bed through it, reflects what is on screen and the sky, and wets its banks, inside the budget below, and the checks pass.

### Design

| Topic | Choice |
|---|---|
| Baked by the world tool | The stream file gains, for each point, the water level and the ribbon's reach on each side. The level is the lower bank crest within 8.6 m less 0.04 m, never rising downstream; channel cells within the half width are lowered to 0.3 m under it, banks untouched; the reach is where the ground rises 0.25 m over the level plus 0.4 m, capped at 9 m and cut short at any hollow beyond the shore. About 0.8 MB for 28 thousand points; the browser embeds it. (River splines with width and depth and a landscape carved to fit: Unreal's Water; Horizon Zero Dawn.) |
| What a game names | `drawWorld`'s `water`: absorption and scattering in units a metre; null for none. |
| Surface | A ribbon along each line, a section a metre of 4 vertices (edge, centre twice, edge), flat across at the level; banks clip it by depth. Chunks of 64 sections with bounds; the CPU drops chunks outside the frustum, past 1.5 km, or hidden by the height field, and the pass is skipped when none is left. 56 thousand triangles in 222 chunks for the sample's world. |
| When | After the opaque scene is shaded, in one pass: a copy of the scene target into a second target at render scale, then the ribbon reading the scene's colour and depth and discarding itself behind nearer geometry. Water writes no depth: anti-aliasing reprojects with the bed's, under 0.3 m below. (Unreal's single layer water; Uncharted.) |
| Ripples | A 256 squared tiling slope map made at start-up from 48 sines, at two scales, moved by two-phase flow-map advection with the baked flow (Vlachos 2010), stronger with speed, flattened in the last 6 cm of depth. |
| Reflection | A linear screen-space march against depth: up to 16 steps at squared spacing, jittered a pixel a frame, 5 bisection steps, faded at screen edges and ray end; traced only where Fresnel exceeds 0.05, the sky's table elsewhere and on a miss (McGuire and Mara 2014). A nearest-depth pyramid for hierarchical tracing, and the voxel clipmap of milestone 10 for what is off screen, come later. |
| Refraction | The view ray bent at 1.33 to the bed's height; the unbent pixel where the sample lands in front of the water. Transmittance from the true path to the bed; in-scatter from sun and sky; the submerged bed darkened as wet. (Sousa, GPU Gems 2; Unreal.) |
| Shore, glint, shadows | The water fades to a wet bed over the last 6 cm of depth; a GGX sun glint shadowed at the surface; shadows on the bed show through as already shaded. |
| Wet banks | In the water pass, within the ribbon's footprint: what stands from 0.05 m under to 0.25 m over the level within 3 m is darkened and given a sky sheen (Lagarde 2013). One place for terrain and rocks, since the resolve has no free binding. |
| Under anti-aliasing | The water's clock steps a sixtieth of a second a rendered frame, so runs repeat. Water writes an alpha over 1 that raises the history's blend to 0.3, so ripples do not smear (Unreal's responsive flag). |
| Bindings | 6 sampled textures and 1 storage buffer in the water shader. |
| Memory | The second scene target 16.6 MB at 1920x1080 and 21.1 MB at 3024x1964; ribbon 2.5 MB; ripples 0.35 MB. |

### Checks

1. Along the stream at eye height with water over 30% of the screen: at most 1.5 ms added at 1920x1080 and 2.0 ms at 3024x1964. A view with no water: no water pass and at most 0.1 ms. View 0, the stream far off: at most 0.25 ms.
2. Over the baked file and the carved heights: no section shallower than 0.25 m at its centre; no ribbon edge over ground more than 1 cm under the water; no ground under the level beyond the ribbon's ends.
3. With ripples off a bright marker is reflected within 2 pixels of where its mirror point projects.
4. A probe evaluates the water's transmittance within 0.001 of the closed form at 0.1, 0.3 and 1 m.
5. Under canopy with water to the top of the screen: water within 5% of the screen's edge at most 1.1 times as bright as water just inside.
6. Still camera, 6 frames: pixels changing by more than 8 levels at most 1% with the clock frozen and 2.5 times the same view without water; at most 1.5% with it running.
7. The browser draws the stream with no validation error.

### Trial results (Metal, M1 Pro, 19 December 2026; from the trial's report, medians of 3 on runs that did not overlap another agent's)

Along the stream, water over 34.6% of the screen, GPU ms of the water pass:

| Variant | 1920x1080 | 3024x1964 |
|---|---|---|
| Trace every pixel, 32 steps | 1.64 | 2.36 |
| Trace where Fresnel exceeds 0.05, 32 steps | 1.29 | 1.77 |
| **The same, 16 steps** | **0.98** | **1.34** |
| No trace, sky only | 0.51 | 0.67 |

- **Whole frame**: 6.03 to 7.26 ms at 1920x1080 and 8.77 to 10.46 at 3024x1964 with the gated 32-step trace. In view 0 the pass costs 0.18 and 0.20 ms, nearly all the copy; views 1 and 2 draw no water pass once chunks are tested against the height field.
- **16 steps against 32**: 0.8% of pixels differ by more than 8 levels at noon and 1.3% at 07:00; the frames look the same.
- **Stability**: pixels changing by more than 8 levels a frame, 0.16 to 0.34% without water, 0.45 to 0.68% with the clock frozen, 0.85 to 1.16% running.
- **Today's stream data cannot hold water**: a level of bed plus a constant is held by both banks at only 82% of points; a ribbon built at load floats or ends over lower ground at 8.3% of its sides, by up to 1.9 m, because downstream valley floors cut below upstream banks and tributary beds are clamped to the main bed. Hence the level and the carve in the bake.
- **Seen** (the 07:00 frame looked at, rerun): shallow clear water with the bed's stones under it, leaf shadows on the bed, trees and boulders mirrored in the far reach, boulders dark at the waterline. At noon the near water reads as wet stones more than water (Fresnel is low looking down at 0.3 m of depth), and no sun glint appeared in any view tried.
- Not checked: the browser, Vulkan, checks 3 to 5 as numbers, a moving camera, the ribbon's build time.

### Work split

1. World: the level, carve and reach in the world tool's stream step, the stream file's new version with a round-trip test, check 2 as a test, the browser's embed and the engine reading the file.
2. Drawing: `src/render/water.zig`, `shaders/water.slang`, `shaders/watercopy.slang`, a hook after the opaque pass, the responsive blend in anti-aliasing, the game interface, check 4's probe. After milestones 10 and 11 land, since all three touch the renderer.
3. Left out: waves, wading ripples, caustics (the resolve has no binding for them), rain rings (milestone 12), foam, an underwater camera.

### Results of part 1: the stream's water baked (19 December 2026; the writer's numbers unless marked rerun)

- **Built**: the world tool's stream step now ends with a water step on the carved heights. The level is the lower of the bed plus 0.3 m and the lower bank crest within 8.6 m less 0.04 m, never rising downstream; a tributary's mouth takes the main stream's level and the main stream below a join is capped at the tributary's. Samples inside the half width, and the four under each point, are lowered to 0.3 m under the level, never raised. Levels and lowering repeat until nothing moves: 6 passes on the 8 km world, 3 on the 2 km one. Each side's reach runs to where the ground stands 0.25 m over the level plus 0.4 m, capped at 9 m and cut short at a hollow.
- **Departures**: the level is capped at bed plus 0.3 m, since the plan's literal crest rule flooded the valley floor (median depth 0.51 m, hollows behind banks from 975 to 1,540); the four samples under a point are lowered too, without which 2,156 centres stayed shallow; each line carries how far its ribbon reaches upstream of its source, since ground lay up to 3.7 m under the water there; there is no flow speed, flow is the order of the points.
- **File**: the stream file's version 2 holds for each line its source reach and 28-byte points (position, bed, half width, level, reach left and right); the old version is refused with a message to bake again. The engine's world exposes the lines; the browser embeds the file (788 KB for the 8 km world, 140 KB for the 2 km one).
- **Check 2 met** on both worlds, as tests in the sample's test step:

| 8 km world | Before | After |
|---|---|---|
| Centres shallower than 0.25 m | 5,838 of 28,130 | 0 |
| Edges over ground more than 1 cm under the water | 4,509 of 56,260, worst 1.89 m | 0 |
| Ends with ground under the water | 4 of 8 | 0 |
| Levels rising or mouths off level | 3 | 0 |
| Depth at centre, m (min / median / max) | 0.012 / 0.296 / 1.762 | 0.295 / 0.337 / 0.687 |

  Each test was seen to fail under a deliberate break. Reported and not checked: ground under the level behind a bank past the ribbon's edge, at 975 of 56,260 sides, worst 0.94 m, which the drawing must clip by depth.
- **The world moved a little**: 13,024 height samples lowered by a mean of 0.15 m and at most 1.02 m, none raised; a few thousand bytes in each density, ground and canopy map; 252 of 1,024 region files; instance counts by at most six a kind; the pinned world hash and a handful of self-test counts with them, no bound loosened. The world tool's time (about 14 s) and peak memory (710 MB) are unchanged.
- **Seen** (the writer's frames): a shallow groove along the pebble bed, no trench with vertical walls, no pebbles off the bed, no rock left hanging.
- **Rerun on the merged tree**: engine tests 52 of 52 steps, sample tests 21 of 21; self-test on Metal and Vulkan at three sizes, 337, 337 and 336 lines, none failing, and with scanned assets 337, 336 and 335; Vulkan's validation layer loaded and silent; the browser 640 lines with and without compressed textures.

### Results of part 2: the water drawn (19 December 2026, Apple Silicon Mac; the writer's numbers unless marked rerun)

- **Built** as the design says: the ribbon from the baked level and reach in chunks of 64 sections, culled on the CPU by frustum, 1.5 km and the height field, no pass when none is left; one pass after the opaque scene of a copy of the scene target and the ribbon, which reads colour and depth, writes no depth and discards itself behind nearer geometry; ripples from a 256 squared slope map of 48 sines in two-phase flow at a speed from the level's fall; refraction with absorption and in-scatter over the true path; the shore fade, the shadowed sun glint, wet banks. 6 textures and 1 storage buffer. A game names its water in `drawWorld`; `--without water` and `--without ripples`.
- **Departures**: the reflection march keeps 16 steps but spaces them squared along the ray over 60 m, splits a step that lands behind the scene in 3 and refines by 5 bisections, taking a hit only within 1% of depth (0.4 m at least): the trial's screen-spaced march missed thin things at grazing angles and put a test card's reflection 5 to 15 pixels off. The responsive blend applies only where ripples span two pixels or more, since everywhere it let ripple aliasing through (0.689% of pixels changing against 0.278% dry). The meter, anti-aliasing and the tone pass read the water's target when the pass drew. The self-test's water renderer lives on the heap: one more renderer inline overflowed the browser's stack.

| Check | Result |
|---|---|
| 1. Cost | Along the stream **+1.57 ms at 1920x1080 (1.5 asked)**, +1.84 at 3024x1964 (2.0 asked); view 0 **+0.26 at 3024x1964 (0.25 asked)**; views without water draw no pass. Splitting a step in 4 cost +1.96; in 2 lost a quarter of the card's reflection at 720 rows |
| 2. Level | Met in part 1 |
| 3. Mirror point | 1.25 px at 720 rows, 1.94 at 1080, 2.99 at 1964: the self-test's bound scales with the frame's height, 2 px at 1080 rows. The reflected area is 0.90 to 0.96 of the mirror image's |
| 4. Transmittance | Equal to the closed form at 0.1, 0.3 and 1 m |
| 5. Edge brightness | Not measured |
| 6. Still camera | In the stream view at 1920x1080: 0.312% of pixels changing with the clock frozen (1 asked), 1.12 times the dry view (2.5 asked), 0.81% running (1.5 asked) |
| 7. Browser | Runs, 666 lines |

- Six new self-test lines (bindings, the transmittance probe, chunk culling away and behind a ridge, the mirror, the still camera), each seen to fail under a deliberate break. The still-camera line does not catch the responsive blend applied everywhere; only the stream view's measurement does.
- **Seen**: at 07:00 along the stream (looked at, rerun) clear shallow water over the bed's stones with leaf shadows on the bed and trees mirrored in the far reach. The glint works facing the sun. In a view from just over the surface (looked at, rerun) the water beside a large rock at the screen's edge falls back to pale sky with a hard jagged border and visible grain: the march misses what leaves the screen, and the per-pixel jitter shows up close. The writer reports near water at noon still reading as wet stones under a light tint (Fresnel is 2% looking down), edges running in straight sections, and a thin pale sheet over grass at a source.
- **Rerun on the merged tree**: engine tests 58 of 58 steps, sample tests 21 of 21; self-test on Metal and Vulkan at three sizes, 350, 350 and 349 lines, none failing, and with scanned assets 350, 349 and 348; Vulkan's validation layer loaded and silent; the browser 666 lines with and without compressed textures.
- **Owed**: the stream view's 0.07 ms; check 5; reflections of what is off screen (the clipmap of milestone 10 is the planned fallback) and the grain up close; the straight edges and the sheet at sources.

## Cost plan: the visibility pass

The targets are 16.7 ms at 3024x1964 and 7 to 8 ms at 1920x1080 on the M1 Pro. On 20 December 2026 the frame took 17.3/14.0/8.1 and 22.4/17.3/10.4 GPU ms (views 0/1/2, default art, free GPU); with scanned art view 1 is the heaviest at 17.4 and 23.8.

### Trial results (Metal, M1 Pro, 20 December 2026; from the trial's report, medians of 3 interleaved runs on a GPU others used, so compare within a row's campaign)

- **Where it goes**: the visibility pass, and in it vertex invocations: each cluster pair costs its 384 index slots whatever its triangle count. Drawing twice the indices added 7.6 ms in the scanned forest view. In the forest view 82% of drawn triangles win no pixel; from the air distant wood draws 58 triangles a pixel it wins.
- **Pass times mislead**: skipping the tone pass or the indirect light's history copy changes the frame by about nothing; the anti-aliasing is 0.6 to 1.4 ms.

| Lever | 1920x1080, default art | 1920x1080, scanned | What the picture loses (mean difference of 255) |
|---|---|---|---|
| As it is | 17.2 / 14.1 / 8.0 | 15.0 / 17.4 / 8.1 | |
| Wood's error doubled | 16.6 / 12.6 / 8.4 | 14.6 / 15.3 / 8.5 | Scanned view 1: 2.0, a few thin far branches; 93 K to 58 K pairs |
| Voxels coarsen up to 2 pixels, not 1 | 14.1 / 14.1 / 7.9 | 13.1 / 17.4 / 7.9 | View 0: 1.1, the far hill a little smoother; splats 6.8 M to 1.5 M |
| Occlusion tested two pyramid levels finer, over every texel | noisy / 13.3 / 8.4 | 15.2 / 16.2 / 8.2 | None: still conservative |
| Error 1.5 pixels everywhere | 15.9 / 11.4 / 8.0 | noisy / 14.0 / 8.3 | 3.0 to 4.9; not checked in motion |
| The first three | 13.4 / 11.2 / 7.75 | 12.7 / 12.7 / 7.9 | About 1.1 / 2.0 / 0.2 |
| The first four | 12.0 / 9.3 / 7.8 | 14.1 / 10.6 / 7.8 (against 16.7 / 18.2 / 8.8 in that campaign) | 3.9 / 6.1 / 0.5 |
| The first four at render scale 0.75 | 8.0 / 7.1 / 5.7 | 9.4 / 7.7 / 6.0 | About 5: softer |

- At 3024x1964 the first three give 18.8/14.8/10.2 (default art) and 18.2/17.1/10.7 (scanned); the first four 15.7/12.2/10.5 and 15.8/13.4/10.0, inside 16.7.
- **No use**: pixel floors for rocks and wood, a non-conservative occlusion fill, a nearer or farther hand-over to the canopy, skipping water. Halving the terrain's range saves 0.4 to 0.8 ms in places.
- **Not built in the trial**: draw lists by triangle count (the unused index slots cost 2.3 ms in the scanned forest view; four size classes would leave 0.6), and mesh shaders (desktop only).
- **Pitfall**: scaling stored errors after the bake's sort by parent error breaks the selection's early stop (a tree's shadow vanished). Scale in the bake before the sort, or at the test.

### Design

1. Wood's error doubled, in the bake before the sort.
2. Voxels coarsen up to 2 pixels.
3. The finer occlusion test.
4. Draw lists by triangle count, in four size classes.
5. The default error at 1.5 pixels only if a moving camera shows no popping; the render scale below 1 at 1920x1080 is a choice of look, left to the game.

Self-test lines to hold them: parent errors stay sorted within each selection list; the finer occlusion test's frame is identical with no more pairs; splats, pairs and triangles at fixed views under set ceilings; the size classes sum to the total and none overflows.

## Earlier integrated forest on the codex/forest branch

This section supersedes the status labels in earlier milestone results for this branch. The original milestone measurements remain above for comparison. The combined scene runs, but the frame targets and several visual checks are still open.

### Recovery and implementation

Weather part 1 reached main in `8fd5069` while the review was underway. The integration branch includes the in-place self-test setup and 4 MB browser stack from `085f793` and the indirect light correction from `d46c7f6`. The grass, stream and lighting experiments predate their integrated versions. The older wind experiment supplied the gust field, deformation and motion reconstruction. The other working directories were left intact.

- **Streaming.** Version 3 of the world index records a count per region. The loader also accepts version 2. It compares the cost of a uniform pool with reserving individual slots for the largest regions and a smaller common pool. The layout is fixed before streaming starts. Main, shadow and indirect lighting dispatches skip the empty tail. Interior gaps still cost work. The benchmark reports the last contribution count for each indirect light level, including excess above 262,144.
- **Ground cover.** The GPU draws broad and narrow blades and flowering stalks. A separate scalar density field controls the tip color and distant ground tint. The sample reserves some understory placements for ferns and stumps, streamed as ordinary meshes. Its seed-one desktop world has a winding trail between the meadow and stream. This preserves the total tree count but changes placements near the trail. Fern and stump substitutes use the generated shrub and rock.
- **Resize and banks.** The blade buffers reserve two times the 1080-row capacity. The renderer repartitions them as the projection changes and caps the distance scale at two. This avoids changing bindings mid-frame at the cost of about 21 MB of blade and lighting storage. A sparse 4 m grid takes the highest water vertex of every overlapping triangle bounding box. Grass roots below that conservative bound are rejected. This can leave dry pockets bare on steep banks.
- **Motion.** Wind deforms two-sided alpha-tested foliage in visibility and resolve, and the temporal filter reconstructs the previous leaf position from the nearest depth and ID. Grass receives a more responsive blend. Its roots stay fixed. Cached shadows use the rest pose. The current implementation leaves opaque wood and distant voxels still. Weather and ripples advance by elapsed time during play and a fixed step during capture.
- **Water and sky.** The source extension fades into the dry scene. Screen-edge reflection fades use a smooth curve and local irradiance reduces bright fallback reflections in shade. The sky takes two more samples above the base of the cloud layer. It still uses a layer approximation.
- **Quality.** See the [sample options](../examples/forest/README.md#explore-the-forest) and [comparison tool](../examples/forest/tools/compare.py). Each setting fixes the internal resolution scale, cluster error and blade range. An explicit scene scale or error overrides that setting.

### Validation on M1 Pro

The engine test build completed all 61 steps. The sample completed all 21 steps, including reproducibility on one, three and ten threads in Debug and ReleaseFast. The output digest changed with the new index and understory kinds. A separate check read all 1,024 region headers and matched them to the per-region counts. The desktop world contains 745,237 broadleaf trees, 254,763 conifers, 555,351 shrubs, 207,533 rocks, 180,696 ferns and 36,780 stumps.

The 512 m generator exposed an underflow in smoothing when the catchment was too small to reach the source area. In this case the generator now traces upstream using a tenth of the outlet area. It returns an error if there is still no channel. The four-region regression test requests 5,800 trees. Separate bakes placed 6,800 trees in a 512 m square, 28,000 in 1,024 m and 150,000 in 2,560 m. Those are placement tests. A dense patch in an ordinary world and a ten-million-tree run are still needed.

| Runtime | Result |
|---|---|
| Metal with generated content | 373 self-test passes. The exit leak check reported 0 leaked bytes. |
| Metal with local scans | 373 self-test passes. The exit leak check reported 0 leaked bytes. |
| Vulkan through MoltenVK with generated content | 373 self-test passes, no reported validation errors. The exit leak check reported 0 leaked bytes. |
| Headless Chrome WebGPU | Smoke verdict OK with BC textures and with BC support hidden. All seven weather probes passed in each run. |

On the scanned Metal build, four successive 960×540 frames from each of the three benchmark cameras at 20 m/s wind were byte-identical with occlusion culling on and off. This comparison covers occlusion only. The 1280×720 meadow, stream and ridge routes were also captured and inspected.

### Combined scene timings

ReleaseFast, local scanned assets, partly cloudy weather, 300 frames per stationary view. The table shows medians of three run averages in elapsed milliseconds, including initial settling. Both settings used temporal reconstruction. Other builds were active during some runs. The slowest individual frame reached 526 ms. The runs preceded the last adjustment to flared flower tips and the tighter culling bounds for rigid clusters.

| Preset and output | Internal | Aerial | Interior | Hilltop |
|---|---|---:|---:|---:|
| Fast 1920×1080 | 1280×720 | 10.77 | 8.62 | 6.03 |
| Auto 3024×1964 | 2016×1309 | 22.85 | 25.42 | 13.80 |

The aerial and interior views exceeded the 8.33 ms and 16.67 ms budgets. The aerial camera loaded 137,011 instances out of 442,112 reserved and dispatched a prefix of 296,660. The sampled counts showed no draw, lighting or blade overflow. The target resolution and the true internal size must accompany all results.

### Native rendering and individual feature costs

The final implementation at `c34f528` was also measured at full internal resolution with scanned assets. These are single runs of 300 frames per view, not repeated medians.

| Native size | Aerial | Interior | Hilltop |
|---|---:|---:|---:|
| 1920×1080 | 20.24 ms | 22.78 ms | 12.26 ms |
| 3024×1964 | 36.80 ms | 43.15 ms | 19.13 ms |

At the fixed meadow and bank cameras, each effect was timed over three 300-frame blocks on and then off. The differences of the median GPU times were +2.15 ms and +2.18 ms for grass at 1080p and 3024×1964 output respectively. Both exceeded 2 ms. The grass lists dropped zero blades in those samples. Water measured +1.48 ms and +2.06 ms. The larger output was noisy, with individual water-on blocks between 12.77 and 24.27 ms. Neither the 0.06 ms difference to budget nor this camera's water coverage is conclusive. The larger output in the feature tests used automatic reconstruction.

### Remaining checks

- Verify image quality at full speed on the moving meadow, bank and ridge routes. The existing basic temporal checks do not prove 80% moving sharpness, two-pixel wind trails or equivalence to native resolution.
- The flowers still use stylized geometry. The tree palette, crown transitions, cloud depth, path margins and straight shoreline need more visual work. Quantify the reflection edge under canopy, revisit the 5% band and 1.1 brightness ratio, and compare stream cost with water disabled.
- Validate the full preset matrix, resize cycles and sustained browser memory, and run on native AMD and NVIDIA Vulkan hardware. No remote CI result is attached to these local edits. Keep licensed files and generated images out of Git.

## Summer canopy and geometry measurements

The one-million-tree desktop scene remains the target. The scanned bake has 424,578 English oaks, 320,659 European beeches and 254,763 conifers. Beech and oak mix in stands about 85 m across. A generation test verifies that the species split preserves every instance transform. The world index names the additional kind even in a portable build where it has zero instances.

The optional [summer conversion](../examples/forest/tools/convert_summer.sh) preserved the original converted assets. Simplifying the beech still left 950,834 wood triangles, more than the whole tree budget. The optional twig pass ranks connected pieces by length and counts their placement multiplicity. This brought wood down to 77,057 triangles and the finished tree to 308,316. Oak came to 360,783 total. The tradeoffs are enlarged individual leaves and occasional unsupported foliage. Beech uses a hazel leaf atlas, and the bark comes from the beech scan.

The sample also grows low, broad leaves in clumps on litter, varies the meadow blooms and keeps a distant tint from the same density map. The sample selects a higher contrast AgX curve and compensates daylight exposure. Cloud structure is still an approximation based on a layer. The near, middle and distant forest use clustered meshes, per-tree voxels and regional canopy maps with no per-tree records at the horizon.

### Geometry changes and limits

The new Fast preset permits two pixels of cluster error, reduces terrain detail range to 62% and begins the regional canopy at 680 m. Its render scale stays at two thirds per axis. Small objects below their configured projected diameter leave selection before cluster traversal. This threshold is off by default for other games. The sampled views had no recorded list overflows. Check thin silhouettes and the apparent-size cutoff in motion when tuning a new scene.

| 1080p output, Fast | Cluster triangles before | Cluster triangles now | Terrain triangles before | Terrain triangles now | Voxel splats before | Voxel splats now |
|---|---:|---:|---:|---:|---:|---:|
| Aerial | 322,785 | 147,426 | 698,368 | 366,592 | 2,479,372 | 2,221,697 |
| Dense interior | 1,904,259 | 814,638 | 638,976 | 319,488 | 983,295 | 1,066,562 |
| Hilltop | 44,423 | 20,477 | 684,032 | 370,688 | 289,481 | 66,555 |

These are last-frame counts on the same cameras. The difference combines new scans, placement, culling and preset changes. The interior trades some extra splats for fewer triangles. The old settings and original oak remain the baseline. Starting the canopy at 480 m lowered the aerial splat count to 1,542,928 but made a smooth band on the hillside. The 680 m transition retains more crown detail. Use `--handover` for A/B tests.

### Local performance

ReleaseFast on M1 Pro, scanned assets, partly cloudy, 300 frames per view. Fast times are medians of three run means. Auto is one run. The GPU shares the machine with other work and cold frames remain in the mean. The rates describe offscreen throughput. No RTX or Radeon hardware was measured here.

| Preset | Output | Scene | Aerial | Interior | Hilltop |
|---|---|---|---:|---:|---:|
| Fast | 1920×1080 | 1280×720 | 8.91 ms | 7.82 ms | 6.36 ms |
| Fast | 3024×1964 | 2016×1309 | 17.93 ms | 15.78 ms | 11.77 ms |
| Auto | 3024×1964 | 2016×1309 | 23.11 ms | 21.78 ms | 12.85 ms |

The aerial scene still exceeds 8.33 and 16.67 ms. The median 95th-percentile intervals for Fast were 9.42, 8.43 and 7.25 ms at 1080p and 19.61, 17.02 and 13.01 ms at the larger output. Reconstruction quality during movement and the discrete GPU targets remain unverified.

An additional Fast trial at 62.5% scale gave 9.37, 7.54 and 6.04 ms at 1080p output and 21.98, 14.58 and 11.62 ms at 3024×1964. The aerial result varied too much to show a saving. The lower scale made the crown transition more visible, so the preset stays at two thirds.

### Checks and next work

- Engine and shader tests completed all 61 build steps, and the sample tests completed all 21. The mixed forest passed 376 Metal checks. Generated content passed 373 Vulkan checks via MoltenVK and both WebGPU configurations, with hardware texture compression available and hidden.
- Next, compare visible splats with pixels won per tile, then test hierarchical rejection of obscured voxel groups. Keep the original skyline and verify it in motion. Improve distant shading and ground cover before raising density.
- A screen-space lighting term is still experimental. Revisit it with a close forest-floor comparison only if the new scene shows a measurable benefit over voxel indirect light. Keep the GPU budget for geometry in the meantime.
- Reproduce the camera route and output resolution on RTX 3080 and RTX 3070 Laptop hardware. Treat RTX 2060 and RX 6400 as proposed lower-end test devices. Record driver, memory, internal size and 95th-percentile frame intervals.

## Desktop reference environment

The [reference build](../examples/forest/README.md#summer-reference-environment) uses a seed-one, million-tree world. Keep downloaded scans and generated art outside Git. Use cameras 0 and 1 for eye-level comparisons and cameras 2 through 4 for the banks, the open hillside and the trail. Capture at native quality with fixed time, weather and camera, then compare moving shots before making geometry or resolution tradeoffs.

### Full crowns, a mixed meadow and sound, 21 December 2026

The places that recreate a reference clip (views 9 to 18) got four trees grown in Blender (`tools/grow_tree.py`), six low plants (`tools/grow_undergrowth.py`), five meadow plants (`tools/meadow_plants.py`), a sward of several kinds of blade, a new cloud map and closed woods of fewer, wider crowns. The detail tone curve lost a bluish floor of about ten levels in the shade. The forest also has [sound](audio.md).

Median frame intervals, M1 Pro, Metal, High, offscreen, 300 frames, before the pass and after it. The moving runs add `--move 0.05,0,0.05,0.002`.

| Output | View | Before | After |
|---|---|---:|---:|
| 1920×1080 | 0 valley | 18.4 ms | 19.3 ms |
| 1920×1080 | 1 woodland | 21.5 ms | 21.5 ms |
| 1920×1080 | 2 stream | 20.2 ms | 20.6 ms |
| 1920×1080 | 9 overlook | 21.7 ms | 20.6 ms |
| 1920×1080 | 12 hillside | 14.4 ms | 15.5 ms |
| 1920×1080 | 13 lone tree | 16.8 ms | 16.3 ms |
| 1920×1080 | 16 bank | 24.5 ms | 24.9 ms |
| 1920×1080 | 18 gully | 20.7 ms | 21.6 ms |
| 1920×1080, moving | 9 | 23.5 ms | 21.7 ms |
| 1920×1080, moving | 16 | 24.7 ms | 24.9 ms |
| 1920×1080, moving | 1 | 21.6 ms | 21.9 ms |
| 2560×1440 | 9 | 33.4 ms | 31.0 ms |
| 2560×1440 | 16 | 38.6 ms | 39.1 ms |

- The slowest frame of each run is the first, which builds the geometry stream: 1.6 to 2.2 s, for 0.8 to 0.9 s before, as there are more meshes. The 99th percentile while moving is 46 to 60 ms, for 35 to 57 ms before.
- The self-test passed 676 checks in the reference world and 379 in the default one, each on Metal and on MoltenVK. No RTX or Radeon hardware was measured.
- Still behind the clip: the woods behind the bank are darker and the sky over it paler, its gravel is pinker and its undergrowth browner, the far meadow is smoother, and the bank's beeches show gaps between their layers. The brook at the bank is heard but not drawn.

### Woodland and meadow visual pass

- The eroded base and stream network guide the new watershed, terraces, cliff outcrops and species distribution. The reference scene preserves a low bank and blends the hills into the surrounding terrain. Litter remains visible in wet woods. Root fans and branches follow the ground normal.
- Oak and beech use wider crowns with greater leaf coverage, a higher allocation for single-use wood geometry within the existing budget, and bark UV density measured on the lower stem. The scans yielded 35 birch and 28 beech leaf regions. The original conversion paths remain available.
- Longer grass range, scanned terrain, colour variation and a filtered normal field carry grass into the middle distance. Wind-driven grass keeps more temporal history at distance. Leaf transmission now depends on view direction. The sample uses the detail variant of AgX after temporal filtering, revised haze and a cloud volume with a shared footprint for sunlight.
- The new bake counted 435,435 ordinary oaks, 235,705 conifers, 328,083 beech, 770 birch and seven pasture oaks. All 1,024 region counts agreed with the index. The reference world and water checks passed. The diagnostic for low terrain behind stream banks still reported 975 of 56,260 sides. All checked ribbon edges met their banks.
- The first woodland and meadow revision passed 451 checks on Metal and 451 on Vulkan through MoltenVK. The woodland frames differed by a mean absolute 0.46 per RGB channel on a 0–255 scale. The validation layer reported no errors. Chrome WebGPU passed with and without BC compression on the smaller procedural world. The full desktop scene has not been exercised on native NVIDIA or AMD hardware.
- Five new 1080p views, the previous five camera positions adjusted to the new ground, and two 120-frame camera moves were captured. Remaining visual work includes repetitive crags, long-range tree silhouettes, ground colour at grass transitions and fine foliage stability. The new presentation has no frame-rate signoff.

### Canopy light and stream banks

The reference scene enables a screen-space visibility and bounce estimate within 1.15 m, fading out as the camera recedes. Six rotating slices mark occupied directions with 32-bit masks. Nearby surfaces contribute radiance from the previous linear scene after reprojection and a distance check. Open directions retain the voxel estimate. The first frame after a cut uses the clipmap alone. This is an approximation of directional visibility. Offscreen surfaces still depend on the clipmap. Compare the two modes using the [capture commands](../examples/forest/README.md#summer-reference-environment).

The reference conversion measures each atlas over opaque pixels, scales linear reflectance towards a summer palette, then derives the clustered, voxel and distant data from those materials. A variation field changes the tint per stand and tree. Both leaf representations share a forward transmission lobe. The distant canopy reads colour at the first occupied point and estimates sunlight through neighbouring crowns beyond the cascades. Negative alpha cutoffs preserve the foliage classification for wind and motion vectors. The two closest cascades use finer casters, and the mist samples sunlight along the sightline.

Grass and terrain share a material boundary with world-space variation. Rock and gravel exclude blades, including clumps that move after the first placement test. The terrain projects height, normals and roughness at the same displaced texture coordinate. Three scanned pebble meshes add actual silhouettes along the reference reach. Their contact heights follow the level-zero triangles. Farther reaches rely on the material layer. The relief shader does not change depth or collision.

Both Metal and MoltenVK completed 487 checks on the revised scene. The Vulkan validation layer reported no errors. An earlier cold startup exceeded the 20-second watchdog. With a reference frame rendered first, the same watchdog passed. The final 1080p woodland captures differed by a mean absolute 0.46 of 255 per RGB channel. Disabling the screen-space setting changed the Metal frame by 2.78 of 255 per channel on average. That comparison includes the higher gather resolution and cone count. Chrome WebGPU passed with and without BC texture compression on the procedural scene.

### Laptop High and close-up lighting

Run the [desktop sample](../examples/forest/README.md#summer-reference-environment) with `--quality high --size 1920x1080`. This retains the million-tree world, all four sun cascades, fine near casters, voxel GI, nearby bounce, the water pass and procedural grass. It reconstructs 1920×1080 from 1280×720. The full-resolution reference settings remain the sample default without an explicit preset. Use matching times of day and compare both the tree line and the foreground.

- Close up, a sector whose previous surface cannot be confirmed retains the voxel estimate. The shader compares against the previous jittered projection, discounts thin occluders and bounds changes relative to available diffuse irradiance. Grass uses the voxel light directly. Four rotating directions with five distances cover the near field. Screen-space influence fades out between 9 and 32 m. Changing the sample spacing invalidates GI history.
- Screen-space contact shadows still apply to the grass and terrain. Direct light also uses the cached sun cascades. The far-region maps carry crown height, opacity, normal moments and material data. The shader samples those maps without per-tree instances. Palette calibration covers the summer leaves and selected ground surfaces.
- High limits projected cluster error to 1.5 internal pixels, starts the voxel transition at 50 pixels, allows a coarser three-pixel voxel footprint, and begins the regional canopy at 500 m. The finest available voxel can exceed the requested footprint. The CPU and shader share the selection rule and the CPU test covers the boundary. Cloud samples interleave over time. With temporal history enabled, mist and distant leaf lighting use fewer samples.
- On a 1080p High camera move of 0.014, 0, −0.012 m and 0.0012 radians per frame, switching occlusion culling off produced identical images in the valley and woodland over eight frames each. Across eight more in the pasture the largest absolute per-channel change was 1 of 255.

The motion pass matches the current lighting grid to the projection jitter and gathers four neighbours around the previous projected point. Depth disagreement controls how much previous lighting survives. Temporal colour clipping tightens continuously with motion instead of jumping between stationary and moving thresholds.

For the stability check, rotate by 0.001 radians per frame with wind off for 60 frames on views 1 and 3, 960×540 output on High. Reproject static scene points using the camera rotation and bilinearly sample displayed luminance in the overlap. Ignore the first three frames. Mean absolute change on the woodland fell from 1.060 to 0.895 of 255, and on the pasture oak from 0.863 to 0.803. Samples changing by 12 or more fell from 0.90% to 0.64% and from 0.25% to 0.15%. This test includes reconstruction and view-dependent shading. It does not cover every possible disocclusion or moving light.

#### M1 Pro windowed results after motion fixes

ReleaseFast Metal, 1920×1080 output, 1280×720 internal, High. Each moving run covers 300 frames per stop with `--move 0.014,0,-0.012,0.0012`. Rates include stalls. The two windowed runs averaged 56.2 and 58.8 fps across all three stops. Valley averaged 42.3 and 44.6, woodland 68.6 and 71.3, stream 65.8 and 68.7. The slowest frames in those runs took 825 and 408 ms. With the same valley camera repeated three times in one launch, the worst frame took 568 ms on the first pass and 20 and 22 ms on the two repeats. The two warmed passes averaged 61.2 and 60.6 fps. The initial hitch remains open.

Offscreen, High averaged 61.2 fps moving at 1080p and 30.6 fps at a stationary 3024×1964 output reconstructed from 2016×1309. All sampled lists stayed within capacity. The Metal and MoltenVK smoke tests each passed 559 checks. Matched 1080p High woodland frames differed by 0.45 of 255 per RGB channel on average. Both WebGPU compression paths passed on the small procedural world.

### Open pasture and lighting comparison

Key 7 (capture index 6) looks over the open pasture toward a second wooded ridge. The reference scene prioritises crown detail with 0.74 pixels of cluster error and a 28-pixel voxel switch. All 1,024 region files match the new index, including 435,765 ordinary oaks, 235,077 conifers, 328,459 beeches, 692 birches and seven pasture oaks. Earlier timings below apply to their respective scenes.

Cluster surfaces and voxel hits share a broad sun-facing gradient across each crown. The asset scale and a nominal unscaled height of 15 m approximate its shape. The effect fades out near the camera, where individual leaves carry the shading. The regional proxy uses the optical depth above its first hit. Other scenes can leave `Environment.tree_height` at zero. The detail tone curve softens yellow-green highlights and cools shaded vegetation. The sky adds a thin, higher cloud layer.

To inspect the lighting, capture views 1, 2 and 6 at 1920×1080 with default settings, then repeat with one of `--without shadows`, `--without gi` or `--without screen-bounce`. Automatic exposure remains active. In the woodland, the mean absolute change per RGB channel on a 0–255 scale was 53.53, 29.85 and 3.02 respectively. Across the pasture the same changes were 3.69, 5.05 and 0.54. These numbers indicate sensitivity, not image quality. The screen-bounce switch also changes gather resolution and cone count.

Before the last ground-cover and cirrus changes, the M1 Pro Metal woodland benchmark took 36.34 ms of GPU time with hybrid lighting, 30.05 ms with voxel GI alone and 29.62 ms without GI. Each mode used one 300-frame run at 1080p. No hardware ray tracing ran. Preserve the current lighting path for all targets. A useful first ray-query experiment would fill missing offscreen reflections on the stream with a small set of opaque bank meshes. Compare total frame cost, memory, disocclusion and stability at dusk and in wind before deciding whether to ship it.

### Previous summer lighting and woodland detail

That revision had six first-person stops across quality settings. Keys 1–5 retain the original ground-relative viewpoints. Key 6 looks across a brighter opening from the woodland terrace. The gallery adds a low stream-bed view. The [build instructions](../examples/forest/README.md#summer-reference-environment) list the local scans.

The 8 km world still contains 1,000,000 trees. The index and the 1,024 region files agree on 435,583 ordinary oaks, 235,491 conifers, 328,147 beech, 772 birch and seven pasture oaks. Ferns, sorrel, mossy rock and deadwood in the detailed woodland depend on the baked crown cover, moisture, slope and bank weights. The leaf layer uses normal and height maps. Branches, roots, bark fragments and the larger debris have geometry. The river check found no exposed ribbon edges among 56,260 bank sides. Low terrain behind 975 of those sides remains a diagnostic.

Crown lighting estimates local shelter from four shadow comparisons above foliage. The indirect gather carries the bounced light: a further series between leaves was removed on 21 December 2026, as it filled the crowns' shadows. The regional proxy corrects sun visibility for the rise of the terrain. Clouds use changing noise slices with height and two attenuation rates for direct and diffuse light. Water uses the single-layer sky for fallback reflections. The detail tone curve lifts metered woodland midtones and spreads bright radiance into adjacent pixels. Temporal clipping responds to leaf motion even when the camera is stationary.

The default reference view uses 1.03 pixels of cluster error and switches to voxel representations below 44 projected pixels. The depth test samples a finer mip when its four reads still cover the projected rectangle. At 960×540 with 20 m/s wind and camera motion, 18 frame pairs with culling enabled and disabled differed by at most 6 of 255 in one channel on the final build. The largest count of changed channel values was 6 of 1,555,200. For the independent geometry comparison, render the same view again with `--switch 24 --error 0.72`. RGB SSIM across the 1080p meadow, woodland and pasture was 0.876, 0.964 and 0.929. This measures sensitivity to the geometry settings. It cannot establish temporal quality.

Metal and Vulkan through MoltenVK each passed 559 checks. The validation layer logged no errors. The two woodland captures at 1080p differed by 0.57 of 255 per RGB channel on average. Chrome WebGPU passed with and without BC compression on the smaller procedural scene. Native NVIDIA and AMD runs remain open.

The outer indirect-light list reached 269,584 entries at the stream, exceeding its former 262,144 capacity. The shared list now holds 524,288 indices at a cost of one additional MiB. Timing a pass on Metal submits its commands immediately. Clear the selected level counters before dispatch to retain their values when profiling. Check `--bench --passes --split` against an ordinary run and reject zero demand on populated levels, any overflow or dropped entries.

In matching 1080p geometry diagnostics using `--bench --size 1920x1080 --passes --split`, the previous and revised scenes submitted 23.16 and 7.99 million cluster triangles in the meadow, 12.61 and 7.96 million in the woodland, and 11.19 and 4.97 million by the stream. The camera stops stayed fixed relative to the ground. The scene content, geometry settings and culling all changed. On the previous scene alone the 44-pixel switch reduced the meadow to 18.23 million triangles. The remaining gains include the smaller cliff meshes, reduced overlap and the new error tolerance.

#### M1 Pro results for the summer lighting revision

ReleaseFast Metal, default morning weather, one offscreen run per setting with 300 frames at each of the three original stops. The overall rate uses total frames divided by elapsed time. Each column reports frames per second. The scene default uses native resolution. Fast changes both resolution and scene detail.

| Output | Setting | Internal | Meadow | Woodland | Stream | Overall |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| 1920×1080 | Default | 1920×1080 | 24.6 | 27.9 | 29.0 | 27.0 |
| 1920×1080 | Fast | 1280×720 | 51.9 | 67.2 | 67.2 | 61.2 |
| 3024×1964 | Default | 3024×1964 | 11.4 | 15.0 | 14.7 | 13.5 |
| 3024×1964 | Fast | 2016×1309 | 27.7 | 33.6 | 32.5 | 31.1 |

The final profiled and ordinary runs agreed at all six light levels. All reported zero drops and no draw list overflow. Isolated frames still reached 369 ms. Fast loses fine detail in distant foliage and the meadow. These results miss both speed goals. The default meadow selects 22.69 million cluster triangles at 3024×1964. Review the relation between screen resolution and projected geometry error, distant crown coverage and indirect-light gather cost before increasing the tree count.

### Earlier reference scene measurements

The figures below predate the woodland and meadow visual pass, including the revised bookmarks and blade range. Two early MoltenVK smoke runs reached the 20-second watchdog, with one crash inside MoltenVK shader compilation as the watchdog fired. A retry with more free disk space passed. The cause remains unconfirmed.

M1 Pro, ReleaseFast, one million trees, three fixed stops (meadow, woodland, stream), 300 offscreen frames per stop, one in flight. Metal includes two runs per stop, MoltenVK one without the validation layer. FPS is total frames divided by total time, including hitches. Ranges are per-run, per-view means. Reference uses the sample default 0.72 pixel error. Fast adjusts geometry as well as render size.

| API | Preset | Output | Internal | FPS | Range |
| --- | --- | --- | --- | ---: | ---: |
| Metal | Reference | 1920×1080 | 1920×1080 | 40.5 | 37.1–47.4 |
| Metal | Fast | 1920×1080 | 1280×720 | 83.1 | 71.4–100.4 |
| Metal | Reference | 3024×1964 | 3024×1964 | 18.5 | 16.7–20.9 |
| Metal | Fast | 3024×1964 | 2016×1309 | 38.6 | 30.2–50.0 |
| MoltenVK | Reference | 1920×1080 | 1920×1080 | 25.7 | 23.5–28.6 |

The sampled draw lists did not overflow and the grass and indirect light counters reported zero drops. Some individual frames exceeded 500 ms. These timings miss the desktop targets. The separate 1080p geometry diagnostic counted 1,133,617 foliage triangles beyond 256 m winning only 2,357 pixels in the woodland. In the open meadow the same band won 142,893 pixels. Check occlusion and projected crown coverage in both views before changing the distance switch. Native AMD and NVIDIA results and near-native quality in motion remain unverified.

## Validation log

- **19 December 2026, a leak at exit found and fixed.** `leaks --atExit` on the Metal self-test reported 85 blocks, 9 KB: SDL's copy of the process environment. The watchdog thread of the self-test and the benchmark started before the window opened, and its first reading of SDL's clock set SDL's timer up on that thread while the main thread set the offscreen video hint; both made the environment and one copy was dropped. It showed only when the race was lost (one self-test run; a frame run and a benchmark run showed none). The watchdog now starts after the window is open. Rerun: three self-test runs under `leaks`, 0 leaks each, 350 lines passing.

- **19 December 2026, the browser's stack.** Grass and weather each raised the browser's stack (8 to 9 to 10 MB) because the self-test's setup overflowed it in a Debug build. Cause: the self-test, 1.1 MB with a dozen renderers by value, was made on the stack and returned by value, and its setup's frame held 7.75 MB of copies. It is now set up in place. The Debug browser self-test passes with a 2 MB stack; the stack is set to 4 MB. Rerun: every check as after the weather merge, and `leaks` on the Metal self-test, 0 leaks.

- **19 December 2026, dark bands in the indirect light.** Under overcast the forest seen from the air showed dark stripes along the terrain's contours (and fainter at dusk before weather). Cause: gathering cones started a metre out and half a metre off the surface whatever the level; far from the camera only coarse cells (8 to 32 m) hold the surface, so a cone's first step read the cell that holds the surface itself, and the light fell in bands as the canopy crossed its cells' heights. Cones now start a cell out and half a cell off, of the finest level that holds the point: the same metre and half metre near the camera. Seen: the bands gone under overcast and in clear weather from the air; the forest's interior and the hilltop change in 0.7% and 0.2% of sampled values by more than 8 levels. Cost unchanged (GPU ms, views 0/1/2, medians of 3 on a GPU a writer shared: 17.05/13.73/7.77 against 16.92/13.80/7.83 at 1920x1080, 22.27/16.95/10.45 against 22.32/17.14/10.27 at 3024x1964). Every check rerun and passing. No self-test line guards it: the indirect light's lines sit in the finest level, where nothing changed.

- **19 December 2026, grass in the water.** Sparse blades stood in the stream's shallows: the ground cover gave soil a share wherever the water stood past the channel's half width, and its maps, two metres a texel and read between texels, could not cut it off at the shore. The world bake now marks the texels that hold ground under the stream's level, and those beside them, as stones only. Seen at a bank: no blade in the water, the bank bare a few metres further back, rocks, shrubs and trees where they were. The world's pinned digest is new; the same for 1, 3 and 10 threads. Every check rerun and passing.
- **19 December 2026, leaks and a soak.** `leaks` at exit: none on the Vulkan self-test, a benchmark under overcast, a frame after rain, and the self-test with scanned assets. A flight of 6,000 frames through the forest at 640x360 under clouds: the footprint 1,091 MB early and 1,102 MB at the end, flat from a third of the way.
- **20 December 2026, wind and the browser.** `leaks` at exit of a benchmark under clouds at 12 m/s: none. A flight of 6,000 frames at 640x360 under clouds and that wind: the footprint 946 MB early, then 876 to 877 MB to the end (the last quarter of the flight is past the world's edge). The browser's release build in Chrome at 1280x633: a frame every 16.7 ms (the display's rate) with 11.85 ms of GPU, 30 K cluster pairs and 2.5 M triangles from the air, and the frame looked at: forest, shadows, haze and far hills as on the desktop.

## Techniques to adopt

Ideas from shipped engines and published work, filed under the milestone that would use them. Each is a candidate to test in that milestone's trial run, not a commitment. What the browser cannot do is listed last. The Unreal 5.7, Unity 6 and two Neyret entries were checked against their sources on 14 December 2026; the other citations were written from memory, so check a title before relying on it.

| Milestone | Technique | Source | Why it matters here |
|---|---|---|---|
| 3 | Keep leaf area as leaves are removed, by enlarging the ones that remain | Unreal's Nanite "preserve area"; Cook and others 2007, "Stochastic Simplification of Aggregate Detail"; meshoptimizer's `simplify_dilate_borders` | Stops distant canopies thinning out. Leaves use the second (`thinLeaves` in tools/bake/clusterlod.cpp): collapsing edges took a fir's smallest shoots first, and left its top bare from 200 m. |
| 4 | Test bounding spheres against a depth pyramid built from the previous frame, then retest what failed against the current frame | Greene et al. 1993, "Hierarchical Z-buffer visibility"; Haar and Aaltonen, SIGGRAPH 2015, "GPU-Driven Rendering Pipelines"; Nanite; Unity 6 GPU occlusion culling | At ground level most of a forest is hidden behind nearer trees. Fits the existing selection pass. |
| 4 | Per-cluster frustum test and normal-cone back-face test | Haar and Aaltonen 2015; meshoptimizer computes the cones | Cheap extra rejection for trunks and terrain. Little help for two-sided leaves. |
| 5 | Visibility buffer: draw only ids, then shade each pixel once | Burns and Hunt, JCGT 2013, "The Visibility Buffer"; Nanite | Caps the shading cost of foliage overdraw and separates materials from geometry. Changes the whole shading path, so decide before materials are built. |
| 5 | Hashed alpha testing and temporal anti-aliasing | Wyman and McGuire 2017, "Hashed Alpha Testing" | Keeps alpha-tested leaves and sub-pixel detail from shimmering. |
| 6 | Trees built from shared parts: store a branch once, place it many times within a tree | Unreal 5.7 Nanite Assemblies | Epic states a large forest would not fit on disk or in streaming memory without it. |
| 6 | Cull a region's bounds before its instances | Haar and Aaltonen 2015; Unity's chunk culling | The selection pass never touches instances in regions that are out of view. |
| 6 | Quantised positions, packed normals and 8-bit local indices per cluster | Karis, SIGGRAPH 2021, "Nanite: A Deep Dive" | Three to four times less memory, which matters under the browser's 128 MB buffer limit and for streaming. |
| 6 | Load cluster data in pages as detail is needed | Karis 2021 | Detailed levels of far trees never need to be in memory. |
| 7 | Near pixel-sized voxels for geometry made of disconnected pieces | Unreal 5.7 Nanite Foliage (experimental) | Keeps the silhouette of leaves at distance, where clusters reach their floor of one cluster per tree. |
| 7 | Keep large surfaces as meshes and turn sub-resolution detail into a filtered volume that stores occlusion and normal distribution, not only occupancy | Loubet and Neyret, Eurographics 2017, "Hybrid Mesh-volume LoDs for All-scale Pre-filtering of Complex 3D Assets" | Voxels that shade like the leaves they replace, so the switch does not show. |
| 7 | Store in each voxel the combined appearance of every surface inside it, including how those surfaces hide each other | Zhou et al. 2024, "Efficient Scene Appearance Aggregation for Level-of-Detail Rendering" (arXiv 2409.03761) | Says what a voxel must hold so a far tree shades like a near one. Written for offline rendering; the representation is the useful part. |
| 7 | Sparse voxel chunks with levels of detail, streaming, depth-pyramid culling and a visibility buffer | Fang et al. 2025, "Aokana: A GPU-Driven Voxel Rendering Framework for Open World Games" (arXiv 2505.02017) | A complete GPU-driven voxel pipeline at open-world scale, built to sit beside mesh rendering. |
| 8 | Draw the distant forest as a view- and light-dependent shader on the terrain | Bruneton and Neyret, Eurographics 2012, "Real-time Realistic Rendering and Lighting of Forests" | A regional proxy with no per-tree data at all. |
| 8, 11 | Generate placement on the GPU from density maps instead of storing it | Guerrilla Games, GDC 2017, "GPU-Based Procedural Placement in Horizon Zero Dawn" | Far regions and ground cover need no stored instances. |
| 9 | Shadow maps for large casters, screen-space shadows for small ones | Common practice | Ground clutter is too small for a shadow map covering a large world. |
| 10 | Trace in screen space first, fall back to a world-space structure where the screen has no answer | Crassin et al. 2011, "Interactive Indirect Illumination Using Voxel Cone Tracing"; Unreal's Lumen, SIGGRAPH 2022 | The same shape as the planned hybrid, with known answers for blending and missing data. |
| 10 | World-space radiance probes in a sparse hash map, with spatial detail traded against angular detail by distance | Freeman et al. 2026, "Split Radiance Cascades" (arXiv 2607.20384) | Noise-free diffuse GI at all scales. The paper traces rays; here they would be traced through the voxels, which is untested. |
| 11 | Grass blades generated per tile in a compute pass | Sucker Punch, GDC 2021, "Procedural Grass in Ghost of Tsushima" | Dense grass with wind and no stored blades. |

Beyond the milestones:

| Feature | Technique | Source | Why |
|---|---|---|---|
| Cloth and soft bodies | Vertex block descent: solve each vertex locally, in parallel on the GPU, stable at large time steps | Chen et al., SIGGRAPH 2024, "Vertex Block Descent" (arXiv 2403.06321) | Fits a compute pass and the WebGPU baseline. A 2025 study (arXiv 2507.11794) runs real-time cloth in WebGPU compute. |

Not available in WebGPU, so desktop-only. Under the desktop-first rule these are candidates wherever they make the desktop faster:

- Mesh shaders.
- A compute rasteriser for sub-pixel triangles as in Nanite: it needs 64-bit atomics.
- Multi-draw indirect: still an experimental Chrome feature in December 2026. The cluster draw in milestone 3 is designed not to need it.

## Learned techniques, for later

Candidates to revisit once the classical version of a feature exists and has been measured. None is planned. In the browser a small network can run inside a shader, but there is no vendor upscaler and no hardware support for network evaluation.

| After milestone | Technique | Source | What it would buy | Cost or catch |
|---|---|---|---|---|
| 5 | Neural texture compression: a small decoder network per material instead of block-compressed textures | Vaidyanathan et al. 2023, "Random-Access Neural Compression of Material Textures" (arXiv 2305.17105); a block-compression variant, Intel 2025 (arXiv 2506.06040) | Much smaller texture memory and downloads, which matters most in the browser | A network evaluation per texture sample. |
| 7 | Learned appearance for voxels | Bako et al. 2022, "Deep Appearance Prefiltering" (arXiv 2211.05932) | A far tree that shades more like the near one, if the classical voxels show a visible switch | Trained per asset; published for offline rendering. |
| 10 | Neural irradiance volume: a small network and hash grid in place of a probe grid | Coomans et al. 2026, "Real-time Rendering with a Neural Irradiance Volume" (arXiv 2602.12949) | The paper reports 1 to 5 MB per scene and about 1 ms per frame on an RTX 4090, with contact shadows that probes miss | Trained offline per scene against path-traced references. Static scenes; the authors list open worlds as future work. |
| 5 or later | Learned upscaling and anti-aliasing | Vendor upscalers; for example "Low-latency Space-time Supersampling" (arXiv 2312.10890) | Render fewer pixels for the same image | Vendor upscalers are desktop-only and each is a dependency. |
| 7 or 8 | Gaussian splats with levels of detail as the far field | Kerbl et al. 2024, "A Hierarchical 3D Gaussian Representation for Real-Time Rendering of Very Large Datasets" (arXiv 2406.12080); "Virtualized 3D Gaussians" (arXiv 2505.06523) | An alternative to voxels for distant vegetation | Needs sorted, blended drawing with heavy overdraw, and the engine this project follows uses voxels. Watch, do not plan. |

Geometry selection and culling have no learned candidate: the classical methods are exact and already cheap.

## Open questions

- Which machine verifies the Vulkan backend against real AMD or NVIDIA drivers. This Mac can only run it through MoltenVK.
- Which formats the bake tool must read for downloaded assets (they rarely ship as OBJ), and how a sample names a local asset folder without the path being in the repo. Needed by milestone 5.
- The scene and entity API a game uses. To be shaped by what the forest sample needs.
- Cliffs and overhangs, which a height-map terrain cannot represent. Not in any milestone yet.
- A performance target on a discrete GPU. Every number so far is from one M1 Pro Mac.
