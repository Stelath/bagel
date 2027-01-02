# Packages

A package takes over one part of the renderer. A game lists the ones it uses in `build.zig`; the engine's own do whatever none of them does, so a game that lists none looks as it always has.

| Part | What it decides | The engine's own | Also in the engine |
| --- | --- | --- | --- |
| `surface` | How a material answers the light that reaches it | `bagel.realistic` | `bagel.cel`, two flat tones; `bagel.layered`, clear coats, cloth, skin, thin sheets and glow; `bagel.people`, the same with skin and hair fit for faces |
| `lights` | What lights there are besides the sun and the sky | `bagel.daylight`: none | `bagel.lamps`: bulbs, spotlights, soft panels |
| `air` | What lies between a surface and the camera | `bagel.haze`: haze, the weather's fog and mist, shafts of sun | `bagel.dust`, to stand before the haze: dusty rooms, where the sun shows as a shaft with motes in it |
| `textures` | Where a material's textures are read | `bagel.plain`: where the mesh says | `bagel.varied`, which hides that they repeat |
| `sky` | What is seen where nothing stands in front | `bagel.dome`: the sky over flat land, with its weather | `bagel.planet`: a whole planet, from its ground to far out in space |
| `rebuild` | How the picture drawn becomes a steady one of the window's size | temporal anti-aliasing | in [packages/](../packages), for vendors' libraries: `dlss`, `fsr`, `metalfx` |
| `frame` | What is drawn in a picture, and in which order | `bagel.Realistic` | A cartoon with ink around its outlines, in [examples/toyworld](../examples/toyworld/inked.zig). [Write your own](#a-frame-of-your-own) |

The parts do not know each other. A cel-shaded game keeps the engine's shadows, bounced light and fog until it replaces them:

```zig
bagel.addGame(b, .{ .name = "toon", .root = b.path("game.zig"), .use = &.{bagel.cel} });
```

## Extras

Some tools do not take over a part: they add lines to the shaders of many. A game that wants one says so in its build, and all others are built without:

```zig
bagel.addGame(b, .{ .name = "sled", .root = b.path("game.zig"), .extras = .{ .wide_lens = true } });
```

| Extra | What it allows |
| --- | --- |
| `wide_lens` | `app.environment.lens.wide`: the true picture of a fisheye or an action camera |

Asked for in the game and not in its build, it fails with `error.WideLensLeftOut`.

Others are Zig a game calls itself. They stand in [extras/](../extras), each a module with one public file. A game lists them in `use` and imports them by name; one it does not list is never compiled:

```zig
bagel.addGame(b, .{ .name = "hike", .root = b.path("game.zig"), .use = &.{ bagel.nature, bagel.footsteps } });
```

| Extra | What it brings |
| --- | --- |
| `bagel.nature` | The [sound of the open air](audio.md): wind, water, rain, thunder, birds, insects |
| `bagel.footsteps` | The sound of walking, by what is underfoot |
| `bagel.glass` | [Bottles, lenses and thick panes](#lamps-and-dust) that bend and mirror |
| `bagel.windows` | [Flat windows](#lamps-and-dust) that mirror and carry dirt |
| `bagel.loose` | [Snow, sand and mud](loose-ground.md) that keep their tracks, and grains that fly |
| `bagel.plume` | [Thick clouds](loose-ground.md#thick-clouds) of powder, dust or ash |
| `bagel.ground` | [A world's ground](../README.md#write-a-game), its grass, and the forest in the distance |
| `bagel.marks` | [Footprints and tyre tracks](loose-ground.md#prints-without-the-rest) on that ground. List it before `bagel.ground` |
| `bagel.water` | [The sea, streams and falls](water.md). List it before `bagel.windows` and `bagel.glass`, which are seen over it |

An extra gets what a game gets, `bagel`, and the core modules `audio`, `math` and `world_format`. The engine's inner files and other extras are out of its reach: the game passes one what the other knows. For one of your own, `.{ .part = .extra, .name = "Forge", .module = "forge", .file = b.path("forge.zig") }`.

### Extras that draw

An extra that draws has a public `Layer`, a struct whose fields all have defaults, and a function in it for each place in the frame where it takes part. A game finds it as `app.extras().forge`.

| Place | When it is called | What the frame can hand it |
| --- | --- | --- |
| `simulate` | Before anything is drawn | `*const bagel.Stage`, `bagel.Last` (the last frame's picture and depth), `bagel.Tables`, the sky's light, `bagel.Lighting` |
| `depth` | With what is solid, before the shadows | `*gpu.RenderPass`, to draw its own solids into |
| `shadow` | After the shadows and the bounced light, before anything has its colour | `*const bagel.Stage`, `bagel.Seen`, `bagel.Lighting`, `?*const bagel.Rooms`, `*bagel.Mirrors`, which draws what flat glazing mirrors |
| `surface` | With what is solid, when it gets its colour | `*gpu.RenderPass` and `bagel.Variant`, to draw the same solids again, lit |
| `colour` | After all that is solid has its colour | `*const bagel.Stage`, `bagel.Seen`, `bagel.Lighting`, `*bagel.Scene`, the picture to draw on |
| `seeThrough` | After that, before the lens | The same, and `?bagel.Ground`. An extra that draws a new picture puts it into the `Scene` |
| `afterSmoothing` | After the anti-aliasing and the motion blur | `*const bagel.Stage`, `bagel.Seen`, `bagel.Lighting`, `*bagel.Steady`, for what smoothing would wipe out |

A function takes only what it needs, in any order. The build looks each parameter up by its type:

```zig
pub fn afterSmoothing(layer: *Layer, s: *const bagel.Stage, light: bagel.Lighting, steady: *bagel.Steady) !void
```

What an extra has to tell others it returns, and the frame or a later extra takes it by type in the same way:

| Returned | From | Says |
| --- | --- | --- |
| `bagel.Veil` | `simulate` | What a cloud lets through of the sun. Its package sets `.veils = true`; the shaders of games without one never ask |
| `bagel.Marks` | `simulate` | The pictures of prints, and where they lie on the ground now |
| `bagel.Ground` | `simulate` | A world's heights, for its shadows and its bounced light, and what its far trees look like from above |
| `bagel.Hidden` | `simulate` | Below this height nothing is seen, so no bounced light is gathered there |
| `bagel.Cover` | `afterSmoothing` | It hides what lies behind, as far as this depth |

`!?bagel.Veil` is for what isn't there in every frame; who takes it takes a `?bagel.Veil`. Two extras that make the same thing, one that takes what nobody makes, and one listed in `use` before the one it needs don't build, and the message says what to change.

`bagel.Stage` holds the device, the frame, the camera and the time. `s.renewed` changes when the pictures are made anew, as after a change of size; what an extra made to fit them has to go then. `s.passes.label` names a pass for `--passes`, one call for each. A `deinit(layer, device, allocator)` is called at the end, and a `restart(layer, app)` when the game starts over. `tests`, a list of structs with `init`, `frame` and `deinit`, joins the self-test.

Its shaders lie beside its file and are listed in its package, `.shaders = &.{.{ .name = "forge" }}`; the extra reads one with `@embedFile("shaders/forge")`. They can import the engine's.

The list of extras is fixed when the game is built. A frame calls them directly, in the order of `use`, and a game that lists none has no trace of them. What is there to be seen through, as glass is, says so with `pub const see_through = true` in its `Layer` and comes after everything that is drawn at the same places; listed earlier, it doesn't build.

## A frame of your own

`bagel.Realistic`, in [src/render/realistic.zig](../src/render/realistic.zig), draws shadows, bounced light, the lens and the rest. A game that wants less, more or another order brings a frame of its own, made of the engine's steps and of new ones:

```zig
const inked: bagel.Package = .{ .part = .frame, .name = "Inked", .module = "inked", .file = b.path("inked.zig"), .shaders = &.{.{ .name = "outline" }} };
bagel.addGame(b, .{ .name = "toyworld", .root = b.path("game.zig"), .use = &.{ bagel.cel, inked } });
```

A frame is a struct with its steps as fields and one function that runs them. Each step hands on what it made, so a step can't run before the one it needs:

```zig
pub fn draw(f: *Inked, s: *bagel.Stage) !void {
    const light = f.lights();
    try f.smoothing.shake(s);
    f.sky.draw(s);
    try f.solids.ready(s, light);
    f.bright.prepare(s, 0);

    const seen = try f.solids.find(s);
    try f.shadows.draw(s, &f.solids, light, null, null, .{});
    const scene = try f.solids.colour(s, seen);
    try f.outline.draw(s, scene); // the game's own step

    const steady = try f.smoothing.draw(s, &f.solids, scene, f.bright, null, f.sky.turned());
    try f.screen.draw(s, steady, f.bright, null, null);
}
```

It needs `solids: bagel.steps.Solids`, which holds the game's meshes; `init(device)`; `lights()`, what its materials are lit by; `draw(stage)`; and `places`, the [places](#extras-that-draw) where it asks the extras with `s.ask` or `s.gather`. An extra that draws at any other place doesn't build with it.

| Step | What it does |
| --- | --- |
| `steps.Sky` | The sky, and the light and haze that come from it |
| `steps.Solids` | `find` says what is seen in each pixel, `colour` lights it |
| `steps.Shadows` | The sun's shadows |
| `steps.Bounce` | Light from one surface to the next. `steps.Bounced` with `.none(device)` stands in for it, at no cost |
| `steps.Meter` | How bright the picture is, as an eye gets used to it. `steps.Bright` stands in for it, with a fixed exposure |
| `steps.Lens` | Depth of field, motion blur, glare |
| `steps.Smoothing` | Anti-aliasing. `shake` comes first in a frame and needs `draw` later in it |
| `steps.Screen` | The picture on the screen, with its tone curve |
| `steps.Between` | Pictures between the drawn ones, for the vendors' packages |

What a game sets for a step the frame leaves out does nothing, so `app.setEffects` and the command line work with every frame. A function that can't do without one, such as `app.addGlazing`, doesn't build.

A step of your own may have any of these, and the engine calls them:

| Function | When |
| --- | --- |
| `deinit(device, allocator)` | At the end |
| `restart(device)` | The game starts over |
| `setQuality(quality)` | The player picks another quality |
| `moved(change)`, `stirred(change)` | A mesh was put elsewhere, or bent where it stands. `change` is a `bagel.steps.Solids.Moved` |
| `invalidate()` | What stands in the world has changed: nothing kept from earlier frames holds |

The frame is fixed when the game is built, and its steps are called directly: one that is left out costs nothing.

## Finishes

`bagel.layered` and `bagel.varied` do nothing until a material asks for it. A [material from code](materials.md) says so in its own file. For any other, and to change one as the game runs, there is `setFinish`:

```zig
const table = try app.addBakedMesh("table");
try app.setFinish(table, 0, .{ .coat = 1, .coat_tint = .{ 0.95, 0.8, 0.55 } }); // varnish
try app.setFinish(lamp, 1, .{ .glow = .{ 5000, 3800, 2400 } }); // switched on
```

A mesh whose finish the game has no package for is drawn without, and says so in the log; `setFinish` fails.

| Field | Gives | Needs |
| --- | --- | --- |
| `coat`, `coat_roughness`, `coat_tint` | a clear or tinted layer over the rest: lacquer, varnish, glaze | `layered` |
| `cloth`, `cloth_roughness` | fuzz that catches light at the edges: velvet, felt | `layered` |
| `skin`, `skin_depth` | light that spreads beneath the surface: skin, wax, fruit | `layered`, or `people` for a finer spread in a pass of its own |
| `through` | light that comes out of the other side of a thin sheet: paper, a leaf, a hair. Not with `skin` | `layered` |
| `glow` | light of its own. It lights what is around it only where bounced light is gathered from the screen (`screen_bounce`) | `layered` |
| `specular` | how much it mirrors, 1 for as much as others as rough: less for dry, hairy and porous things, a third for leaves | `layered` |
| `brushed` | highlights drawn out across fine lines, which run along the texture's v: 0.5 for rolled or taped metal, 0.8 for a brushed sheet; OpenPBR's `specular_roughness_anisotropy`. For lights and the sun; what rays mirror stays round | `layered` |
| `hair` | hairs, lit along their length; the mesh's normals have to point along them | `people` |
| `vary` | textures shifted from patch to patch, for bark, soil and rust; bricks would break | `varied` |

[examples/materials](../examples/materials/README.md) has one of each.

## Lamps and dust

Both read a list the environment points to, which the game keeps and may change every frame. Units are the sun's: candela and metres.

```zig
bagel.addGame(b, .{ .name = "inn", .root = b.path("game.zig"), .use = &.{ bagel.lamps, bagel.dust, bagel.haze }, .clashes = .{ .air = .stack } });
```

```zig
var lamps = [_]bagel.Lamp{
    .{ .position = .{ 0, 2.2, 0 }, .reach = 6 }, // a bulb, all round
    .{ .position = .{ 3, 2.8, 1 }, .light = .{ 900, 850, 700 }, .facing = .{ 0, -1, 0 }, .spread = 0.5 }, // a spotlight
    .{ .position = .{ 0, 1.5, -4 }, .light = .{ 60, 70, 90 }, .radius = 0.5, .facing = .{ 0, 0, 1 }, .highlight = 0 }, // fills in the dark, unseen
};
const dust = [_]bagel.Dust{.{ .centre = .{ 0, 1.5, 0 }, .half = .{ 4, 1.5, 4 }, .motes = 300 }};

app.environment.lamps = &lamps;
app.environment.dust = &dust;
```

Every surface answers a lamp as it does the sun, so finishes and cartoons work under them. The 16 lamps whose light is nearest the camera are lit and the 4 nearest boxes of dust drawn; a box with `puff` thins out from its middle, for breath or gas. A lamp casts no shadow: give it no more `reach` than its room, or a way to face. The shaft and the motes follow the sun's own shadows, through whatever window or hole there is.

Glass is an [extra](#extras), `bagel.glass`, which draws once a game adds a piece: `app.extras().glass.add(app, mesh, .{}, &.{place})`, or `addBaked` with the name of a mesh. Pieces show through each other, bend, tint and blur what is behind them and mirror what is before them. `move` puts one elsewhere, or away. They cast no shadow, and the lens's blur takes them for as far off as what is behind them. For flat windows, `bagel.windows` costs less: `app.extras().windows.add(app, windows, dirt)` draws panes that mirror the light about them and carry dirt, but bend nothing, and `move` swings one with its door. Rooms get the less light through one for its sheets and for an insect screen before it (`Glazing.screen`); without ray tracing the sun's own patches on the floor do not, yet. That holds for any flat glazing, drawn or not: `app.addGlazing` is all the light needs.

## A planet

`bagel.planet` draws the ball the scene stands on or flies over: its curve, the thin line of its air against space, the clouds as volumes with their shadows, and the sun on its sea. The air is `Environment.atmosphere`, the one a scene on the ground has, so a rocket can start under the sky and end above it.

```zig
bagel.addGame(b, .{ .name = "orbit", .root = b.path("game.zig"), .use = &.{bagel.planet} });
```

```zig
app.environment.planet = .{
    .altitude = 400_000, // metres from its ground to the world's height 0
    .turn = bagel.math.axisAngle(.{ 1, 0, 0 }, flown / app.environment.atmosphere.ground_radius), // what lies below
    .weather = .{ .cloud_cover = 0.5, .cloud_height = 700, .cloud_thickness = 2600, .cloud_depth = 60, .wind_speed = 7 },
    .stillness = 0.5, // with the wind, what kind of cloud: heaps, gust rings, patches, lanes, closed sheets
};
```

Where clouds stand is worked out once, on maps about the place below the eye ([shaders/planetweather.slang](../shaders/planetweather.slang)), and again when it has gone some 160 km. What is too small for them comes from a volume of noise, read at the true height, so sides are steep and tops bulge. A cloud is the same from the ground and from space, and what is smaller than a pixel only softens it.

Its middle is straight below the camera, however far down. Left null, the sky is the engine's own. A sky of your own can stand on the same planet and paint it differently: [examples/toyworld](../examples/toyworld/toy_world.slang) asks it where the ground and the clouds are, in twenty lines. Its `Package` sets `.planet = true`.

## Write your own

A package is a Slang file with a struct in it. `ISurface`, `ILights`, `IAir`, `ITextures` and `ISky` in [shaders/lighting.slang](../shaders/lighting.slang) say what the struct has to do. A package imports `lighting` for them, `sky` for the sun and the sky, and `shared` for the maths; [shaders/cel.slang](../shaders/cel.slang) is a whole one.

```slang
// ground_fog.slang: fog that lies below ten metres
import shared;
import sky;
import lighting;

struct GroundFog : IAir {
    static float4 between(float3 world, float2 uv) {
        float low = saturate(1 - world.y / 10);
        float through = exp(-0.02 * low * length(world - sky.eye.xyz));
        return float4((1 - through) * skyIrradiance(float3(0, 1, 0)) / PI, through);
    }
}
```

```zig
const ground_fog: bagel.Package = .{ .part = .air, .name = "GroundFog", .module = "ground_fog", .file = b.path("ground_fog.slang") };
```

A surface answers one light at a time and then the light from everywhere else, and looks none up itself: the engine works out what reaches it and does not ask about a light behind a solid surface. Air gives back the light it adds and the share of what is behind that gets through. What a struct leaves out has a default: a surface's far trees and voxels are shaded as one plain surface, and water and drops see the same air as everything else.

## Two for one part

Two packages for the same part stop the build, and the message names them. A game that means it says so:

```zig
.use = &.{ bagel.haze, ground_fog },
.clashes = .{ .air = .stack }, // both, the last in front; or .last for only the last
```

Surfaces and lights take `.last`. To mix two in one game, write one that calls either.

## The last steps of the picture

`rebuild` is chosen as the game starts and not as it is built, since one game runs on many graphics cards. Each vendor's library is a package of its own with everything of that vendor in it, so taking its folder away leaves an engine that builds. A game adds the ones it wants beside `bagel` in `build.zig.zon` (`.dlss = .{ .path = "../../packages/dlss" }`) and lists them, the best first:

```zig
.use = &.{ @import("dlss").upscaler, @import("fsr").upscaler, @import("metalfx").upscaler },
.clashes = .{ .rebuild = .first }, // several may be built for one system; without this that stops the build
```

The first that runs on the card there is makes the picture. If none does, the engine's own does it and the log says so. `app.setUpscaler("fsr")`, or `--upscaler fsr`, asks for one by name, and `"taa"` for the engine's own. The FSR package has only run on an NVIDIA card so far, never on one of AMD's. NVIDIA's and AMD's libraries are not in this repository: each folder's README says where to get them, how to build with them and what a game that ships them has to do.

A `rebuild` package that takes the grain out of light by rays itself says so with `.raw = true`, in its `Package` and in its `Step`. While it makes the picture, such light goes into it with its grain, not filtered and hardly shared between frames, and `picture.guides` has what each surface scatters and mirrors, which way it faces and how rough it is. A game without one has none of those shaders, textures or passes. Rays are Vulkan's alone; where the engine finds light without them its grain is out of it already.

`between` makes a picture to show between every two drawn ones. The engine has none of its own, so without a package, or where none runs, only drawn pictures are shown. `@import("dlss").frames`, `@import("fsr").frames` and `@import("metalfx").frames` are three; `app.setBetween("dlss_frames")` or `--between dlss_frames` asks for one by name, and `"none"` for drawn pictures alone.

- The package gets the finished picture as it is shown, with the frame's depth and motion, the camera, the way between this frame's view and the last one's, and, if the lens bends the picture, a map of how. It writes one more picture of the same size.
- The engine decides the order and the time: the made picture goes to the window as soon as it is done, the drawn one half a frame later. So a drawn picture is always shown late; it looks smoother and answers the hand no sooner. Draw 60 a second or more before you use it.
- An interface is to be drawn over both pictures, after this step. The engine draws none yet.
- It needs the engine's anti-aliasing or a `rebuild` package, which find the motion. After `app.cameraCut()` the package is told that the last frame does not count.
- What moves without saying so, as water does today, is guessed from its look alone.

To write one, give a package a Zig `.file` with a `bagel.Step` in it, under the package's name:

```zig
const nearest: bagel.Package = .{ .part = .rebuild, .name = "nearest", .module = "nearest", .file = b.path("nearest.zig") };
```

```zig
// nearest.zig: large, square pixels
const bagel = @import("bagel");
pub const nearest: bagel.Step = .{ .name = "nearest", .open = open, .draw = draw, .close = close };
```

`open` makes what it needs, `draw` reads the frame's `bagel.Picture` ([src/steps.zig](../src/steps.zig)) and writes `picture.output`, and `close` gives back what `open` made. It uses the engine's own `bagel.gpu`, or the raw handles described at the top of [src/gpu.zig](../src/gpu.zig) for a library that records its own commands. One that has to link such a library gives `.make` instead of `.file`; [packages/dlss](../packages/dlss/build.zig) does.

## What it costs

The choice is made when the game is built. It becomes a line of the shaders' source (of `rebuild` and `between`, a list the engine goes through as it starts), and each pass calls the package directly, so no frame looks it up, no pass is added, and what a game does not use is not in it. The GPU's compiler then folds the calls away: on an M1 Pro the passes that shade are as long as when the lighting was one function, or shorter, but for the far canopy's, 0.4% longer.

Lamps and dust cost what they cover. In the hollow of [examples/squirrel](../examples/squirrel/README.md), where one lamp and one box of dust fill the picture, they add about two milliseconds to twelve at 1080 rows on `high` (M1 Pro), most of it the dust's; out in its wood, with both out of reach, about half a millisecond to seventeen.

## Not yet

- Water, foam and falls are drawn through the air part, but light themselves; the surface part does not change them.
- The planet draws in none of the browsers, and has not been tried on Metal. Its sea has no land in it, its maps are made whole in one frame, its haze does not lie over what stands on the ground, and mirrors and bounced light see the plain sky and one colour of ground. It is marched whole for every pixel: some milliseconds a million of them.
- The sky draws its own haze and fog. An air package adds to it with `beyond`.
- One surface part lights the whole game; what differs by material is its finish. A look of your own can have the finishes too: name a `Layered<Mine>` in your file, as [shaders/layered.slang](../shaders/layered.slang) does with the engine's.
- Lamps light what is drawn as triangles, grass and ground included, and not water, falls, glass, far trees or the air. What they light passes light on only where bounced light is gathered from the screen (`screen_bounce`).
- Far off, as voxels, a mesh is lit without its finish. One that glows keeps its triangles at every distance instead.
- A package is one file. It can import the engine's modules, not a second file of its own.
- A package of your own has no settings at run time but a material's finish, which `ISurface.prepare` is given: it reads the environment's (`sky`), or constants in its file.
