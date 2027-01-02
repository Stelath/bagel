# Trailer

Seventy-five short shots, two hundred seconds in all, as an action camera would have taken them: snow, bikes, sea, air, fire and orbit, played live one after the other.

```sh
cd examples/trailer && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets/trailer"
```

Space stops and starts the film; the arrows go a shot back or on. `--view N` is shot N, and from 1000 on the film's frame N - 1000 (`--view 24,1330 --frame out.ppm` writes several); `--film FRAME --sequence N --hold z --frame out.ppm` writes N pictures, a frame of the film each. `zig build test` tests the camera. Snow that is ploughed starts untouched: `--run-up 90 --warm 90` goes 90 frames of the way there first and neither writes nor times them, which gives the snow tow its cloud.

`src/shots.zig` lists the shots: when each starts, its lens, and the function that sets it up, in one file for each kind of place. `src/stage.zig` is what they are set up with, `src/kit.zig` what more than one needs. A shot whose models are missing is blocked out in plain shapes, or shows no more than its sky if it is on dirt, on ramps or by the fjord.

`-Dmodel` with the folder of the [head model](../../docs/people.md) puts a man from [examples/people](../people/README.md), who breathes, blinks and looks at the lens, on the motorbike at the ramp's foot.

## Models

`-Dassets` names a folder with `made/`, which the scripts in `assets/` fill, and `turns.bin`: how the camera turns, four floats for each frame, if there is such a file. They need Python with numpy, scipy and opencv, and Blender 5.3 for `gear.py`, `rider.py`, `close.py` and `man.py`.

| Script | Makes |
| --- | --- |
| `alps.py` | The snowed-in range and its closer pieces, from survey heights as square numpy arrays |
| `gear.py`, then `dress.py` | People in winter clothes, what a skier sees of himself, skis and poles, a sledge, a pack; those who ride and their machines |
| `suit.py`, `rider.py`, then `wear.py` | Those who ride, stand by, fly and hang: a body posed on its machine, hands closed on the grips, cloth thrown into folds; then their helmets, glasses, boots, prints, wings and harness |
| `decal.py`, then `close.py` and `man.py` | A motorbike, and the man on it, half a metre before the lens, and the front of a mountain bike as its rider sees it: our own prints as pictures, then each part with its bolts, seams and wear, his cloth thrown into folds as he sits down. `baked.py` bakes the wear into their textures |
| `sculpt.py` | Blocks of rock, snow and dug earth, cut and heaped by hand. The rock and snow of `crack` are drawn by code: give it the folder with `lichen_rock`, `lichen_rock_dark`, `packed_snow` and `settled_snow` as `examples/materials` makes them, for they raise its faces |
| `laden.py` | The snow on firs and rocks, and lumps to throw. Its `laid` lays snow on any solid volume, thick on what is flat, over edges and down cracks; `sculpt.py` uses it. `laden.py firs` makes small closed firs under snow for whole valleys (`far_fir_a` to `_c`). `test_laden.py` tests it |
| `lake.py` | A snowed-in lake among dry hills, or with another name a wooded basin under deep snow (`basin`, 40 km east, below the rock gully), from survey heights |
| `lot.py` | The ramps, the lot they stand on, the bank of loose earth beside them (`heap`), its crane, stands, cars and clutter, and what stands round it: heaps, a shed, tents, low buildings and wires (`horizon`). The earth (`materials/lot_earth*.zig`) and the mat on the ramps are code, `materials/ramp_mat.zig`; near the ground its strands are triangles as well |
| `tools/bike.zig` (built and run by `build.zig`) | What turns with the bars of the motocross bike: fork, clamps, bars, levers, hoses, gauge, plate and mudguard, from the material tool's machine parts, in `materials/moto_*.zig` and the spacecraft's metals |
| `tools/tow.zig` (built and run by `build.zig`) | The tube towed over the snow, with its straps, seams and handles, and the bar its rider holds, in the materials `tube_red*`, `black_webbing` and `bar_carbon` |
| `earth.py` | Dirt and ochre earth to ride on, the hills about it, weeds in flower, a banner and a tank, and where its plants grow (`earth.bin`), from survey heights |
| `fjord.py` | A road along the side of a deep valley, a summit, a bay in a wall of rock over a fjord, the land round them, and where the road and its plants are (`fjord.bin`), from survey heights; and the wings and helmet of the one who flies (`suit_wing`) |
| `surveyed.py` | Real ground to fly over: the road one flies down, its hill, its valley and the land beyond (`fly_near`, `fly_crags`, `fly_road`, `fly_hill`, `fly_far`, `fly_beyond`) and where its plants stand (`heath.bin`), from survey heights, map lines, measured colours and scans of rock |

The spacecraft needs none of these: `tools/craft.zig` makes it during the build, in the materials of `materials/`.

The range's closer pieces are 160 m across. Their middles, in metres east and south of the range's, are where `src/snow.zig` has its shots:

| Piece | East | South | Shots |
| --- | --- | --- | --- |
| `gully` | -1131 | 1462 | peak selfie, couloir |
| `face` | -136 | 1376 | steep face |
| `crest` | -959 | 2387 | cornice |
| `ridge` | 470 | -866 | summit ridge |
| `wood` | 1204 | -1196 | pillow fall, powder forest, rock gully without `basin` |
| `field` | -2076 | 3450 | snow vehicle, snow tow |

`surveyed.py`'s land is not in this repository. Its heights are © Kartverket ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)), cut out, turned and carved for the road; its lines © OpenStreetMap contributors ([ODbL](https://www.openstreetmap.org/copyright)); its colours contain modified Copernicus Sentinel data 2022. What the script makes from them needs the same credits wherever it is shown.

The plants and stones come from the recipes of `examples/plants`. Pictures that some scripts still take from [Poly Haven](https://polyhaven.com/license) (CC0): `namaqualand_boulder_03`, and in `textures/` the pictures `red_dirt_mud_01`, `rocky_trail_02`, `sandstone_cracks`, `lichen_rock`, `leafy_grass`, `aerial_grass_rock`, `aerial_rocks_02`, `aerial_rocks_04`, `rock_face_03`, `mossy_rock`, `asphalt_01`, `dirt_floor`, `brown_mud_dry`, `rocks_ground_02` and `walnut_veneer`. From [ambientCG](https://ambientcg.com) (CC0): Snow006, Snow009A, Snow010A. The people are the MakeHuman project's base mesh, and some of its community's skins and brows (CC0), in clothes of our own.
