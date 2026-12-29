# Materials from code

A game can make its textures instead of downloading them. A material is a short Zig file that says how a surface is built up; the build runs it, and the bake packs the result as it packs a scan's images. The game that ships has the textures alone, and cannot tell where they came from.

```zig
const material = @import("material");

pub const size = .{ 1, 1 }; // the metres one tile covers

pub fn make(m: material.Maker) !material.Surface {
    const stones = try m.cells(.{ .size = .{ 0.08, 0.08 }, .seed = 1 });
    const grain = try m.noise(.{ .size = .{ 0.01, 0.01 }, .seed = 2, .octaves = 4 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, stones.inside, stones.id, grain) |*h, *c, *r, inside, id, g| {
        const stone = material.smooth(0, 0.3, inside);
        h.* = 0.02 * stone + 0.0003 * g;
        c.* = material.mix(.{ 0.04, 0.03, 0.02 }, .{ 0.2, 0.19, 0.17 }, stone * (0.6 + 0.4 * id));
        r.* = 0.9 - 0.2 * stone;
    }
    return out;
}
```

A field is one number for each texel, so anything that looks at one texel at a time is a loop; `m.place(i)` says where texel `i` lies. What looks further is a function of `Maker`:

| | |
| --- | --- |
| `noise` | Smooth random bumps, mean 0 and spread 1. Unequal sizes make streaks and fibres; `octaves` add finer layers. |
| `cells` | Irregular pieces, as plates, stones or cracked mud: `inside`, 0 on the border and about 1 in the middle, and a random number and a slope for each. |
| `tiles` | Bricks, planks, slabs, with each row shifted or not, in herringbone or as hexagons: metres to the `edge`, and the same random number and slope. |
| `joints` | Rock broken along straight cracks, of which the younger end at the older: metres to the nearest `edge`, how far it is `open`, and how far each block stands `out`. |
| `weave` | Threads over and under each other: linen, denim, baskets. |
| `scatter` | Strews leaves, pebbles or scratches, everywhere or where a field lets them: calls a `draw` of yours for every texel under each. |
| `patches` | Patches of many sizes with gaps between them, or the larger lying on the smaller: stones in a bed, blots, puddles. Metres `inside`, a random number, and where in it a texel lies. |
| `Pile` | Lets stones and meshes, such as bent leaves, fall one after another: each looks for a low place, leans, and hides what it lies on. You paint them afterwards, from the point `on` the piece that each texel shows. `Solid` puts the same stone in a mesh, whole and undercut. |
| `bend` | Pushes a pattern about, so that straight lines wander. |
| `blur` | A field less its blur is what stands out or lies deep: where edges wear and dirt gathers. |
| `openness` | How much sky each texel sees, less in cracks: for dirt, moss and darker depths. |
| `distance` | Metres to the nearest texel of a mask, for wear that spreads from an edge. |
| `ranked` | Turns a field into shares, so that `> 0.7` is just three tenths of the tile. |
| `drip` | Runs a field down the tile, as rust and water do. |
| `sample` | A field between its texels, for a mesh shaped by a material's height. |
| `layer` | One material over another by a mask; either can be another file's. |
| `crust`, `crumbs`, `moss` | Grow lichens, as skins or in crumbs and heaps, or cushions of moss on a surface that is there: rock, bark, roofs, soil. |

`smooth`, `mix`, `lerp`, `ramp` and `shade` are the usual helpers for one texel. A surface can also have `metal` (1 where it is bare metal) and `opacity` (cut out below a half, for leaves and wire).

A clear coat, fuzz, light under the surface, light of its own: those are the material's `finish`, one line of the same file, and `Surface.finish` says how much of it each texel has where not all have it. The game needs the package that draws it ([docs/packages.md](packages.md#finishes)).

```zig
pub const finish: material.Finish = .{ .coat = 1, .coat_tint = .{ 0.95, 0.8, 0.55 } }; // varnish
```

Sizes are in metres, everything repeats with the tile, and a seed always gives the same pattern, at any number of texels. The normal map comes from the height. Colours are linear.

## Use one

```zig
const bark = bagel.makeMaterial(b, b.path("materials/oak_bark.zig"), 2048);
// on a glTF mesh, in place of the textures of its material of that name
.meshes = &.{.{ .name = "oak", .source = ..., .materials = &.{.{ .material = "bark", .textures = bark }} }},
// or as a layer of a world's ground
.ground = &.{soil.ground(b, "soil")},
```

A tile for the ground is square, and has no finish there. A tool of the game's own can make meshes for materials too, with `material.Mesh`, paint one without seams by the noise of `material.space`, and run a recipe to shape one by its height: `bagel.materialModule`, and [examples/materials/tools/shapes.zig](../examples/materials/tools/shapes.zig).

For machines, `material.machine` ([tools/material/machine.zig](../tools/material/machine.zig)) has the parts: `turned` spins an outline about an axis, its corners truly rounded, and `plate`, `bolt` and `bolts` lay panels, blankets, brackets and rows of screws on a flat side or on what was turned. `lever` is a tapered blade along a curve (brake levers, pedals, cranks), and `curve` gives the points of a hose or a cable for `Mesh.tube`. A thing is a list of such calls, as the spacecraft in [examples/trailer/tools/craft.zig](../examples/trailer/tools/craft.zig).

## What it does not do

Height shapes a mesh when it is made, not as it is drawn; `Surface.shaped` then keeps out of the normal map what the mesh already shows. Nothing in a material moves or changes as the game runs, but for its finish. A material is made in seconds, on one core, when it or the kit has changed.

[examples/materials](../examples/materials/README.md) shows a material in the engine's light, beside a scan if you have one.
