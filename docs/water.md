# Water

One system draws and moves all water: the sea to the horizon, waves that break on a shore, streams, and what falls. A game says where the water is and what drives it. Nothing about a particular beach or river is in the engine.

## Where things are

- **[src/render/live.zig](../src/render/live.zig)**: live water, a 64 m square that follows the eye in cells of 12.5 cm and moves by the shallow water equations, 120 steps a second. Waves in it steepen, break, run up and drain back, water parts round what stands in it, and rings run out from what falls in. Each cell also keeps the air beaten into it, the film the water leaves and how damp the ground still is. Water deeper than 2.5 m moves as if it were that deep, which keeps the steps stable at sea.
- **[src/render/sea.zig](../src/render/sea.zig)**: the sea beyond it, a sum of waves from the wind's spectrum, and the swell that runs in to every shore. The live water takes its waves from here at its sides, and runs back into it there.
- **[src/render/water.zig](../src/render/water.zig)**: streams, drawn along the lines a world's generator writes.
- **[src/render/falls.zig](../src/render/falls.zig)** and **[src/world/falling.zig](../src/world/falling.zig)**: strands that leave a lip, break into drops, strike rock and land, and sheets that run down it. Where a strand lands in live water it stirs it.
- **[src/render/cascade.zig](../src/render/cascade.zig)** runs the GPU river, sheet, plunge pool and spray for a horseshoe waterfall. Great Falls in the trailer is the example.
- **[src/audio/nature.zig](../src/audio/nature.zig)**: what all of it sounds like; see [audio.md](audio.md). The surf is heard as the drawn waves break, as both read their speed from [shore.zig](../src/audio/shore.zig).

## Using it

One call turns the ocean on in any world `drawWorld` has drawn, whether it had water before or not:

