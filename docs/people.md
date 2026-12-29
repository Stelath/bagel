# People

Bagel builds a mesh, textures and a rig for an adult character. Give it a seed to generate a new identity or supply a fitted face. The [people example](../examples/people/README.md#render-a-new-head) can render a portrait without a recipe file.

They stand, or hold one pose, in a knitted shirt or in a jacket, trousers or shorts, gloves, shoes, a cap and a gaiter. The seed draws their bodies too: height, weight and frame, unless `tall` and `heavy` say otherwise. They breathe, blink, look about and smile; nobody walks yet.

## Fetch the model

The shapes come from Google's GNM v4, under the Apache 2.0 licence. It is not in this repository. Put five files in a folder of your own:

| File | From |
| --- | --- |
| `gnm-v4/gnm_body.npz`, `gnm-v4/gnm_head.npz` | [huggingface.co/google/gnm-v4](https://huggingface.co/google/gnm-v4) |
| `gnm-openxr/gnm_openxr_head.npz` | the same, in `v4_0/` |
| `gnm-sampler/identity_decoder_model.npz` | [github.com/google/GNM](https://github.com/google/GNM), in `gnm/shape/data/semantic_sampler` |
| `gnm-sampler/LICENSE` | the same repository |

A game that ships a person ships something made from the model, so it has to carry the licence and a line of credit.

## A portrait in one line

Use this as a complete [look file](../examples/people/looks/portrait.zig). A different seed generates another identity. This preset includes shoulders, long fair hair with dark regrowth, freckles and lined eyes.

```zig
pub const look = @import("person").portrait(63);
```

For a separate head mesh, use `pub const look = @import("person").portrait(63).with(.{ .shows = .head });`. The [head example](../examples/people/looks/head.zig) also changes the age, skin, hair and eyes. Any `Look` can be the starting point.

```zig
pub const look = @import("person").portrait(84).with(.{
    .shows = .head,
    .skin = .{ .melanin = 0.9 },
    .hair = .{ .length = 0.24, .melanin = 1.2, .roots = 0 },
});
```

`with` returns a copy. It keeps unspecified settings inside `skin`, `eyes` and `hair`. Other supplied fields replace their whole value. For instance a new ancestry replaces all the old weights.

When matching someone from pictures, supply the files from the fitting tools. The fitted face sets its own lid opening. Omitting either optional map clears it so another head's groom and skin do not carry over.

```zig
pub const look = @import("person").portrait(84).fitted(.{
    .face = @embedFile("head.face"),
    .groom = @embedFile("head.hair"),
    .zones = @embedFile("head.zones"),
});
```

A seed generates a new face. Matching the shape, strand paths and pigments of a specific person requires fitting those inputs. Keep personal files outside version control. See the [people example](../examples/people/README.md) for three angles and nine lights.

## Describe somebody

```zig
const person = @import("person");

pub const look: person.Look = .{
    .seed = 11,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.4 },
    .age = 37,
    .skin = .{ .melanin = 0.42, .freckles = 0.25 },
    .hair = .{ .melanin = 1.2, .length = 0.042, .sides = 0.22, .beard = 0.7 },
};
```

Another seed is another person with the same numbers. [tools/person/person.zig](../tools/person/person.zig) lists every number and its range.

Hair 15 centimetres long or longer is parted and falls: `.hair = .{ .length = 0.42, .parting = 0.006, .wave = 0.6, .roots = 1.4 }` reaches past the shoulders in loose waves and is darker at its roots; `.regrown` is how far up that goes. `.tucked = 1` lays it behind the ears. Shorter hair stands as it is cut, the sides to `sides` of the top.

`.skin = .{ .wet = 0.85 }` is somebody just out of the water: a film that fills the pores and shines, and drops where it has run off. `.hair = .{ .arms = 1 }` grows hair on the forearms, which lies flat and in points when they are wet. The hair on a wet head stays dry, so far.

The body model's hands and feet are smooth, and its toes run together. The tool adds nails, knuckles, folds, tendons, veins and the palm's lines, and parts the toes; the leaner, the older and the more of a man somebody is, the more the tendons and veins show.

In `build.zig`, with `bagel.people` to draw skin, hair and eyes:

```zig
const someone = bagel.makePerson(b, "someone", b.path("looks/someone.zig"), .{ .cwd_relative = model_folder }, 4096);
bagel.addGame(b, .{ .name = "game", .root = b.path("game.zig"), .use = &.{bagel.people}, .meshes = &.{someone} });
```

For the built-in portrait, the mesh declaration in `build.zig` can also use a seed directly, with no look file.

```zig
const someone = bagel.makePortrait(b, "someone", 63, .{ .cwd_relative = model_folder }, 4096);
```

In the game it is a mesh like any other: `try app.addBakedMesh("someone")`.

## Bring them to life

```zig
var life: bagel.Life = .init(3);
// Once, in place of `addBakedMesh`:
someone = try app.addPerson("someone", 0.06);
// Once a frame:
app.stand(someone, life.advance(&someone.rig, .{ .smile = 0.6, .at = eye_in_their_space }, dt));
```

[src/world/life.zig](../src/world/life.zig) breathes, blinks, sways and moves the eyes from thing to thing. A `Mood` says how much they smile, squint and pant, how the head is turned, and what they look at. From a third of a smile on the lips part. Skin that a smile presses together reddens and its lines deepen; where it is drawn tight it pales.

## Pose and clothes

```zig
    .pose = .{
        .hips = .{ 0, 0.98, 0 },
        .lean = 22,
        .bend = 25,
        .hands = .{ // left, then right; null hangs down
            .{ .at = .{ 0.27, 1.08, 0.60 }, .along = .{ 1, 0, 0 }, .radius = 0.016, .elbow = .{ 0.6, 1.1, 0.2 } },
            null,
        },
    },
    .wears = .{ .jacket = .{ .tile = 0.4 }, .trousers = .{ .tile = 0.32, .loose = 0.7 }, .gloves = .{}, .shoes = .{} },
```

`.pose = .{ .drop = 34 }` is somebody at ease: the arms let down, the fingers a little bent.

Places are in metres from the ground under them, x to their left, y up, z ahead. A hand closes round a bar of the radius it is given, finger by finger until each touches; the bar itself is the game's. With `.open = .{ .ahead = .{ 0, -0.3, 1 } }` it is an open hand instead: its wrist is at `at`, it points `ahead`, and `along` still runs from the thumb to the little finger; `bend` and `apart` are its fingers'. Feet go where their ankles are told. The build says so when an arm or a leg is too short.

A jacket and trousers are cut from the skin, sewn a little too large and too long, and left to settle on the posed body, so they fold where it bends. Each lies on what is worn beneath it: trousers on the shoes, the jacket on the trousers. `loose` says how much too large. Trousers with `.short = true` end above the knee. With `.shirt = false` and no jacket they wear nothing above the waist. A jacket with `.shirt = true` is a work shirt: a collar, its top snap undone, pockets, and sleeves that end above the elbow. A gaiter is a tube of jersey about the neck, too long for it, so it lies in rings; a shirt lies over it. Gloves are the hands' own skin made thicker, with seams. Shoes are laced over a tongue and stand on a sole two centimetres thick, by which whoever wears them is taller. Each garment is one material of its own name, for the game to give, and the soles are another, `soles`:

```zig
var someone = bagel.makePerson(...);
someone.materials = std.mem.concat(b.allocator, bagel.MeshSource.MaterialUse, &.{ someone.materials, &.{
    .{ .material = "jacket", .textures = bagel.makeMaterial(b, b.path("materials/shell.zig"), 1024) },
} }) catch @panic("OOM");
```

`tile` is that recipe's `size`. Skin under the clothes is left out; with trousers and no shoes the feet are bare.

For somebody seen from their own eyes, make them twice, with `.shows = .body` and `.shows = .head`: the head then is a mesh of its own, which a game can put where only its shadow is seen.

## Matching hair to several views

The hair fitter keeps the sampled roots on the scalp while adjusting the outer strands against the wall masks in the supplied camera views. After a render, `Pictures.conform(points, skin, rendered)` can refine the same 3D guides in place. Pass a dictionary of Boolean foreground masks with the same image size and view names. Check all views again after modifying a groom.

The hair file supplies the parting and the paths. The tool measures regrowth in metres along each strand. Lighter locks show less dark pigment at the root. Long ends attach near the shoulders. Set `.wave = 0` and `.tucked = 0` to keep the original wave and sweep. Use `.tucked = 0.8, .tuck_side = .left` for a partial tuck on the person's left. The default is `.both`. Some strands nearest the forehead fall free of a partial tuck. They follow the same paths from every camera.

## Matching colour across views

Use `.hair.dye` to tint the head hair independently of brows and lashes. Each component is a linear RGB fraction between 0 and 1. The default keeps all three at 1. For example, `.dye = .{ 1, 0.9, 1 }` absorbs a tenth of the green light.

[appearance.py](../tools/person/match/appearance.py) fits one set of pigments to several aligned pictures. Use the cameras and masks from the hair fit. Render the same pose and lighting at the camera resolution. Exclude highlights and occluders from the face masks.

```
python tools/person/match/appearance.py person.gltf views.json lines.npz fitted.hair --groom original.hair front=render.png:reference.png side=profile.png:side.png
python tools/person/match/appearance.py person.gltf views.json lines.npz skin.zones front=render.png:reference.png side=profile.png:side.png
```

Use the exact groom that made the mesh. The first command checks strand visibility against the triangles of the head, body and clothes before fitting tones at 0, 60, 120 and 180 mm from the root. The tool interpolates along each strand and keeps the last tone through the tip. Supply only views where the hair is arranged the same way.

The reader accepts single-tone grooms (version 1) and four-tone grooms (versions 2 and 3). The fitter uses version 2 for tones in the usual 0–1 range. When a correction needs more contrast, it remaps the four bytes per strand to cover −0.5 to 1.5 and writes version 3. Root darkening stays bounded. Keep the original file if you also use an older build.

Rebuild with `.hair.groom = @embedFile("fitted.hair")` and render again before fitting the skin. The second command checks skin samples against the nearest opaque triangles and writes signed offsets for melanin, blood and yellow pigment on a 256 × 256 grid. Exclude hair and brow strands in the supplied face masks. Each view's total influence scales with the square root of its accumulated sample weight, so a front view with four times the evidence gets twice the influence of a profile.

Set `.skin.zones = @embedFile("skin.zones")`. For another skin pass, supply the previous file with `--prior` and the new renders. Check another light as well, since cast shadows can bias the fit.

## How it is drawn

- **Faces** lie as far from the average as real ones do, about 3 millimetres, and are uneven from left to right by up to about 1. The model's own sampler gives just over half of that spread, so the tool adds the rest; `character` says how much, from 0 for the average. A look can also give a face that is known, as `.face = @embedFile("name.face")` ([face.zig](../tools/person/face.zig) says what is in the file): 253 numbers for who it is, 383 for how it holds itself, a shift for each point, and the way its own folds, lips and brows go. After subdivision the tool adds those fine folds and closes small gaps between opposing lip surfaces. Expressions can still part the lips.
- **To get that file from pictures of somebody** who said yes, or of a made face, [tools/person/match/solve.py](../tools/person/match/solve.py) takes points that a face network saw, the curves drawn for compare.py, and how the model's own sampler spreads such people, and solves cameras, gaze, head and how the face is held, all pictures at once. What the numbers cannot say it adds as the shift of each point (`--step e`), and `--face` names the file it writes.
- **To see how near a look comes to pictures** of whom it should be, [tools/person/match/compare.py](../tools/person/match/compare.py) lays its lids, outline and nostrils on curves drawn over them, and prints the distances, how strongly eyes, brows and lips stand out, and the position, brightness and area of each catchlight. It also counts visible tooth material in the rest pose. The fitter reports unmatched samples alongside each held-out curve error. These scripts need numpy, scipy and Pillow.
- **Skin** is coloured by its two pigments, so a darker or a flushed one keeps its unevenness. `.skin.yellow` is what food has left in it, which takes blue alone: more of it is warmer, not darker. Its light is gathered from around each pixel as far as skin carries it, red the furthest, by a pass of its own: 1.0 millimetre for red on average, 0.35 for green and 0.18 for blue. It does not cross a fold. It shines in two lobes, its own rough surface's and that of the oil on it, which is strongest on the brow, the nose and the lips. Pore-scale roughness broadens the reflection from dry skin. The lip, nail, lid and water layers still set their own roughness. Ears and the wings of the nose let the sun through.
- **Folds** the model is too coarse for are cut into the shape after it: lids, lips, nostrils, the corners of the mouth, the jaw. How much of the sky each place sees is traced once and kept in the blue channel of the roughness texture, where other materials keep metal. It darkens creases that shadow maps are too coarse for. An upper lid's fold opens as the eye shuts, and its shade goes with it.
- **Hair** grows from the numbers of `.hair`. Hair grown elsewhere can be given strand by strand instead, as `.hair.groom = @embedFile("name.hair")` ([groom.zig](../tools/person/groom.zig) says what is in the file); `.hair` still says its colour. [tools/person/match/hair.py](../tools/person/match/hair.py) grows such a file on the head of a look that already has long hair: one from every root of a scalp with 170 to the square centimetre (`dense`), about 100,000 in all, in tufts and locks that part, fall, are lifted by what grows beneath them and lie before or behind the shoulders (what grows behind the ears always behind), from a dozen numbers, or as deep as an outline and along lines traced over pictures. What grows at the forehead is a curtain of its own that lies over the rest: `curtain` says how far back it goes, `open` how much of the face it leaves free, and `swing` how far it turns outward below the eyes. It is thin ribbons lit along their length: mirrored on the outside, through the hair, and back from its far side. How many hairs lie about each place, each way, is counted once when the mesh is loaded, so hair is dark at its roots and lets more light through the fairer it is. How a lock's hairs lie in layers, and how much light many pale hairs send back, follow charbaby (MIT, `licenses/charbaby.txt`). Anti-aliasing averages it with its neighbours while it moves, so that strands finer than a pixel do not flicker. From further off fewer are drawn, each as much wider, but no wider than about half a pixel. Lashes, beard, down and the edge of the hairline are left out there: the hairline is painted on the skin as well, as thickly as it grows over each place of it, and so is the beard. When `.hair.roots` is positive, the tool bakes a mask of extra pigment along the regrowth. It softens indirect shine near dark roots without moving strands or changing the grey hairs. Rebuild the person to generate the mask. Brows are hairs alone and stay. Skin that looks bare has a down of its own, which shows against the light; `.hair.down` says how much.
- **Eyes** have a curved cornea. The view refracts through it to the iris. The visibility pass measures the current lid opening for the shadow on the eye, so the shadow follows a blink while the iris turns. On cards with ray tracing they mirror what is there, as does the gloss of the skin. On others they mirror the sky and the sun out of doors, and indoors one soft light from the side the room is brightest. Tears stand along the lower lid. The lashes taper and fan towards the outer corner. The lower row starts below the wet margin. Increasing `.eyes.lined` up to 1 thickens the lashes and the upper liner. The shadow of the lid continues beyond the liner.

## Limits

- Hair is finer than a pixel at a metre. A little shimmer is left at its outline when a head turns, and it is softer moving than still.
- Without ray tracing, bounced light indoors is kept in cells about as large as a hand. A face shows their edges as faint patches.
- Cloth feels the skin it covers and what is worn beneath it, not its own folds or other limbs: a sleeve can pass through a knee it leans on.
- A shoe does not bend at the toes.
- A bare chest has neither nipples nor hair, and toes do not move one by one.
- Turn on `contact_shadows` for the sun on people: without it a jagged edge between sun and shade shows on skin. On cards without ray tracing it still steps a little on skin, and the outline of a limb close to the eye takes a thin dark edge. In sharp folds of cloth thin slivers of light can be left.
- The shade of the lids is painted into the eye, so an eye that looks far aside takes it along.
- Hair stays as it is in the wind, and long hair goes with the head and the shoulders it lies on without swinging.

[examples/people](../examples/people/README.md) shows somebody by day and in a room.
