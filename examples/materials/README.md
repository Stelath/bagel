# Materials

Shows a material made from code (see [docs/materials.md](../../docs/materials.md)) on a trunk, a ball and an upright panel, whose shapes follow the material's height, with some glass before them.

| | |
| --- | --- |
| `zig build run` | Shows `materials/oak_bark.zig`. |
| `zig build run -Dmaterial=NAME` | Shows `materials/NAME.zig`. |
| `zig build look -Dmaterial=NAME` | Writes `zig-out/look.png`, a quick picture without the engine. With `--watch`, again at every save. |
| `-Dtexels=4096` | Sharper textures; 2048 by default. |
| `-Dbeside=FOLDER` | A second trunk, of `color.png`, `normal.png` and `roughness.png` in the folder (an absolute path), to compare with. Only its normal map has relief, not its shape. |

Keys 1 to 5 pick what to look at, the arrows go round it and nearer, Q and E move the sun. For pictures without a window: `zig-out/bin/materials --frame bark.ppm --view 0,1,2,3,4`.

| Material | Shows how to |
| --- | --- |
| `oak_bark` | build bark from plates, cracks and lichen |
| `brick_wall` | lay tiles in rows, crumble them, run lime down them |
| `mossy_brick` | lay one material over another |
| `rusty_paint` | chip paint to bare metal and let it rust |
| `forest_floor` | strew leaves over each other |
| `wire_mesh` | cut holes, in metal |
| `varnished_wood` | lay a herringbone, under a tinted coat |
| `glazed_tiles` | lay hexagons, with a coat on the tiles alone |
| `car_paint` | put flakes under a clear coat |
| `velvet` | give cloth its fuzz |
| `denim` | weave |
| `shell_cloth` | crumple a weave, with a thicker thread every few millimetres |
| `glove_leather` | crease a hide and rub its crests |
| `shoe_leather` | let dust stay in the creases of a white one |
| `sole_rubber` | scuff a plain surface |
| `skin` | let light under the surface |
| `lava` | make cracks glow |
| `toon_stone` | make a drawn look |

To write one, copy a file in `materials/`, change it and run again. Look from near and from far: up close a material wants grain and broken edges, from afar patches larger than its pieces, or the tile shows.
