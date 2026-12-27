# MetalFX

Apple's MetalFX as the `rebuild` step of the picture ([docs/packages.md](../../docs/packages.md#the-last-steps-of-the-picture)). It runs on Macs with Apple's own chips and macOS 13 or newer, with the Metal backend; elsewhere the engine's own anti-aliasing does the step.

There is nothing to get and no option to set: MetalFX is part of macOS, and the package loads it as the game starts. A game that ships with it owes nothing beyond Apple's usual terms for software made with its SDKs.
