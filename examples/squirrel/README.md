# Squirrel

An oak wood seen from a squirrel's height. Every texture and mesh is made from code when it builds: there is nothing to download.

```sh
cd examples/squirrel && zig build run -Doptimize=ReleaseFast
```

After [Squirrel View](https://github.com/zambrini/squirrel-view-opus-5-6), a short film by Daniel Zambrini (MIT), which was rendered in Blender. The idea is his: the hole in the oak, the mossy limb, the leap and the acorn. The code here is our own, and it runs live.

| | |
| --- | --- |
| W A S D | Run. Up a trunk too: look at it and hold W. |
| Right button and mouse | Look round |
| Shift | Faster |
| Space | Leap the way you look |
| E | Take the acorn, or lay it down |
| Left, right | Move the sun |
| 1 to 9 | Go to a place: the hollow, the limb, its end, the next oak, the acorn, the foot of the oak, the wood, over the gap, off with the acorn |

For pictures without a window: `zig-out/bin/squirrel --frame wood.ppm --view 0,1,2,3,4,5,6,7,8`.

| | |
| --- | --- |
| `src/layout.zig` | The shape of the wood, as a distance to it. The meshes are made from it and the squirrel clings to it, so what you see is what you climb. |
| `src/squirrel.zig` | How it runs, climbs and leaps |
| `src/paws.zig` | Where it puts its paws, and what they hold |
| `src/wood.zig` | What grows and lies where |
| `src/place.zig` | Turning things to stand and lie |
| `src/game.zig` | The light, the lens, the keys and the acorn |
| `tools/` | The meshes: trunks with their bark's relief, limbs, leaves, ferns, moss, and arms and paws under a coat of separate hairs |
| `materials/` | The textures (see [docs/materials.md](../../docs/materials.md)). Bark and forest floor are the [materials](../materials/README.md) example's. |

Not here yet: a tail, sound, and the blur of fast motion, which the film has and the engine does not.

`zig build test` checks that the hole is wide enough, that the leap can be made, that the squirrel gets down to the ground and that its paws keep up with it.
