# FSR

AMD's FSR as the `rebuild` step of the picture ([docs/packages.md](../../docs/packages.md#the-last-steps-of-the-picture)). AMD builds its Vulkan libraries for Windows alone, so that is where it runs; elsewhere the engine's own anti-aliasing does the step.

**Not tried yet**: it has not run on any machine.

AMD's library is not in this repository. Get the SDK, 2.4 or newer, from [github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK), keep it outside the repository and say where it is, by its full path:

```sh
zig build -Dtarget=x86_64-windows-gnu -Dgpu=vulkan -Dfsr-sdk=/path/to/FidelityFX-SDK
```

Without `-Dfsr-sdk` the package is left out of the build. The build puts AMD's signed libraries beside the game, the one place they are loaded from.

## If you ship a game with it

AMD's licence is in the SDK, `Kits/FidelityFX/docs/license.md`; read it. This is a summary and no legal advice. It lets you pass the libraries on free of charge, as they are built, if you:

- put AMD's copyright notice, permission notice and disclaimers in the game's documentation or whatever else comes with it;
- do not take the libraries apart.

What to call it in the game's menus is in [AMD's naming guidelines](https://gpuopen.com/amd-fsr-naming-guidelines/).
