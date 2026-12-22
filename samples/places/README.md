# Places

Three places, each made after a photo: a beach near sunset, a headland in flower under grey cloud, and a waterfall in a wood.

```sh
cd samples/places && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

Keys 1 to 3 stand where the photos were taken; W A S D walk, Shift runs, and the right mouse button looks around. `--view 0,1,2 --frame out.ppm` writes the three pictures. `-Dassets` names the folder of models; a model it lacks is left out, and without the option the places are bare ground and water.

`tools/world.zig` lays the places out on one island of 1024 m. Each file in `tools/sites` is one place, in the frame of the camera that looks at it: metres to its right and ahead.

The falls' plants come from scripts, with Blender 5.3 on the path:

```sh
tools/grow_falls.sh "$HOME/3D Assets"
```

It writes the hanging turf, shrubs, herbs, moss, maples, spruce and the dead trunk to `converted/places` in that folder. `tools/grow_falls.py` models them from numbers and draws single maple leaves, which the forest's `grow_tree.py` makes into trees. After `-- "$HOME/3D Assets"` the Python script takes the names of the plants to grow again. `tools/sites/falls_wood.zig` places them. Two scans go in:

| In the folder | Source | Licence | For |
| --- | --- | --- | --- |
| `dl3d/sources/ambientcg/LeafSet027` | [ambientCG](https://ambientcg.com/a/LeafSet027), `dl3d fetch ambientcg:LeafSet027 --res 2k` | CC0 1.0 | the maple leaf's outline and veins |
| `fab/oak_bark_thqpeg2s_4k` | the forest's oak bark (`samples/forest/README.md`) | as there | the dead trunk's grain |
