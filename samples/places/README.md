# Places

Three places, each made after a photo: a beach near sunset, a headland in flower under grey cloud, and a waterfall in a wood.

```sh
cd samples/places && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

Keys 1 to 3 stand where the photos were taken; W A S D walk, Shift runs, and the right mouse button looks around. Each place has its own sound; M mutes it, and holding R brings rain to hear, with thunder once it pours (there is none to see yet). `--view 0,1,2 --frame out.ppm` writes the three pictures. `-Dassets` names the folder of models; a model it lacks is left out, and without the option the places are bare ground and water.

`tools/world.zig` lays the places out on one island of 1024 m. Each file in `tools/sites` is one place, in the frame of the camera that looks at it: metres to its right and ahead.
