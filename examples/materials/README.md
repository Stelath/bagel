# Materials

Shows a material made from code (see [docs/materials.md](../../docs/materials.md)) on a trunk, a ball, an upright panel and a patch of ground, whose shapes follow the material's height, with some glass before them.

| | |
| --- | --- |
| `zig build run` | Shows `materials/oak_bark.zig`. |
| `zig build run -Dmaterial=NAME` | Shows `materials/NAME.zig`. |
| `zig build look -Dmaterial=NAME` | Writes `zig-out/look.png`, a quick picture without the engine. With `--watch`, again at every save. |
| `-Dtexels=4096` | Sharper textures; 2048 by default. |
| `-Dbeside=FOLDER` | A second trunk, of `color.png`, `normal.png` and `roughness.png` in the folder (an absolute path), to compare with, and a second patch of ground 20 m behind the first, raised by `height.raw`: 16-bit numbers in rows, low byte first. The trunk's shape has no relief. |
| `-Dmetres=2 -Drelief=0.05` | How wide that one is, and how far it is from its lowest point to its highest, in metres. |
| `-Dstrewn=NAME` | The image of the pieces that lie on the ground as shapes of their own: `-Dmaterial=river_bank -Dstrewn=river_bank_stones`. |

Keys 1 to 6 pick what to look at, the last the material as ground, the arrows go round it and nearer, Q and E move the sun. For pictures without a window: `zig-out/bin/materials --frame bark.ppm --view 0,1,2,3,4,5`.

| Material | Shows how to |
| --- | --- |
| `oak_bark` | build bark from plates, cracks and lichen |
| `brick_wall` | lay tiles in rows, crumble them, run lime down them |
| `mossy_brick` | lay one material over another |
| `rusty_paint` | chip paint to bare metal and let it rust |
| `forest_floor` | strew leaves over each other |
| `litter_floor` | strew leaves, needles and twigs, and let moss grow over them |
| `needle_floor`, `trodden_path` | make other floors of the same pieces |
| `river_gravel` | bed stones of all sizes, the larger on the smaller |
| `river_bank`, `river_bank_stones` | put its larger stones in the mesh instead, whole and undercut |
| `oak_litter` | let bent leaves fall on each other |
| `creek_mud` | dry and crack a surface where it is high, and wet it where it is low |
| `lichen_rock`, `lichen_rock_dark` | split rock along its layers and grow lichens on it |
| `cliff_rock`, `cliff_rock_dark`, `cliff_rock_mossy` | split rock along its joints into sharp blocks, and weather it three ways |
| `hewn_granite` | split it by hand, and show its grains |
| `worn_asphalt` | set chips of stone in what binds them |
| `lichen_ledge` | break it into sheets, and let lichen grow in crumbs |
| `heath_rust`, `heath_green` | grow a mat of low shrubs, moss and dead grass for the ground of open hills |
| `packed_snow`, `settled_snow` | dent it all over, and lay a slab with a soft edge on the first here and there |
| `spruce_bark`, `rotten_wood` | overlap lifted scales, and crack one surface out of another |
| `wire_mesh` | cut holes, in metal |
| `varnished_wood` | lay a herringbone, under a tinted coat |
| `glazed_tiles` | lay hexagons, with a coat on the tiles alone |
| `car_paint` | put flakes under a clear coat |
| `velvet` | give cloth its fuzz |
| `shell_cloth` | crumple a weave, with a thicker thread every few millimetres |
| `glove_leather` | crease a hide and rub its crests |
| `denim`, `cap_twill`, `work_trousers` | weave, and lay dust in the weave |
| `gaiter_jersey` | knit |
| `shirt_cotton` | print over a weave |
| `shoe_leather` | let dust stay in the creases of a white one |
| `sole_rubber` | scuff a plain surface |
| `skin` | let light under the surface |
| `lava` | make cracks glow |
| `toon_stone` | make a drawn look |

To write one, copy a file in `materials/`, change it and run again. Look from near and from far: up close a material wants grain and broken edges, from afar patches larger than its pieces, or the tile shows.
