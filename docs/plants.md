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
.meshes = &.{bagel.makePlant(b, "bush", b.path("plants/bush.zig"), .{})}, // in the game's build.zig
```

The last argument says which of its kind it is and how it does. All of a kind share their textures.

| | |
| --- | --- |
| `.seed = 2` | Another one. The same seed grows the same plant to the bit. |
| `.age = 0.5` | 1 is grown, less is younger, more is older. The recipe reads `p.age` and makes of it what is right for the plant: a taller fir, a snag rotted down to a stump. |
| `.wilt = 0.4` | From 0, green, to 1, dead. |

A leaf wilts by itself if its shape has `fading`, the tones it goes through from the first yellow to the last brown: about as many turn as `p.wilt` says, no two alike, and they curl and hang as they dry. A recipe may set `p.wilt` anew for each frond or branch, so that the oldest go first, and draw fewer leaves where they have fallen.

Everything long is an `Axis`, from a trunk to the rib of a fern, and there are seven things to do:

| | |
| --- | --- |
| `grow` | Makes an axis: how long, how thick at either end, how crooked, and what it turns to as it grows, the light or the ground. |
| `along` | Gives the places on an axis where the next ones go, or the leaves: singly round it, in pairs, in whorls. `place.lean(1)` is the way that is one radian off the axis. |
| `over` | Gives the places all over what is drawn already in one material, none nearer the next than you say: moss on a stone, grass on a bank. |
| `crown` | Makes a whole tree's worth at once: a trunk, limbs that grow to fill the crown, and branches at their ends to put twigs on. `.form = .open` makes each seed's outline as unlike the next one's as trees that stand alone are. |
| `wood` | Draws an axis in a bark. |
| `leaf` | Draws one leaf, petal, blade of grass or shoot of needles. |
| `once` and `put` | `once` draws a piece, such as a bough, by a function of yours and tells how high it will stand; `put` places it, turned and scaled, as often as you like, and it takes memory once. |

`p.between` and `p.stray` are the usual dice. What none of these make can go into `p.mesh`, a `material.Mesh`.

## Bark and leaves

`plant.Bark` and `plant.Leaf` are [materials from code](materials.md) by a few numbers: for a bark how wide its ridges are, how deep, how it breaks into plates, its colours, algae and lichen, and on young bark its `pores`; for a leaf its outline, lobes and teeth, or `scallops` all round a round one, veins, how it folds and curls, and the tones it comes in, from young to dead. `needles` makes it a conifer's shoot, `shoots` as well a whole flat spray of them; with `round` so many needles stand all round the shoot, each of them drawn, for an eye that comes near; they lie to its sides like a spruce's, or with `swept = .{ 1, 1 }` stand out all round like a pine's. Any other material file does as well: `.bark = @import("my_bark.zig")`, or `@import("spruce_bark")` for one from another folder that the build names in `bagel.makePlantWith(b, "pole", recipe, .{}, &.{.{ "spruce_bark", b.path("materials/spruce_bark.zig") }})`. Leaves that are dead from the start have `.through = plant.dead`; those that lie on the ground have `.lying = true` as well, and are lit as it is, not as if they hung in a crown; and `under` says how much paler and more deeply ribbed a leaf's lower side is.

Several leaves, each of its own outline and tone, share one image, whose alpha cuts them out; the sheet under it is bent. For drawn, clean leaves set `stray` and `eaten` to 0 and give them one tone.

Bark runs a whole number of times round a limb and shrinks as the limb thins, so that it has no seam and does not stretch. A limb with `.on = &trunk` has its foot fitted to the trunk's side, and where wood is thick its bark is in the mesh as well, with corners every `cell` metres near the ground (a `Look`'s, or a `pub const` of the material file's): a third of a plate shows it. Where a limb leaves a thicker one, that one's bark closes round its foot by itself, as far out as its `collar` says: more for one that has died. One that is `open` has no tip, for the break or the cut that you draw there: `examples/plants/plants/broken.zig` tears one off.

## In the wind

There is nothing to write. The tool sees from the limbs and leaves as you draw them what hangs on what, and the game's wind turns each leaf about its stalk, each twig of up to a metre and a half about its foot with the shoots on it and each bough, with all that is on it, about its own: long ones wide and slow, short ones little and quicker. A plant on one stem bends as a whole, and one with several sways stem by stem. A limb of more than 5 m that bears others is stem too, and what grows on it are the boughs: else a handful of limbs would carry a crown's leaves and all on one would go together. What you draw into `p.mesh` by hand goes with the limb it is nearest to.

`App.setWind` says how much of all this a mesh does. A glTF from elsewhere can say what hangs on what in three attributes of its vertices, `_LEAF`, `_TWIG` and `_BOUGH`: four floats each, the place that the leaf, twig or bough grows from and then 1 for a leaf, the limb's length in metres for the others, or 0 for none. Without them the engine guesses from what touches what.

## Cost

Leaves are most of a plant: one within reach of an eye that walks by has some ten triangles, one higher up four. See what the bake prints. `triangle_budget` and `max_texture_size` of the `MeshSource` cut a plant down for a crowd or the browser: wood first, down to a quarter of the budget, then leaves, and those left grow for the lost ones, so leave room for two triangles a leaf. Far off they grow until they are twice `foliage_error` pixels wide. A needle is one triangle: 1.4 million of them take some 270 MB, so give a tree that nobody comes near fewer and wider ones.

A broad-leaved tree that one can also walk under wants leaves of their true size, some hundred thousand of them. Draw a dozen boughs with `once` and `put` them on all of its branches, as `examples/forest/plants/tree.zig` does. Give the leaf an `outline`, or from near by it is a kite of four triangles. Give the `MeshSource` a `voxel_side` of 128 and a `foliage_error` of 0.5, or the leaves swell in the middle distance. Leave `triangle_budget` out, for it would unfold the boughs.

How many leaves a wood wants follows from the light under it. A closed beech wood has about 7 m² of leaf over each m² of ground (5.6 to 9.5 in 23 of them, Leuschner and others 2006), and a few per cent of the sky's light on its floor or less. Trees that stand 5 m apart have 25 m² each, so a crown some 6 m wide and 200 m² of leaf; wider or thicker ones make night under them.

## Where they grow

`bagel.settle` strews kinds of things over a piece of ground, each where it finds what it wants. They come in turn, the large ones first, and each kind has a function that says of a place, from 0 to 1, how likely it grows there:

```zig
fn fern(s: bagel.Site) f32 {
    return @max(0, s.hollow + s.patch) * (1 - s.light); // in clumps, in hollows, in the shade of the kinds before it
}

const found = try bagel.settle(arena, .{ -50, -50 }, .{ 50, 50 }, {}, height, &.{
    .{ .tries = 0.1, .apart = 2, .foot = 0.3, .crown = 3, .shade = 0.7 }, // trees: 2 m apart, each 0.3 m thick
    .{ .tries = 0.5, .grows = fern, .apart = 0.6 },
}, 1);
for (found[1]) |at| _ = try app.addInstance(fern_mesh, at);
```

A `Site` knows its height, slope and hollow, how much light the kinds before leave it, how far it is to the nearest of them, and a noise for clumps. What you put somewhere by hand goes into `by_hand`, and the rest makes room for it. For a whole landscape that streams in round the camera use `addGroundCover`.

## Wind

Nothing moves until the game says how the wood and the leaves give way, both, or the leaves come off their twigs:

```zig
app.setWind(mesh, .wood, .foliage);
```

Something low takes more `bend` than a tree's 1, up to 6 for a herb. Each limb, twig and leaf is a piece of its own that touches what bears it: draw a twig so that it starts inside its branch, as the places of `along` do.

[examples/plants](../examples/plants/README.md) has two dozen and a clearing planted with them, and [the forest](../examples/forest/README.md) is planted with some.
