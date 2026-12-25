# Water

One system draws and moves all water: the sea to the horizon, waves that break on a shore, streams, and what falls. A game says where the water is and what drives it. Nothing about a particular beach or river is in the engine.

## Where things are

- **[src/render/live.zig](../src/render/live.zig)**: live water, a 64 m square that follows the eye in cells of 12.5 cm and moves by the shallow water equations, 120 steps a second. Waves in it steepen, break, run up and drain back, water parts round what stands in it, and rings run out from what falls in. Each cell also keeps the air beaten into it, the film the water leaves and how damp the ground still is. Water deeper than 2.5 m moves as if it were that deep, which keeps the steps stable at sea.
- **[src/render/sea.zig](../src/render/sea.zig)**: the sea beyond it, a sum of waves from the wind's spectrum, and the swell that runs in to every shore. The live water takes its waves from here at its sides, and runs back into it there.
- **[src/render/water.zig](../src/render/water.zig)**: streams, drawn along the lines a world's generator writes.
- **[src/render/falls.zig](../src/render/falls.zig)** and **[src/world/falling.zig](../src/world/falling.zig)**: strands that leave a lip, break into drops, strike rock and land, and sheets that run down it. Where a strand lands in live water it stirs it.
- **[src/audio/nature.zig](../src/audio/nature.zig)**: what all of it sounds like; see [audio.md](audio.md). The surf is heard as the drawn waves break, as both read their speed from [shore.zig](../src/audio/shore.zig).

## Using it

One call turns the ocean on in any world `drawWorld` has drawn, whether it had water before or not:

```zig
try app.setSea(.{}); // a mild sea at height 0: waves, breakers, foam, wet sand
try app.setSea(.{ .level = 2, .wind_speed = 13, .fetch = 420, .swell = 0.23, .period = 4.8, .tide = 0.7 });
try app.setSea(null); // off again; streams and falls stay
```

It takes effect from the next frame. Off, or out of sight, the ocean's passes do not run. The first call, and each one with another `level`, works out how waves reach every shore: do that while loading. Everything else may change at any time.

```zig
try app.setPosts(&.{.{ .at = .{ x, z }, .radius = 0.2 }}); // waves pile up before it, part and leave a wake
try app.drawFalls(&strands, &sheets);
```

`setPosts` says what stands in the water, up to 32 round posts; the game draws them itself.

`swell` is how high the waves stand that run in, two metres deep. How they break follows from the ground: a gentle slope makes them spill from far out, a step at the edge makes them stand up and fall over there. Under 8 cm of `swell` nothing breaks, and the foam and the spray cost nothing. `tide` is how far the ground is damp above the still level. `medium` is the water's own colour: `absorption` is what it takes from each colour a metre, `scattering` what its silt sends back, about 0.2 a metre for a murky shore and 0.03 for a clear one.

`app.setEffects(.{ .live_water = false })` leaves only the waves that need no simulation.

## How it works

- **The scheme** is second order in space and time (MUSCL-Hancock) with Harten, Lax and van Leer's flux and hydrostatic reconstruction (Audusse et al. 2004), so still water over any bed stays still. It keeps water and momentum across a jump, which is what a breaking wave is. Beside dry ground it falls back to first order.
- **Waves of different lengths** run at their own speeds in the sea, as they do in water that is deep for them: long ones ahead, short ones behind. The surface is smoothed at five sizes and each size is held back by as much as it is too fast ([livedeep.slang](../shaders/livedeep.slang), [livesmooth.slang](../shaders/livesmooth.slang)). The swell comes in as six wave trains that cross, so crests are short and uneven and sets come and go. Streams are shallow enough to do without.
- **Breaking** starts where the surface rises fast for its depth and stops later than it starts (after Kennedy et al. 2000). It beats air into the water.
- **The lip**: a height field cannot fold over, so while a crest throws, the face before it is drawn as a curve: out as a jet falls, then back under round the hollow (after Thuerey et al. 2007; [livelip.slang](../shaders/livelip.slang)). The throw runs along the crest. Each face keeps to its own crest and foot, and throws only the way it looks, so nothing folds where one wave runs over another.
- **Spray** is up to 16,384 clumps of drops on the GPU, thrown up in bursts where a lip lands and torn off the crest as it tumbles ([livespray.slang](../shaders/livespray.slang)). They leave about as fast as the wave runs, a third of the way from upright to forward (as Erinin et al. 2023 measured), fly by gravity, drag and wind, and end where they fall back in. Each is drawn as the dozens of drops it holds ([spray.slang](../shaders/spray.slang)), lit as falling water is.
- **Foam** is a quarter of a million flecks on the GPU that are born where air is beaten in and drift with the water ([livefoam.slang](../shaders/livefoam.slang), after Ihmsen et al. 2012). They crowd into lines and lace by themselves and thin out as they die. A broad patch is drawn as a sheet with round holes of many sizes, which are few and small where the flecks lie thick and grow and run into one another as they thin out; a small one, or what is left of a sheet, as a raft of loose bubbles. Behind a breaking lip the water is white with air. And the water round it is milky. The net rides on the water by two paths that start afresh in turn, so the flow never draws it out. Beyond the live water a pattern stands in for them.
- **Light in the water** is followed along the refracted ray: the sun and sky fade on their way down to each depth and again on the way to the eye, and silt scatters the sun mostly forward, so a thin crest before the sun glows and deep water is dark. The bed is lit through the water over it, with the net of light that the ripples focus.
- **Its look**: the drawn ripples are sharp above and flat below, gather on the crests, leave slicks between, and turn to churned water where there is foam. Under a hand's depth a sheet is smooth. All but the longest of the wind's waves are drawn into two tiles once a frame, and far off, where each is thinner than a pixel, they are drawn as the groups they run in.
- **The film** that a wave leaves on sand is a millimetre deep: straw and pebbles stand dry in it, it ends in a line that follows the ripples of the sand, and its small lumps break the sun up into glints.
- **Speed**: the live water is the first thing on the GPU in a frame, where its passes, which must wait for each other, do so beside other work. A step reads its cells once for each 8 by 8 of them ([livestep.slang](../shaders/livestep.slang)), not thirteen for every one.
- **How finely** follows from the quality level alone (`App.setQuality`; `live.Detail`): cells of 12.5 cm, and at `ultra` of 8.3 cm with finer foam and twice the drops. The time grows with the cube of the cells a side, as finer cells need shorter steps. On an RTX 5060 the live water takes 0.94 and 2.91 ms of a frame of the beach walk at 2560x1440 (24 December 2026).
- **Limits**: the lip is a shape and moves no water; ripples shorter than about half a metre are drawn, not simulated; posts are round and stand still; spray comes from breakers alone, not from what a wave strikes, and leaves no foam where it lands.

The self-test (`--smoke`) checks that still water stays level; that rings travel at the square root of gravity times depth in a stream, and slower in deep sea when they are short; that spray flies where a swell breaks and stays near the sea; and that the sea can be turned on and off in a world that had none. On an M1 Pro at 1080p High, live water takes about 2.1 ms of the beach's frame. Median frames there: beach 11.1 ms, headland 16.4, waterfall 16.6 (`examples/places`, 22 December 2026).
