# DLSS

NVIDIA's DLSS as steps of the picture ([docs/packages.md](../../docs/packages.md#the-last-steps-of-the-picture)), on RTX cards, on Linux and Windows with Vulkan:

- `upscaler`, for `rebuild`: Super Resolution. At the window's own size it only smooths edges (DLAA), below it it also enlarges. Elsewhere the engine's own anti-aliasing does the step.
- `frames`, for `between`: Frame Generation, one made picture between every two drawn ones, on RTX 40 cards and newer. Elsewhere only drawn pictures are shown. The two work together or alone.

NVIDIA's library is not in this repository. Get the SDK, 310.9 or newer, from [github.com/NVIDIA/DLSS](https://github.com/NVIDIA/DLSS), keep it outside the repository and say where it is, by its full path:

```sh
zig build -Dgpu=vulkan -Ddlss-sdk=/path/to/DLSS
```

- Without `-Ddlss-sdk` the package is left out of the build.
- On Linux NVIDIA's library needs GNU's C++ library. `-Ddlss-cxx` says where `libstdc++.so.6` is if not where Debian has it.
- On Windows NVIDIA's library needs Microsoft's compiler libraries: `-Dtarget=x86_64-windows-msvc`. This has not been tried.
- The build puts the libraries with the networks beside the game, where NVIDIA's code looks for them.
- `__NGX_SHOW_INDICATOR=1` in the environment draws NVIDIA's own overlay (Linux).

Give your game an identifier of its own in place of `project` in [dlss.cpp](dlss.cpp): any GUID.

## If you ship a game with it

NVIDIA's licence comes with the SDK; read it. This is a summary and no legal advice. Among other things it asks you to:

- ship the libraries only as part of a game that is more than they are, for use on NVIDIA's graphics cards, under terms that protect them as much as the licence does;
- tell NVIDIA before you release commercially ([developer.nvidia.com/sw-notification](https://developer.nvidia.com/sw-notification));
- show NVIDIA's marks on the splash screen, and the marks and a credit in the about box and the credits. Send a sample of how you use them for approval at least two weeks ahead;
- keep its notices, not take the libraries apart, and never put the SDK under an open-source licence or any that would ask for its source;
- not suggest that NVIDIA endorses the game, and mend faults in how you use the SDK soon after you hear of them.

NVIDIA may replace the networks by newer ones over the network.
