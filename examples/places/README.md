# Places

Three places, each made after a photo: a beach near sunset, a headland in flower under grey cloud, and a waterfall in a wood.

```sh
cd examples/places && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

Keys 1 to 3 stand where the photos were taken; W A S D walk, Shift runs, and the right mouse button looks around. The lens focuses as the photo did only where it was taken; a few steps away all is sharp. F, or `--walk SECOND` from the start, walks down the beach along the water for forty seconds; F again leaves the walk. Each place has its own sound; M mutes it, and holding R brings rain to hear, with thunder once it pours (there is none to see yet). `--view 0,1,2 --frame out.ppm` writes the three pictures. `-Dassets` names the folder of models; a model it lacks is left out, and without the option the places are ground, water and what is built.

`tools/package.sh "$HOME/3D Assets"` packs them with their models into one zip in `zig-out`, about 520 MB, which runs without this repository on the same kind of machine.

`tools/world.zig` lays the places out on one island of 1024 m. Each file in `tools/sites` is one place, in the frame of the camera that looks at it: metres to its right and ahead.

The headland's and the dune's plants and the tide's wrack are grown by one Blender script (5.3) into `<assets>/converted/places`:

```sh
blender --background --factory-startup --python-exit-code 1 --python tools/grow_plants.py -- "$HOME/3D Assets/converted/places" [model...]
```

It makes every model unless some are named. The grain of the bark is taken from Poly Haven's [bark_brown_02](https://polyhaven.com/a/bark_brown_02) (CC0) if `polyhaven/textures/bark_brown_02/bark_brown_02_diff_2k.png` is in the assets folder, and painted otherwise. The build looks for models when it is configured: after adding a new file, change `build.zig` or clear `.zig-cache` so that it looks again.

The rock is carved by a script, which writes its models to `converted/places` in the folder of models. It needs Blender. What is built (`src/built.zig`) and the footprints (`src/prints.zig`) are made by the game.

The sand is two scans from Poly Haven (CC0), [damp_beach_sand](https://polyhaven.com/a/damp_beach_sand) and [sand_03](https://polyhaven.com/a/sand_03), where their 4K images are in `polyhaven/sand` in the folder of models, named `<id>_Diffuse.jpg`, `<id>_nor_gl.jpg`, `<id>_Rough.jpg` and `<id>_Displacement.png`; `tools/sand.zig` makes sand for a build without them.

```sh
blender -b -P tools/carve_rocks.py -- "$HOME/3D Assets"
```

The scans it reads, from [Poly Haven](https://polyhaven.com/license) (CC0), are `rock_face_03` (the cliff), `rocks_ground_02` (the headland's rock), `rock_boulder_dry` (the beach's boulders), each by `dl3d fetch --res 2k --format jpg polyhaven:<id>`; and Megascans' Mossy Forest Floor, for moss.

The falls' plants come from scripts, with Blender 5.3 on the path:

```sh
tools/grow_falls.sh "$HOME/3D Assets"
```

It writes the hanging turf, shrubs, herbs, moss, maples, spruce and the dead trunk to `converted/places` in that folder. `tools/grow_falls.py` models them from numbers and draws single maple leaves, which the forest's `grow_tree.py` makes into trees. After `-- "$HOME/3D Assets"` the Python script takes the names of the plants to grow again. `tools/sites/falls_wood.zig` places them. Two scans go in:

| In the folder | Source | Licence | For |
| --- | --- | --- | --- |
| `dl3d/sources/ambientcg/LeafSet027` | [ambientCG](https://ambientcg.com/a/LeafSet027), `dl3d fetch ambientcg:LeafSet027 --res 2k` | CC0 1.0 | the maple leaf's outline and veins |
| `fab/oak_bark_thqpeg2s_4k` | the forest's oak bark (`examples/forest/README.md`) | as there | the dead trunk's grain |
