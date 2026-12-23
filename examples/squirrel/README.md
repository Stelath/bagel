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
| 1 to 7 | Go to a place: the hollow, the limb, its end, the next oak, the acorn, the foot of the oak, the wood |

For pictures without a window: `zig-out/bin/squirrel --frame wood.ppm --view 0,1,2,3,4,5,6`.

| | |
| --- | --- |
| `src/layout.zig` | The shape of the wood, as a distance to it. The meshes are made from it and the squirrel clings to it, so what you see is what you climb. |
| `src/squirrel.zig` | How it runs, climbs and leaps |
| `src/game.zig` | What stands where, the light and the keys |
| `tools/` | The meshes: trunks with their bark's relief, limbs, leaves, ferns, moss |
| `materials/` | The textures (see [docs/materials.md](../../docs/materials.md)). Bark and forest floor are the [materials](../materials/README.md) example's. |

Not here yet: paws and a tail, since the engine has no fur, and sound.

`zig build test` checks that the hole is wide enough, that the leap can be made and that the squirrel gets down to the ground.
