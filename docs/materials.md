# Materials from code

A game can make its textures instead of downloading them. A material is a short Zig file that says how a surface is built up; the build runs it, and the bake packs the result as it packs a scan's images. The game that ships has the textures alone, and cannot tell where they came from.

```zig
const material = @import("material");

pub const size = .{ 1, 1 }; // the metres one tile covers

pub fn make(m: material.Maker) !material.Surface {
    const stones = try m.cells(.{ .size = .{ 0.08, 0.08 }, .seed = 1 });
    const grain = try m.noise(.{ .size = .{ 0.01, 0.01 }, .seed = 2, .octaves = 4 });
    const height = try m.field();
    const color = try m.colors();
    const roughness = try m.field();
    for (height, color, roughness, stones.edge, stones.id, grain) |*h, *c, *r, edge, id, g| {
        const stone = material.smooth(0, 0.3, edge);
        h.* = 0.02 * stone + 0.0003 * g;
        c.* = material.mix(.{ 0.04, 0.03, 0.02 }, .{ 0.2, 0.19, 0.17 }, stone * (0.6 + 0.4 * id));
        r.* = 0.9 - 0.2 * stone;
    }
    return .{ .height = height, .color = color, .roughness = roughness };
}
```

A field is one number for each texel, so anything that looks at one texel at a time is a loop. What looks further is a function of `Maker`:

| | |
| --- | --- |
| `noise` | Smooth random bumps, mean 0 and spread 1. Unequal sizes make streaks and fibres; `octaves` add finer layers. |
| `cells` | Irregular pieces, as plates, stones or cracked mud: how far from the border, a random number and a slope for each. |
| `tiles` | Bricks, planks, slabs, with each row shifted or not, in herringbone or as hexagons: the same three as `cells`, the edge in metres. |
| `weave` | Threads over and under each other: linen, denim, baskets. |
| `scatter` | Strews leaves, pebbles or scratches: calls a `draw` of yours for every texel under each. |
| `bend` | Pushes a pattern about, so that straight lines wander. |
| `blur` | A field less its blur is what stands out or lies deep: where edges wear and dirt gathers. |
| `openness` | How much sky each texel sees, less in cracks: for dirt, moss and darker depths. |
| `distance` | Metres to the nearest texel of a mask, for wear that spreads from an edge. |
| `flow` | Carries a field down the slopes of another, as rain does dirt. |
| `ranked` | Turns a field into shares, so that `> 0.7` is just three tenths of the tile. |
| `drip` | Runs a field down the tile, as rust and water do. |
| `layer` | One material over another by a mask; either can be another file's. |

`smooth`, `mix`, `lerp`, `ramp` and `shade` are the usual helpers for one texel. A surface can also have `metal` (1 where it is bare metal) and `opacity` (cut out below a half, for leaves and wire), and `finish` says where a clear coat or glow lies.

Sizes are in metres, everything repeats with the tile, and a seed always gives the same pattern. The normal map comes from the height. Colours are linear.

## Use one

```zig
const bark = bagel.makeMaterial(b, b.path("materials/oak_bark.zig"), 2048);
// on a glTF mesh, in place of the textures of its material of that name
.meshes = &.{.{ .name = "oak", .source = ..., .materials = &.{.{ .material = "bark", .textures = bark }} }},
// or as a layer of a world's ground, two metres a tile
.ground = &.{bark.ground(b, "bark", 2)},
```

The ground takes one size for both ways, so a tile for it is square. To shape a mesh by a material's height as well, a tool of the game's own can run the recipe: `bagel.materialModule`, and [examples/materials/tools/shapes.zig](../examples/materials/tools/shapes.zig).

## What it does not do

The images hold colour, normal, roughness, metal, holes and how much finish. What the finish is, a clear coat, fuzz, skin or glow, the game says ([docs/packages.md](packages.md#finishes)); so too whether a mesh hides its texture's repeat. Height shapes a mesh when it is made, not as it is drawn.

[examples/materials](../examples/materials/README.md) shows a material in the engine's light, beside a scan if you have one.
