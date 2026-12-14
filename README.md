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
| `zig build run -- --smoke` | Draws three frames, checks the centre pixel and exits. |
| `zig build web` | Builds the browser version into `zig-out/web`; serve that folder over HTTP. |
| `zig build -Dtarget=x86_64-windows-gnu` | Cross-compiles. `x86_64-linux-gnu` works the same way. |
| `zig build run -Dgpu=vulkan` | Forces Vulkan on macOS (see below). |

Vulkan builds need `glslangValidator` on PATH until the Slang step lands (`brew install glslang`).

To run Vulkan on macOS, install MoltenVK and point SDL at the loader:

```bash
brew install molten-vk vulkan-loader
```

```bash
SDL_VULKAN_LIBRARY=/opt/homebrew/lib/libvulkan.1.dylib zig build run -Dgpu=vulkan
```

## Docs

- [Build plan](docs/plan.md): decisions, layout and milestones.
