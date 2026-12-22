# Places

Three places, each made after a photo: a beach near sunset, a headland in flower under grey cloud, and a waterfall in a wood.

```sh
cd samples/places && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

Keys 1 to 3 stand where the photos were taken; W A S D walk, Shift runs, and the right mouse button looks around. `--view 0,1,2 --frame out.ppm` writes the three pictures. `-Dassets` names the folder of models; a model it lacks is left out, and without the option the places are bare ground and water.

`tools/world.zig` lays the places out on one island of 1024 m. Each file in `tools/sites` is one place, in the frame of the camera that looks at it: metres to its right and ahead.

The headland's and the dune's plants and the tide's wrack are grown by one Blender script (5.3) into `<assets>/converted/places`:

```sh
blender --background --factory-startup --python-exit-code 1 --python tools/grow_plants.py -- "$HOME/3D Assets/converted/places" [model...]
```

It makes every model unless some are named. The grain of the bark is taken from Poly Haven's [bark_brown_02](https://polyhaven.com/a/bark_brown_02) (CC0) if `polyhaven/textures/bark_brown_02/bark_brown_02_diff_2k.png` is in the assets folder, and painted otherwise. The build looks for models when it is configured: after adding a new file, change `build.zig` or clear `.zig-cache` so that it looks again.
