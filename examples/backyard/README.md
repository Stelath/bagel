# Backyard

A house and its garden on a late afternoon, after a one-minute film seen through one man's eyes: he gets up from an armchair, goes out by the back door, looks up into a maple, and comes in again. The film, [backyard-pov](https://github.com/RezAIT00/agent-demos/tree/main/prompts/backyard-pov), was modelled and path traced in Blender; this plays the same scene in the engine.

```sh
cd examples/backyard && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

W A S D walk, Shift runs, and the right mouse button looks around. F plays the film through its own camera, with its door, focus and exposure, and again hands the camera back where it is; `-- --film 23.5` starts there. `--view 18,705 --frame out.ppm` writes frames of the film, 30 to its second, and `--view 0 --sequence 300 --hold space --frame out.ppm` five seconds of it at 60 a second.

Without `-Dassets` the garden is its floor plan in plain boxes, and there is no film to play.

## The models

Nothing of the film is in this repository. Its scene is a [download of 1 GB](https://github.com/RezAIT00/agent-demos/releases/tag/backyard-pov-scene) with one `.blend` for each part in `publish`. `tools/import.py` makes the models from it with Blender 5.3, a part at a time:

```sh
blender --background --factory-startup --disable-autoexec --python tools/import.py -- <scene>/publish "$HOME/3D Assets/converted/backyard" SHELL
```

The parts are SHELL, DOOR, EXTERIOR, YARD, LAWN, TREES, PLANTS, HORIZON, LIVING, KITCHEN, PROPS and BODY; a pattern after the part makes only the models it matches. Once they are made, this writes the film's camera and joins the lists of where everything stands:

```sh
python3 tools/import.py <the film's source>/core "$HOME/3D Assets/converted/backyard"
```

The film's page states no licence, so none of its code is here and what the importer makes is for your own use. The models and textures in the scene come from many makers and have their own credits, most of them CC BY or CC0; `CREDITS.md` in the download names them.
