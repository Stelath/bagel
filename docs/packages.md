# Packages

A package takes over one part of the renderer. A game lists the ones it uses in `build.zig`; the engine's own do whatever none of them does, so a game that lists none looks as it always has.

| Part | What it decides | The engine's own | Also in the engine |
| --- | --- | --- | --- |
| `surface` | How a material answers the light that reaches it | `bagel.realistic` | `bagel.cel`, two flat tones |
| `air` | What lies between a surface and the camera | `bagel.haze`: haze, the weather's fog and mist, shafts of sun | |

The parts do not know each other. A cel-shaded game keeps the engine's shadows, bounced light and fog until it replaces them:

```zig
bagel.addGame(b, .{ .name = "toon", .root = b.path("game.zig"), .use = &.{bagel.cel} });
```

## Write your own

A package is a Slang file with a struct in it. `ISurface` and `IAir` in [shaders/lighting.slang](../shaders/lighting.slang) say what the struct has to do. A package imports `lighting` for them, `sky` for the sun and the sky, and `shared` for the maths; [shaders/cel.slang](../shaders/cel.slang) is a whole one.

```slang
// ground_fog.slang: fog that lies below ten metres
import shared;
import sky;
import lighting;

struct GroundFog : IAir {
    static float4 between(float3 world, float2 uv) {
        float low = saturate(1 - world.y / 10);
        float through = exp(-0.02 * low * length(world - sky.eye.xyz));
        return float4((1 - through) * skyIrradiance(float3(0, 1, 0)) / PI, through);
    }
}
```

```zig
const ground_fog: bagel.Package = .{ .part = .air, .name = "GroundFog", .module = "ground_fog", .file = b.path("ground_fog.slang") };
```

A surface answers one light at a time and then the light from everywhere else, and looks none up itself: the engine works out what reaches it and does not ask about a light behind a solid surface. Air gives back the light it adds and the share of what is behind that gets through. What a struct leaves out has a default: a surface's far trees and voxels are shaded as one plain surface, and water and drops see the same air as everything else.

## Two for one part

Two packages for the same part stop the build, and the message names them. A game that means it says so:

```zig
.use = &.{ bagel.haze, ground_fog },
.clashes = .{ .air = .stack }, // both, the last in front; or .last for only the last
```

Surfaces take `.last`. To mix two in one game, write one that calls either.

## What it costs

The choice is made when the game is built. It becomes a line of the shaders' source, and each pass calls the package directly, so no frame looks it up, no pass is added, and what a game does not use is not in it. The GPU's compiler then folds the calls away: on an M1 Pro the passes that shade are as long as when the lighting was one function, or shorter, but for the far canopy's, 0.4% longer.

## Not yet

- Water, foam and falls are drawn through the air part, but light themselves; the surface part does not change them.
- The sky draws its own haze and fog. An air package adds to it with `beyond`.
- One surface part lights the whole game. A choice per material is to come.
- A package is one file. It can import the engine's modules, not a second file of its own.
- A package has no settings of its own at run time: it reads the environment's (`sky`), or constants in its file.
