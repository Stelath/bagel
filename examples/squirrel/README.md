# Squirrel

An oak wood seen from a squirrel's height. Every texture and mesh is made from code when it builds: there is nothing to download.

```sh
cd examples/squirrel && zig build run -Doptimize=ReleaseFast
```

After [Squirrel View](https://github.com/zambrini/squirrel-view-opus-5-6), a short film by Daniel Zambrini (MIT), which was rendered in Blender. The idea is his, and so is the recipe: the wood's plan, its colours, the shape of a paw and the lie of its hairs follow the film's own code, under [its licence](LICENSE-squirrel-view). It is written anew here to run live, where the film took its time over each picture.

| | |
| --- | --- |
| W A S D | Run. Up a trunk too: look at it and hold W. |
| Right button and mouse | Look round |
| Shift | Faster |
| Space | Leap the way you look |
| E | Take the acorn, or lay it down |
| Left, right | Move the sun |
| 1 to 9, 0 | Go to a moment of the film: the hollow, its door, the limb, over the gap, the run, the acorn, the acorn held, turned over, the crowns; 0 for the foot of the oak |

For pictures without a window: `zig-out/bin/squirrel --frame wood.ppm --view 0,1,2,3,4,5,6,7,8,9`.

| | |
| --- | --- |
| `src/layout.zig` | The shape of the wood, as a distance to it. The meshes are made from it and the squirrel clings to it, so what you see is what you climb. |
| `src/squirrel.zig` | How it runs, climbs and leaps, and how its body bounds on its feet and its head keeps its gaze |
| `src/paws.zig` | Where it puts its paws, in time with its bounds, and what they hold |
| `src/wood.zig` | What grows and lies where |
| `src/place.zig` | Turning things to stand and lie |
| `src/game.zig` | The light, the lens, the keys and the acorn |
| `tools/` | The meshes: trunks with their bark's relief, limbs, leaves, ferns, moss, and arms and paws under a coat of separate hairs |
| `materials/` | The textures (see [docs/materials.md](../../docs/materials.md)). Bark and forest floor are the [materials](../materials/README.md) example's. |

The hollow is lit through its door, by the sun and by a soft lamp there as in the film; its shaft of sun and the motes in it are `bagel.dust`.

Not here yet: a tail and sound.

`zig build test` checks that the hole is wide enough, that the leap can be made, that the squirrel gets down to the ground and in at its door from all round it at any frame rate, that its eye starts, runs and stops without a jolt and that its paws keep up with it.
