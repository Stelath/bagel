# DLSS

NVIDIA's DLSS as steps of the picture ([docs/packages.md](../../docs/packages.md#the-last-steps-of-the-picture)), on RTX cards, on Linux and Windows with Vulkan:

- `upscaler`, for `rebuild`: Super Resolution. At the window's own size it only smooths edges (DLAA), below it it also enlarges. Elsewhere the engine's own anti-aliasing does the step.
- `denoiser`, for `rebuild` in place of `upscaler`: Ray Reconstruction, which enlarges as well and also takes the grain out of light by rays, where the engine then does not. See [below](#ray-reconstruction).
- `frames`, for `between`: Frame Generation, one made picture between every two drawn ones, on RTX 40 cards and newer. Elsewhere only drawn pictures are shown. Either of the others works with it, and it works alone.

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

## Ray Reconstruction

```zig
.use = &.{ @import("dlss").denoiser, @import("dlss").upscaler, @import("dlss").frames },
.clashes = .{ .rebuild = .first }, // the second makes the picture where the first does not run
```

Beside the engine's own light and anti-aliasing, in a room lit through its windows, on an RTX 5080. Decibels are to 1024 frames of truth, higher is better:

| 1080p | engine | Ray Reconstruction | engine, from 2/3 | Ray Reconstruction, from 2/3 |
|---|---|---|---|---|
| polished floor, still | 37.3 | 41.1 | 35.2 | 40.6 |
| polished floor, turning | 37.0 | 42.3 | 35.2 | 41.7 |
| corner of two walls, still | 46.0 | 46.0 | 43.4 | 45.2 |
| corner of two walls, turning | 44.5 | 44.4 | 42.2 | 43.8 |
| GPU ms a frame | 3.4 | 5.3 to 5.6 | 2.1 | 3.0 |
| GPU ms a frame at 1440p | 5.2 | 8.6 | 3.0 | 4.7 |

It keeps shade where things meet and what a floor mirrors. Look at these before you choose it:

- **Worse: a still picture flickers about three times as much**, on the floor and in the corner alike.
- **Worse: it costs more.** 5.1 ms of each frame at 1440p, 2.5 ms from two thirds; what the engine then leaves out gives back about 1.7 ms and 0.8 ms. About 770 MB more memory at 1440p, 370 MB from two thirds.
- **Worse: faint pale smudges** on rough, dark surfaces at full size, where a ray now and then meets something bright.
- At full size it is no better than the engine in a plain corner. It gains most where the scene is drawn smaller.
- Water, falls, glass and panes tell it nothing of themselves, only what lies behind them.

## If you ship a game with it

NVIDIA's licence comes with the SDK; read it. This is a summary and no legal advice. Among other things it asks you to:

- ship the libraries only as part of a game that is more than they are, for use on NVIDIA's graphics cards, under terms that protect them as much as the licence does;
- tell NVIDIA before you release commercially ([developer.nvidia.com/sw-notification](https://developer.nvidia.com/sw-notification));
- show NVIDIA's marks on the splash screen, and the marks and a credit in the about box and the credits. Send a sample of how you use them for approval at least two weeks ahead;
- keep its notices, not take the libraries apart, and never put the SDK under an open-source licence or any that would ask for its source;
- not suggest that NVIDIA endorses the game, and mend faults in how you use the SDK soon after you hear of them.

NVIDIA may replace the networks by newer ones over the network.
