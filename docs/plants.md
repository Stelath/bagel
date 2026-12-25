# Plants from code

A plant is a short Zig file that names its materials and says how it grows. The build runs it, and the bake makes of it what it makes of a scan: levels of detail, a far form, and leaves that move in the wind. The game that ships has the mesh alone.

```zig
const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{}), // an old oak's unless told otherwise
    .leaf = plant.Leaf(.{ .wide = 0.6, .teeth = 9 }),
};

pub fn make(p: *plant.Plant) !void {
    const stem = try p.grow(.{ .long = 2, .thick = .{ 0.02, 0.005 } });
    try p.wood("bark", stem);
    for (try p.along(stem, .{ .count = 30, .from = 0.2 })) |place|
        try p.leaf("leaf", place.at, place.lean(1.1), plant.up, p.between(0.08, 0.12));
}
```

```zig
.meshes = &.{bagel.makePlant(b, "bush", b.path("plants/bush.zig"), 1)}, // in the game's build.zig
```

The last number is the seed: the same one grows the same plant to the bit, another one another of its kind, which shares the first one's textures.

Everything long is an `Axis`, from a trunk to the rib of a fern, and there are six things to do:

| | |
| --- | --- |
| `grow` | Makes an axis: how long, how thick at either end, how crooked, and what it turns to as it grows, the light or the ground. |
| `along` | Gives the places on an axis where the next ones go, or the leaves: singly round it, in pairs, in whorls. `place.lean(1)` is the way that is one radian off the axis. |
| `over` | Gives the places all over what is drawn already in one material, none nearer the next than you say: moss on a stone, grass on a bank. |
| `crown` | Makes a whole tree's worth at once: a trunk, limbs that grow to fill the crown, and branches at their ends to put twigs on. |
| `wood` | Draws an axis in a bark. |
| `leaf` | Draws one leaf, petal, blade of grass or shoot of needles. |

`p.between` and `p.stray` are the usual dice. What none of these make can go into `p.mesh`, a `material.Mesh`.

## Bark and leaves

`plant.Bark` and `plant.Leaf` are [materials from code](materials.md) by a few numbers: for a bark how wide its ridges are, how deep, how it breaks into plates, its colours, algae and lichen; for a leaf its outline, lobes and teeth, veins, how it folds and curls, and the tones it comes in, from young to dead. `needles` makes it a conifer's shoot, `shoots` as well a whole flat spray of them. Any other material file does as well: `.bark = @import("my_bark.zig")`.

Several leaves, each of its own outline and tone, share one image, whose alpha cuts them out; the sheet under it is bent. For drawn, clean leaves set `stray` to 0 and give them one tone.

Bark runs a whole number of times round a limb and shrinks as the limb thins, so that it has no seam and does not stretch. A limb with `.on = &trunk` has its foot fitted to the trunk's side, and where wood is thick its bark is in the mesh as well.

## Cost

Leaves are most of a plant: one within reach of an eye that walks by has some ten triangles, one higher up four. See what the bake prints. `triangle_budget` and `max_texture_size` of the `MeshSource` cut a plant down for a crowd or the browser; fewer and larger leaves do it better.

How many leaves a wood wants follows from the light under it. A closed beech wood has about 7 m² of leaf over each m² of ground (5.6 to 9.5 in 23 of them, Leuschner and others 2006), and a few per cent of the sky's light on its floor or less. Trees that stand 5 m apart have 25 m² each, so a crown some 6 m wide and 200 m² of leaf; wider or thicker ones make night under them.

## Wind

Nothing moves until the game says how the wood and the leaves give way, both, or the leaves come off their twigs:

```zig
app.setWind(mesh, .wood, .foliage);
```

Something low takes more `bend` than a tree's 1, up to 6 for a herb. Each limb, twig and leaf is a piece of its own that touches what bears it: draw a twig so that it starts inside its branch, as the places of `along` do.

[examples/plants](../examples/plants/README.md) has a dozen, and [the forest](../examples/forest/README.md) is planted with some.
