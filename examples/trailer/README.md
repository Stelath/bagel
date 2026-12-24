# Trailer

Seventy-five short shots, two hundred seconds in all, as an action camera would have taken them: snow, bikes, sea, air, fire and orbit, played live one after the other.

```sh
cd examples/trailer && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets/trailer"
```

Space stops and starts the film; the arrows go a shot back or on. `--view N` is shot N, and from 1000 on the film's frame N - 1000 (`--view 24,1330 --frame out.ppm` writes several); `--film FRAME --sequence N --frame out.ppm` writes N pictures, a frame of the film each. `zig build test` tests the camera.

`src/shots.zig` lists the shots: when each starts, its lens, and the function that sets it up, in one file for each kind of place. `src/stage.zig` is what they are set up with, `src/kit.zig` what more than one needs. A shot whose models are missing is blocked out in plain shapes.

## Models

`-Dassets` names a folder with `made/`, which the scripts in `assets/` fill, `polyhaven/`, and `turns.bin`: how the camera turns, four floats for each frame, if there is such a file. They need Python with numpy, scipy and opencv, and Blender 5.3 for `gear.py`.

| Script | Makes |
| --- | --- |
| `alps.py` | The snowed-in range and its closer pieces, from survey heights as square numpy arrays |
| `gear.py`, then `dress.py` | People in winter clothes, what a skier sees of himself, skis and poles, a sledge, a pack |
| `laden.py` | The snow on firs and rocks, and lumps to throw; `test_laden.py` tests it |

The closer pieces are 160 m across. Their middles, in metres east and south of the range's, are where `src/snow.zig` has its shots:

| Piece | East | South | Shots |
| --- | --- | --- | --- |
| `gully` | -1131 | 1462 | peak selfie, couloir |
| `face` | -136 | 1376 | steep face |
| `crest` | -959 | 2387 | cornice |
| `ridge` | 470 | -866 | summit ridge |
| `wood` | 1204 | -1196 | pillow fall, rock gully, powder forest |
| `field` | -2076 | 3450 | snow vehicle, snow tow |

From [Poly Haven](https://polyhaven.com/license) (CC0): `fir_sapling_medium`, `fir_tree_01`, `namaqualand_boulder_03`. From [ambientCG](https://ambientcg.com) (CC0): Snow006, Snow009A, Snow010A. The people are the MakeHuman project's base mesh (CC0) in clothes of our own.
