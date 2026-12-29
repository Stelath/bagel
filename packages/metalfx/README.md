# MetalFX

Apple's MetalFX for the last two steps of the picture ([docs/packages.md](../../docs/packages.md#the-last-steps-of-the-picture)), with the Metal backend. Elsewhere the engine does without them.

- `upscaler`, for `rebuild`: in place of the engine's own anti-aliasing. Macs with Apple's own chips, macOS 13 or newer.
- `frames`, for `between`: a picture made between every two drawn ones. Macs with Apple's own chips, macOS 27 or newer; macOS 26 has the interpolator too, but asks for the last picture as well, which the engine does not keep.

There is nothing to get and no option to set: MetalFX is part of macOS, and the package loads it as the game starts. A game that ships with it owes nothing beyond Apple's usual terms for software made with its SDKs.

## What the made pictures are like

The forest sample on an M1 Pro at 1280x720, drawn at 30 pictures a second with every other one made, against the same moments really drawn, while the camera walks and turns by about a fifth of a radian a second. PSNR in dB, so more is nearer:

| | Drawn at full size | Drawn at half size |
|---|---|---|
| made by MetalFX | 28.4 | 25.8 |
| drawn at that moment by the slower run itself, which is as near as it can get | 28.4 | 25.0 |
| the mean of its two neighbours | 18.4 | 18.3 |
| the last picture shown again | 16.6 | 16.5 |

## Known limits

- Where a lens bends the picture its edges are made as if it did not: Apple's interpolator takes a map of that, but does not document its form.
