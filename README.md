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
| `zig build run` | Runs with the platform's backend: Metal on macOS, Vulkan elsewhere. |
| `zig build run -- --smoke` | Runs the engine self-test (GPU culling and cluster selection against a CPU reference) and exits 0 if it passes. |
| `zig build run -Doptimize=ReleaseFast -- --bench` | Runs 300 frames and prints the average frame time, GPU time, and what was drawn. |
| `zig build web` | Builds the browser version into `zig-out/web`; serve that folder over HTTP. Add `?smoke` to the URL for the self-test. |
| `zig build -Dtarget=x86_64-windows-gnu` | Cross-compiles. `x86_64-linux-gnu` works the same way. |
| `zig build run -Dgpu=vulkan` | Forces Vulkan on macOS (see below). |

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

A high-polygon mesh is baked into a cluster hierarchy at build time, so the triangles drawn follow its size on screen. Name the OBJ file in `build.zig` and add it in the game:

```zig
// build.zig
bagel.addGame(b, .{
    .name = "forest",
    .root = b.path("src/game.zig"),
    .meshes = &.{.{ .name = "tree", .source = b.path("assets/tree.obj") }},
});

// game.zig
const tree = try app.addBakedMesh(@embedFile("tree"));
try app.addInstances(tree, instances);
```

A project that bakes a mesh also downloads and compiles meshoptimizer for the bake tool, on the build machine only.

`zig build test` at the repo root runs the engine's CPU tests.

## Docs

- [Build plan](docs/plan.md): decisions, layout and milestones.
