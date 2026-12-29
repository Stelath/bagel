# FSR

AMD's FSR as steps of the picture ([docs/packages.md](../../docs/packages.md#the-last-steps-of-the-picture)). It is made for any graphics card with Vulkan, but **has only run on an NVIDIA one: on AMD's own cards neither step has been tried**:

- `upscaler`, for `rebuild`: in place of the engine's own anti-aliasing, on Linux and Windows.
- `frames`, for `between`: a picture made between every two drawn ones, on Linux. AMD's own swapchain is not used: the engine shows the pictures.

AMD's code is not in this repository. Get it from [github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK), keep it outside the repository and say where it is, by its full path. Without `-Dfsr-sdk` the package is left out of the build.

## Linux

AMD builds its Vulkan libraries for Windows alone, so here the package builds FSR 3.1 from AMD's sources, into the game itself. They are in version 1.1.4, the last with sources for Vulkan. The shaders need `glslangValidator`, in Debian's and Ubuntu's `glslang-tools`.

```sh
git clone --depth 1 --branch v1.1.4 https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK /path/to/FidelityFX-SDK
zig build -Dgpu=vulkan -Dfsr-sdk=/path/to/FidelityFX-SDK
```

## Windows

**Not tried yet**: this way builds, but has not run on any machine. It takes AMD's own libraries, from version 2.4 or newer, and puts them beside the game, the one place they are loaded from.

```sh
zig build -Dtarget=x86_64-windows-gnu -Dgpu=vulkan -Dfsr-sdk=/path/to/FidelityFX-SDK
```

## What it is like

Run on Linux with an RTX 5080, in the forest sample with its stand-in art, under the trees. Vulkan's validation layer had nothing to say to either step. The sample's self-test passes with the package built in, but it draws without it.

The upscaler, at 2560x1440 from two thirds of that, against 64 samples a pixel at full size:

| | engine | FSR |
|---|---|---|
| walking and turning, PSNR in dB, more is nearer | 22.2 | 22.7 |
| still camera | 23.1 | 23.4 |
| fine detail kept, walking, 1 is all of it | 0.69 | 0.74 |
| fine detail kept, still camera | 0.87 | 0.80 |
| mean brightness, walking and still, of 255 | -3.5, -3.8 | -5.0, -6.5 |
| GPU ms of the step | 0.17 | 0.41 |
| more GPU memory | | about 110 MB |

Seen from above the wood the two were as near as each other, 23.4 dB and 23.2.

On the same card with its ray tracing and mesh shaders hidden from the engine, as on an older one, at `high` in light wind (a later version and other trees than above, so compare within the table alone). Flicker is the share of pixels that jump there and back within three frames, in %; the 64 samples themselves have 0.010, 0.191 and 0.112:

| standing, walking, turning by 20 degrees a second | engine | FSR |
|---|---|---|
| PSNR in dB, more is nearer | 24.8, 24.4, 24.3 | 26.0, 25.5, 25.1 |
| flicker, less is calmer | 0.030, 0.244, 0.162 | 0.056, 0.310, 0.357 |
| GPU ms of the step | 0.20 | 0.47 |
| GPU ms of the whole frame | 2.81 | 3.08, and 3.93 with made pictures |

So FSR is nearer to the truth and flickers more, twice as much in a turn.

The made pictures, drawn at 30 a second with every other one made, against the same moments really drawn, while the camera walks and turns by about a fifth of a radian a second. PSNR in dB:

| | 1920x1080, engine's anti-aliasing at full size | 2560x1440, FSR from two thirds |
|---|---|---|
| made by FSR | 26.1 | 25.4 |
| drawn at that moment by the slower run itself, which is as near as can be asked | 25.8 | 24.6 |
| the mean of its two neighbours | 18.5 | 18.5 |
| the last picture shown again | 16.6 | 16.6 |

They cost 0.77 ms of GPU time each at 2560x1440 and about 140 MB. They are worst where a near trunk uncovers what is behind it. A lens that bends the picture is allowed for: with a strong one 26.0 dB, and 25.6 without telling FSR of it.

## Known limits

- The shaders are the ones for every card: 32-bit floats and any width of waves. AMD's own cards have faster ones, which are not built.
- Only NVIDIA's card and driver were tried, and no window, nor a change of its size: how evenly the made pictures reach a screen has not been seen.
- Bright specks among leaves come out darker than they are, more so than with the engine's own.

## If you ship a game with it

This is a summary and no legal advice; read the licence that comes with the version you use.

- **1.1.4** (Linux) is under the MIT licence, `LICENSE.txt` in the SDK: AMD's copyright notice and that text go with the game.
- **2.4** (Windows) has a licence of its own, `Kits/FidelityFX/docs/license.md`. It lets you pass the libraries on free of charge, as they are built, if you put AMD's copyright notice, permission notice and disclaimers in the game's documentation or whatever else comes with it, and do not take the libraries apart.

What to call it in the game's menus is in [AMD's naming guidelines](https://gpuopen.com/amd-fsr-naming-guidelines/).
