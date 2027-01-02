# Loose ground and grains

Snow, sand or mud that is ploughed, packs down, piles up and keeps its tracks; the grains that fly from it; and the air they hang in. A game says what the ground is made of and what moves through it. The three trade matter: what is ploughed fast flies off, what lands lies on the ground from then on, and wind drives the surface along.

All of it is [extras](packages.md#extras): a game lists the ones it uses in its build, and others have none of it. `bagel.loose` is the ground, the grains and their air, `bagel.plume` [thick clouds](#thick-clouds), and `bagel.marks` [prints](#prints-without-the-rest) on ground that does not give way.

```zig
bagel.addGame(b, .{ .name = "snow", .root = b.path("game.zig"), .use = &.{bagel.loose} });
```

With both, list `plume` before `loose`: grains are drawn over the cloud then.

## Where things are

- **[extras/loose/pack.zig](../extras/loose/pack.zig)**: the ground, a surface of its own over whatever the game draws beneath. Cells of a centimetre go with the eye, and four times as wide ones round those remember what went on further off.
- **[extras/loose/grains.zig](../extras/loose/grains.zig)**: up to a million grains, each with its own size, weight and drag, moved and drawn on the GPU alone.
- **[extras/loose/air.zig](../extras/loose/air.zig)**: the air about the eye, 16 by 8 by 16 m in cells of 12.5 cm. Flying matter drags it along and is carried by it, and it holds what hangs: powder, dust, mist.
- **[extras/plume/plume.zig](../extras/plume/plume.zig)**: a thick cloud thrown up fast, a wall of powder or dust, in a box of air of its own that a game asks for.
- **[extras/marks/marks.zig](../extras/marks/marks.zig)**: footprints and tyre tracks pressed into the ground of a world.
- In the core, for any extra: **[src/render/flow.zig](../src/render/flow.zig)** keeps moving air from piling up, and **[src/render/volume.zig](../src/render/volume.zig)** is the light inside a thick cloud near by.

## Using it

```zig
const loose = &app.extras().loose;

// What may fly, once: each kind with its weight, its look and how many there may be.
try loose.drawGrains(app, &.{ dust, powder, clods });

// The ground, over what the scene draws `deep` metres below it.
try loose.lay(app, .{
    .corner = .{ -30, -30 }, .spacing = 0.25, .size = .{ 241, 241 }, .heights = heights,
    .deep = 0.4, .colour = .{ 0.86, 0.88, 0.9 }, .weighs = 120,
    .flies = &.{ .{ .kind = 0, .part = 0.008, .size = .{ 0.00004, 0.0002 } }, .{ .kind = 1, .part = 0.12, .size = .{ 0.0004, 0.003 } } },
});

// What moves, every frame: where it is, how it is turned, and how fast it goes and spins.
loose.setSolids(&.{.{ .at = at, .half = .{ 0.14, 0.015, 0.8 }, .turn = turn, .velocity = velocity, .spin = spin }});

// Grains from anywhere else, with or without loose ground.
loose.throw(.{ .kind = 1, .at = at, .velocity = velocity, .count = 500, .size = .{ 0.0005, 0.002 } });
```

[examples/snow](../examples/snow/game.zig) is a slope and a board that carves down it, in one file and with no assets: `cd examples/snow && zig build run -Doptimize=ReleaseFast`.

`lies` and `stands` are the slopes that loose and settled matter stay on, `packs` is how much gives way under weight and is not pushed aside, and `flies` lists up to four kinds that tear off, finest first. Dry sand is `.weighs = 1500, .packs = 0.02, .stands = 0.7`. Leave `flies` out and nothing leaves the ground. Wind over 4 m/s drives the first two kinds along it (`app.environment.weather`).

A velocity must be the way really gone since the last frame, or tracks break up. The ground is simulated, so it starts whole: let a scene run a second or two before a picture that should show a plume. Laid again, as for the next scene, it starts whole and what was in the air is gone; with as many heights it takes no more memory. `lay(app, null)` takes the ground away.

With nothing about, tiles that nothing touches and grains that have gone take no time.

## Thick clouds

Grains are for what can be told apart. A wall of powder behind a machine, dust behind a car or ash is too much for them, and `bagel.plume` makes room for it: a box that goes with the camera, long the way the cloud lies. Every shader that asks for the sun learns of its shadow, and only in games that list it.

```zig
// 14 by 6 by 44 m in cells of 12.5 cm; what the air carries has cells half as wide.
const plume = &app.extras().plume;
try plume.draw(app, .{ .cells = .{ 112, 48, 352 }, .cell = 0.125, .from = .{ -12, -0.25, -33 }, .ground = 0 });

// Where it is thrown up, every frame.
plume.throw(.{ .at = at, .along = .{ 1, 0, 0 }, .round = 0.5, .moved = moved, .velocity = .{ -1, 4, -3 }, .turmoil = 3, .thick = 6 });
```

It rolls up, sinks, stops at the ground and thins out, hides what is behind it, throws a soft shadow and lights the ground about it. `colour`, the share of light its grains send on, makes it snow, dust or smoke (snow and water keep next to nothing back, 0.9999 and more: with 0.995 a wall of it loses most of what should come through); `torn` says how ragged it is. `draw(app, null)` takes it away.

- The solve is the grains' own air's, with a longer box. Eddies too small for the cells are carried as so much energy, after Schechter and Bridson (2008), and stir the matter by noise that goes along with it, as in Kim et al., "Wavelet Turbulence" (2008).
- Its light has three parts (`shaders/volume.slang`): thrown once, bent a little and still on the sun's way, and thrown many times. The first two follow from how much lies between a place and the sun; the third is handed from cell to cell in a coarse grid, in colour, so that the ground's light and the sky's come into it. Half of what a grain takes from a ray it sends on nearly straight, and only the other half is counted: `thick` is the whole. The self-test holds a flat layer against photons followed through one.
- Another cloud uses the same light by being an `IVolume` (`thick`, `coarse`, `place`), filling the `cells` of a `bagel.Volume` in a shader of its own and calling `spread`; `extras/plume/plumecells.slang` and `plumeview.slang` show how. What it sends down on the ground is gathered along `volumeWay`, most of them low, for a wall as high as a man is all under 15 degrees from five metres off; grains take that light too.
- What it lets through is one map seen from the sun, which all that asks for the sun's light reads. What it sends down on level ground is a second.
- The ground under it is level, at the one height `ground`. The box holds 16 jets. It is drawn at the picture's own size, after the anti-aliasing. Its cost has not been measured yet, and it has not been tried in a browser.

## Prints without the rest

Where a track is only to be seen, `bagel.marks` presses stamps into a world's ground, as many as wanted, sharp about the eye and coarser to 32 m.

```zig
// Each with its place, turn, length, width, depth and which stamp; stamps are square RGBA pictures, one after the other.
try app.extras().marks.draw(app, marks, stamps, 128, 1.45);
```

## What it costs

How finely follows from the quality level alone (`App.setQuality`), and the ground's mesh from the size of a pixel. Grains that are left out make the others wider, so a cloud hides as much at any level; clods stay as many. A change of level lays the ground anew.

| Level | Cells, ground around the eye, tracks kept | Fine grains | Board that ploughs, close | Storm |
| --- | --- | --- | --- | --- |
| `ultra` | 7.5 mm, 15 m, 61 m | 1.6 times | 28.7 ms (p95 97.8) | 27.0 ms (p95 30.5) |
| `native` | 1 cm, 20 m, 82 m | all | 16.4 ms (p95 21.0) | 14.8 ms (p95 17.7) |
| `balanced` | 1.25 cm, 26 m, 102 m | 0.75 | 13.6 ms (p95 17.3) | 12.4 ms (p95 15.5) |
| `high` | 1.25 cm, 26 m, 102 m | 0.6 | 11.1 ms (p95 14.0) | 10.0 ms (p95 13.2) |
| `fast` | 2 cm, 41 m, 164 m | 0.35 | 10.7 ms (p95 13.5) | 9.6 ms (p95 12.8) |

These are whole frames of the snow sample on an RTX 5060 at 2560x1440 with rays: the GPU's time on average, and the 95th percentile of the time between frames, over 300 frames in one run each (24 December 2026). About 710,000 grains are about in the first and 760,000 in the second at `native`, 800,000 at most. `ultra` also traces more light, which is most of what it adds, and its high percentile close by is unexplained. `balanced`, `high` and `fast` draw the scene itself at fewer pixels. `auto` has the cells of `native`.

At `native` the ground, the grains and the air take 7.1 ms of the first frame and 5.4 ms of the second. Drawing the grains is most of it, 3.9 and 2.0 ms, and grows with how much of the picture they cover. The air takes 1.7 to 2.0 ms at any level while grains are about, and the ground 0.4 to 0.6 ms.

## How it works

- **Ploughing** moves columns of ground: a cell under a solid gives way down to it, some of that packs down and the rest goes to the side the solid drives it to, in lumps of several sizes. What lies too steep slides to its neighbours, up to 4096 tiles at a time. Sumner, O'Brien and Hodgins, "Animating Sand, Mud, and Snow" (1999), work this way. Only tiles that something touches or that still slide run at all.
- **Nothing is lost**: what flies off is weighed, and a grain that comes down gives its weight back to the cells under it, whether the eye saw it land or not. Banks are therefore heaps of what fell there.
- **Flight**: each grain feels its weight and the drag of a ball in air (Schiller and Naumann, 1935). The air is stepped as in Stam's "Stable Fluids" (1999), and the push of the grains goes into it, so a jet of powder rolls up as it slows.
- **The draw** is compute alone: grains smaller than a pixel add up what they hide and send in it, and those that move fast are lines. Schütz, Kerbl and Wimmer, "Software Rasterization of 2 Billion Points in Real Time" (2022), is why there are no triangles. Larger ones are lumps with a face to the sun.
- **Light in the cloud**: each cell of the air knows how much lies between it and the sun. Light that has gone from grain to grain is a fit, not a simulation: white at the rim, grey inside.

## Limits

- Not on the web yet: `lay` returns `error.PackOnTheWeb` there. Grains are not barred from it, but have not been tried in a browser.
- It is a height field. It cannot overhang, and no slabs or blocks break off.
- Rays meet the ground as it was laid, without its tracks, so a trench throws no bounced light on other things.
- Tracks further from the eye than the coarse square reaches are forgotten (82 m across at `native`).
- Hanging dust is only kept near the eye. Further off a plume leaves a faint trail.
- One ground at a time, and solids are rounded boxes or balls, 64 at most.

The self-test (`--smoke`) of a game with loose ground drags a bar through ground that does not pack, and checks that nothing is lost, that the groove is still there after the eye has been 30 m away, and that it is gone when the ground is taken away and laid again.