```zig
try app.setSea(.{}); // a mild sea at height 0: waves, breakers, foam, wet sand
try app.setSea(.{ .level = 2, .wind_speed = 13, .fetch = 420, .swell = 0.23, .period = 4.8, .tide = 0.7 });
try app.setSea(.{ .level = -1.2, .barrel = .{ .centre = .{ 0, 0 }, .radius = 1.7, .length = 7 } });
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

For a view inside a plunging wave, `barrel` places a prescribed sheet around its centre in world x and z. It curls in the direction of the wind. With the default wind direction the opening looks down −z. The GPU finds the curved surface along the view ray, varies the thickness along the curl and lights the foam at the lip. The surrounding sea still moves independently.

Below the still level the camera sees light attenuated by the water on the way down and on the way back. The sky is visible through a refracted cone at the surface. Set `app.environment.lens.droplets` from 0 to 1 for spray on the glass. The game controls the amount.

## How it works

- **The scheme** is second order in space and time (MUSCL-Hancock) with Harten, Lax and van Leer's flux and hydrostatic reconstruction (Audusse et al. 2004), so still water over any bed stays still. It keeps water and momentum across a jump, which is what a breaking wave is. Beside dry ground it falls back to first order.
- **Waves of different lengths** run at their own speeds in the sea, as they do in water that is deep for them: long ones ahead, short ones behind. The surface is smoothed at five sizes and each size is held back by as much as it is too fast ([livedeep.slang](../shaders/livedeep.slang), [livesmooth.slang](../shaders/livesmooth.slang)). The swell comes in as six wave trains that cross, so crests are short and uneven and sets come and go. Streams are shallow enough to do without.
- **Breaking** starts where the surface rises fast for its depth and stops later than it starts (after Kennedy et al. 2000). It beats air into the water.
- **The lip**: a height field cannot fold over, so while a crest throws, the face before it is drawn as a curve: out as a jet falls, then back under round the hollow (after Thuerey et al. 2007; [livelip.slang](../shaders/livelip.slang)). The throw runs along the crest. Each face keeps to its own crest and foot, and throws only the way it looks, so nothing folds where one wave runs over another.
- **Spray** is up to 16,384 clumps of drops on the GPU, thrown up in bursts where a lip lands and torn off the crest as it tumbles ([livespray.slang](../shaders/livespray.slang)). A clump that lands in water can seed bubbles on the next foam pass. They leave about as fast as the wave runs, a third of the way from upright to forward (as Erinin et al. 2023 measured), fly by gravity, drag and wind, and end where they fall back in. Each is drawn as the dozens of drops it holds ([spray.slang](../shaders/spray.slang)), lit as falling water is.
- **Foam** is a quarter of a million flecks on the GPU that are born where air is beaten in and drift with the water ([livefoam.slang](../shaders/livefoam.slang), after Ihmsen et al. 2012). While submerged they follow the bulk current. At the surface they spread with the roller. Two counters per texel separate submerged light scattering from the covering layer. They crowd into lines and lace by themselves and thin out as they die. A broad patch is drawn as a sheet with round holes of many sizes, which are few and small where the flecks lie thick and grow and run into one another as they thin out; a small one, or what is left of a sheet, as a raft of loose bubbles. Behind a breaking lip the water is white with air. And the water round it is milky. The net rides on the water by two paths that start afresh in turn, so the flow never draws it out. Beyond the live water a pattern stands in for them.
- **Light in the water** is followed along the refracted ray: the sun and sky fade on their way down to each depth and again on the way to the eye, and silt scatters the sun mostly forward, so a thin crest before the sun glows and deep water is dark. The bed is lit through the water over it, with the net of light that the ripples focus.
- **Its look**: the drawn ripples are sharp above and flat below, gather on the crests, leave slicks between, and turn to churned water where there is foam. Under a hand's depth a sheet is smooth. Two tiles hold heights for the longer ripples and analytic slopes for the short ones. The short waves spread across three directions per frequency. As a pixel covers more water the unresolved slope power widens the reflections, with different variances along and across the wind. A moving wave carries the ripples across the still shoreline.
- **The film** that a wave leaves on sand is a millimetre deep: straw and pebbles stand dry in it, it ends in a line that follows the ripples of the sand, and its small lumps break the sun up into glints.
- **Speed**: the live water is the first thing on the GPU in a frame, where its passes, which must wait for each other, do so beside other work. A step reads its cells once for each 8 by 8 of them ([livestep.slang](../shaders/livestep.slang)), not thirteen for every one.
- **How finely** follows from the quality level alone (`App.setQuality`; `live.Detail`): cells of 12.5 cm, and at `ultra` of 8.3 cm with finer foam and twice the drops. The time grows with the cube of the cells a side, as finer cells need shorter steps. On an RTX 5060 the live water takes 0.94 and 2.91 ms of a frame of the beach walk at 2560x1440 (24 December 2026).
- **Limits** The lip and barrel do not move the bulk water. The camera changes medium at the still level. Total internal reflection uses the colour of deep water. The light on the bed comes from ripple curvature. Posts are round and fixed, and other moving objects need explicit splash sources.

The self-test (`--smoke`) checks the depth at first wetting, wind-aligned slope variance, the maximum current displacement and spray landings. It checks that still water stays level; that rings travel at the square root of gravity times depth in a stream, and slower in deep sea when they are short; that spray flies where a swell breaks and stays near the sea; and that the sea can be turned on and off in a world that had none. On an M1 Pro at 1080p High, live water takes about 2.1 ms of the beach's frame. Median frames there: beach 11.1 ms, headland 16.4, waterfall 16.6 (`examples/places`, 22 December 2026).

## Horseshoe waterfall

A world with a large waterfall can use the plunge pool in place of the open sea and stream pass. Set the camera above the pool and inside the bend. The curved lip starts at `from` degrees, counted from +x towards +z, and goes round the other way by `sweep` degrees: 105 and 285 unless the game says otherwise, a horseshoe open towards −x. `foam` and `clear` are the colours light takes on in the falling water, where it is full of air and where it is not yet. The game supplies the rock and vegetation.

```zig
try app.setSea(.{
    .level = -38,
    .swell = 0,
    .cascade = .{ .centre = .{ -117, -48 }, .radius = 136, .crest = 16, .speed = 4.2 },
});
```

Distances are metres. The speed is the river's horizontal speed in metres per second. The nominal flight time is `sqrt(2 * (crest - level) / 9.81)`. The radius must exceed the distance the water travels in that time. Invalid settings return `error.InvalidCascade`.

- [cascadeflow](../shaders/cascadeflow.slang) advances a 1024-column strip. The rows hold 32 cells of shallow river, 128 samples in travel time, 64 cells downstream of impact, and a small wet lens map. River depth and speed travel with the falling core. Conservation of flux reduces its thickness as gravity accelerates it. The bed uses generated channels and shelves.
- [liquid.zig](../src/render/liquid.zig) places a band around the visible bend at the start of a shot. [cascadeflip](../shaders/cascadeflip.slang) moves 393,216 particles in arc length, downward distance and inward distance. It blends the grid velocity change (FLIP) with the interpolated velocity (PIC). Each particle transfers mass and momentum to eight neighbours. The 384 × 112 × 56 grid stores velocities weighted by mass. [cascademass](../shaders/cascademass.slang) compacts occupied cells into an indirect dispatch. [cascadepressure](../shaders/cascadepressure.slang) solves pressure in that list with atmospheric pressure at free surfaces. Particle impacts feed the plunge pool.
- [cascadefft](../shaders/cascadefft.slang) synthesizes elevation and vertical velocity from a directional spectrum in two 128-point inverse transforms. The moving core carries that field. Shorter gravity-capillary waves stretch with the jet.
- [cascadedrops](../shaders/cascadedrops.slang) tracks 65,536 secondary parcels. Half of them fall within some metres of the camera, only to be seen; the other half fall along the whole lip and count double in the air and the pool. Fine drops become mist. Larger ones can hit the lens, rebound, or entrain bubbles. [cascadeair](../shaders/cascadeair.slang) advects velocity and density on a 128 × 40 × 128 grid. Four layers lie below the pool. [cascadebounce](../shaders/cascadebounce.slang) hands the light that the spray throws on from cell to cell, once a frame, so that a deep bank glows from inside. [flowpress](../shaders/flowpress.slang) projects air and submerged flow separately. The spray descends beside the jet, then spreads over the pool. The sea's `wind_speed` and `wind_direction` carry it and heap it up on the far side. Where the wind blows away from the falling water, it tears fine spray off it that hides the foot. Bubbles rise through water and drain as wet foam.
- [cascadevolume](../shaders/cascadevolume.slang) draws the falling water as what it is, a deep body of water and air, not a surface: it marches through it at half the picture's size, through another of every four pixels each frame, and [cascadesettle](../shaders/cascadesettle.slang) puts the frames together at full size, each moved on by as far as the water fell. The liquid's cells fill the body where they are simulated and the strip's sheet fills it along the rest of the rim. The lip parts it into streams with thin water between them. Rounded lumps on lumps and torn strands ride down with the water, drawn out as it speeds up, and push the body out or hollow it. Each size is there as far off as a pixel can show it, from 3 m down to threads of a few centimetres close by. Whole, clear water near the lip mirrors the sky and the sun. The same body dims the sun and the open sky, so folds shade one another, and light thrown on many times takes the water's colour in the hollows and in the shade. It also tells the anti-aliasing how far the water fell since the last frame, so its picture history goes with it and `Lens.shutter` blurs it.
- With `.parcels` set, the falling water is real matter instead of a body shaped by lumps of noise. [cascadeparcel](../shaders/cascadeparcel.slang) lets that many parcels go over the lip, 32 million in the trailer, each with the speed that the lip's shelves of rock and the river's turbulence give it there and then. They fall by themselves; where faster ones run into slower ones they go on together, so that strands and lumps of all sizes form, merge and part, and what is left alone in the air is held back and hangs behind as a veil. [cascadeweave](../shaders/cascadeweave.slang) counts them into 3072 × 360 × 80 cells along the sheet, 6 cm wide where the eye is and wider the further off, and `cascadevolume` marches through those at the picture's full size, lit by the sun and by five looks at the open sky; there small lumps of noise, finer than the cells, ride down on the water's surface. After a cut the parcels fall their whole way within the first frame, which takes seconds rather than milliseconds. This needs about 3 GB on the graphics card and costs several times as much as the noise: it is for a great fall that fills the picture.
- `.bends` says how far the rim stands out beyond its radius at 64 even steps along it, in metres, so that the lip can follow a real one.
- [cascademist](../shaders/cascademist.slang) marches through the spray, whose billows fall with it, as far as the water it hides. The air's grid keeps how much spray stands towards the sun, for the falling water and the pool in its shadow too. [cascadegrid](../shaders/cascadegrid.slang) finds the river above the lip and where the water starts, [cascadeview](../shaders/cascadeview.slang) draws the pool and the river and lays the water and the spray over them, and [cascadespray](../shaders/cascadespray.slang) adds visible drops.
- The local solver approximates the curved band as a Cartesian grid. It uses a collocated pressure stencil with a fixed iteration count. Pressure work is sparse, while storage is dense. The model retains a guided core and a prescribed lip outside and behind the band. The pool is a height field. It does not support arbitrary mesh collision, underwater cameras or a free ocean surface. The volume passes use half width and height with the engine's normal temporal antialiasing.

In the built trailer directory, use `./trailer --bench --view 17 --size 2560x1440 --quality native --passes` for timing. Use `./trailer --film 1103 --sequence 64 --hold x --size 2560x1440 --quality native --frame falls.ppm` for the moving camera. Frame export includes readback and file I/O and should be timed separately.
