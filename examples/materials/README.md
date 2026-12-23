# Materials

Shows a material made from code (see [docs/materials.md](../../docs/materials.md)) on a trunk, a ball and an upright panel, whose shapes follow the material's height.

| | |
| --- | --- |
| `zig build run` | Shows `materials/oak_bark.zig`. |
| `zig build run -Dmaterial=NAME` | Shows `materials/NAME.zig`. |
| `-Dtexels=4096` | Sharper textures; 2048 by default. |
| `-Dbeside=FOLDER` | A second trunk, of `color.png`, `normal.png` and `roughness.png` in the folder (an absolute path), to compare with. Only its normal map has relief, not its shape. |

Keys 1 to 4 pick what to look at, the arrows go round it and nearer, Q and E move the sun. For pictures without a window: `zig-out/bin/materials --frame bark.ppm --view 0,1,2,3`.

To write one, copy a file in `materials/`, change it and run again. Look from near and from far: up close a material wants grain and broken edges, from afar patches larger than its pieces, or the tile shows.
