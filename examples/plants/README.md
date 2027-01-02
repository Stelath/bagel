# Plants

Shows plants made from code (see [docs/plants.md](../../docs/plants.md)): each is a short Zig file in `plants/` that the build grows into a mesh with its own bark and leaves. Nothing is downloaded.

| | |
| --- | --- |
| `zig build run` | Walks round a small clearing in a wood, planted with most of them. |
| `zig build run -Dplant=NAME,NAME` | Shows those of `plants/`, in a row. |
| `-Dseed=2` | Another of each kind. |
| `-Dage=0.5` | Younger ones, or older over 1, of those that go by it: `pole`, `snag`, `log`, `hazel`, `fern`, `archangel`, `grass`. |
| `-Dwilt=0.4` | Wilting ones, up to 1 for dead: `fern`, `hazel`, `archangel`, `heath`, `pole`, `grass`. On `log` and `snag` it is how far moss has taken them, on `cut_log` and `split_log` how much snow lies on them. |

In a row, keys 1 to 9 pick a plant. In both, the arrows go round and nearer, W and S look up and down, Q and E move the sun, Z and X the wind. For pictures without a window: `zig-out/bin/plants --frame oak.ppm --view 0,1,2`, three views of each plant of a row, or of the clearing eight, `0` to `7`.

To plant a clearing of your own, start from three files: `clearing_ground.zig` says how high the ground is, `clearing_floor.zig` makes that a mesh, in pieces, and `clearing.zig` sets the light and says where each kind stands, by rules that `bagel.settle` strews them by.

| Plant | Shows how to |
| --- | --- |
| `oak` | grow a tree's crown, with twigs and leaves on its branches |
| `oak_young`, `oak_autumn` | make other ages and seasons of a tree out of the same file |
| `spruce`, `spruce_open`, `spruce_laden` | set boughs in whorls, and draw every needle; the last is young and bent by snow |
| `mountain_pine` | put brushes of long needles at the ends of a low pine's twigs |
| `scrub_oak` | grow a thicket with the same crown |
| `oak_thicket` | grow a clump of crooked stems, with dead twigs inside and leaves in tufts |
| `heath` | make a low carpet of needled shoots, green or gone to rust by `-Dwilt` |
| `mesquite` | make another thicket of the same file by its colours and leaves |
| `scrub`, `sumac` | build bushes of the dry coast from their stems |
| `ivy` | let one plant climb another, here a dead tree |
| `fern` | cut leaflets deep and set them in two ranks |
| `mustard` | make flowers and pods |
| `grass` | bend long blades, some of them dry |
| `boulder` | shape a stone, and grow lichen on it |
| `mossy_stone` | grow one thing all over another, with `moss.zig` |
| `pole` | grow a spruce of a close wood, bare and with dead twigs up to where the light begins |
| `hazel` | build a shrub that turns, sheds its leaves and ends as bare brush |
| `archangel` | make a carpet for a wood's floor out of patches |
| `log`, `snag` | break wood, with `broken.zig`, and let moss climb it |
| `ground_ivy` | lay a creeper on the ground, in another file's leaves |
| `cut_log`, `split_log` | saw a trunk to lengths, and split them |
| `sticks`, `litter`, `crumbs` | strew what has fallen, and what feet leave of it |
| `windfall` | throw down dead boughs, twigs and all, that hold each other off the ground |

To write one, copy the file nearest to it, change its numbers and run again.
