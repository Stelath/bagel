# Water

One system draws and moves all water: the sea to the horizon, waves that break on a shore, streams, and what falls. A game says where the water is and what drives it. Nothing about a particular beach or river is in the engine.

## Where things are

- **[src/render/live.zig](../src/render/live.zig)**: live water, a 64 m square that follows the eye in cells of 12.5 cm and moves by the shallow water equations, 120 steps a second. Waves in it steepen, break, run up and drain back, streams part round what stands in them, and rings run out from what falls in. Each cell also keeps its foam, the film the water leaves and how damp the ground still is. Water deeper than 2.5 m moves as if it were that deep, which keeps the steps stable at sea.
- **[src/render/sea.zig](../src/render/sea.zig)**: the sea beyond it, a sum of waves from the wind's spectrum, and the swell that runs in to every shore. The live water takes its waves from here at its sides, and runs back into it there.
- **[src/render/water.zig](../src/render/water.zig)**: streams, drawn along the lines a world's generator writes.
- **[src/render/falls.zig](../src/render/falls.zig)** and **[src/world/falling.zig](../src/world/falling.zig)**: strands that leave a lip, break into drops, strike rock and land, and sheets that run down it. Where a strand lands in live water it stirs it.
- **[src/audio/nature.zig](../src/audio/nature.zig)**: what all of it sounds like; see [audio.md](audio.md). The surf is heard as the drawn waves break, as both read their speed from [shore.zig](../src/audio/shore.zig).

## Using it

```zig
try app.drawWorld(.{
    // ...
    .sea = .{ .level = 0, .wind_speed = 13, .fetch = 420, .swell = 0.23, .period = 2.8, .tide = 0.7 },
});
app.setSea(calmer); // any time later
try app.drawFalls(&strands, &sheets);
```

`swell` is how high the waves stand that run in, two metres deep. How they break follows from the ground: a gentle slope makes them spill from far out, a step at the edge makes them stand up and fall over there. `tide` is how far the ground is damp above the still level. `medium` is the water's own colour: silt is scattering, about 0.2 a metre for a murky shore and 0.03 for a clear one.

`app.setEffects(.{ .live_water = false })` leaves only the waves that need no simulation.

## How it works

- **The scheme** is second order in space and time (MUSCL-Hancock) with Harten, Lax and van Leer's flux and hydrostatic reconstruction (Audusse et al. 2004), so still water over any bed stays still. It keeps water and momentum across a jump, which is what a breaking wave is. Beside dry ground it falls back to first order.
- **Foam** appears where the surface rises fast for its depth (after Kennedy et al. 2000), here and there along a crest, and drifts with the water.
- **Its look**: crests are drawn ahead of where they are, by a fifth of a second of the water's own speed, so a fast one leans over the trough before it. The drawn ripples are sharp above and flat below, gather on the crests, leave slicks between, and turn to churned water where there is foam. Up close the foam is a white sheet that round holes of three sizes open in, until only flecks are left.
- **Limits**: no overturning lip, so a plunging wave is drawn as a steep, leaning front; ripples shorter than about half a metre are drawn, not simulated, down to 3 cm; nothing solid but the ground stands in its way yet.

The self-test (`--smoke`) checks that still water stays level and that rings travel at the square root of gravity times depth. On an M1 Pro at 1080p High, live water takes about 0.9 ms of the beach's frame. Median frames there: beach 9.5 ms, headland 15.8, waterfall 16.5 (`examples/places`, 22 December 2026).
