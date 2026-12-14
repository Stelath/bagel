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

Cross-compile with `-Dtarget`, for example `zig build -Dtarget=x86_64-windows`.

## Docs

- [Build plan](docs/plan.md): decisions, layout and milestones.
