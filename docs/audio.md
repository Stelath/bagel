# Audio

The samples make their own sound while you play. Nothing is recorded: every sound is noise or tones shaped as they are needed. The game says what lies around the listener, and the engine decides what is heard, when, and from where.

## Where things are

- **[src/audio/nature.zig](../src/audio/nature.zig)**: the open air, as `bagel.nature`: wind, plants, streams, falls, surf, rain, thunder, birds, insects, frogs and footsteps.
- **[src/audio/air.zig](../src/audio/air.zig)**: what air, hills and two ears do to sound, and the octaves that everything continuous is added up in.
- **[src/audio/shore.zig](../src/audio/shore.zig)**: where waves break on a shore, how hard and when. **[birds.zig](../src/audio/birds.zig)**: the calls, who sings from where and at what hour.
- **[src/audio/mixer.zig](../src/audio/mixer.zig)**: the mixer. 48 kHz stereo float, 18 continuous beds of filtered noise and 256 voices for short sounds, one set of outdoor echoes, a limiter, volume and mute. It works in slices of 160 frames counted from the start, so the output is the same whatever size of block is asked for.
- **[src/platform/speaker.zig](../src/platform/speaker.zig)**: SDL's default playback device, which pulls from the mixer on a thread of SDL's own. Where none opens, it logs one line and the game plays on in silence.
- **[examples/forest/src/sound.zig](../examples/forest/src/sound.zig)** and **[examples/places/src/sound.zig](../examples/places/src/sound.zig)**: what those worlds hold to be heard.

## Using it

A game with a `listen` function gets a mixer in `app.audio` before its `init`. `listen` is called once a frame after the camera has moved:

```zig
// once, with the allocator that outlives it
air = try .init(allocator, app.audio.?, .{
    .ground = world.ground,
    .maps = .{ .side = side, .spacing = spacing, .grass = meadow, .cover = crowns, .crowns = heights, .sand = sand },
    .runs = (try bagel.nature.streams(allocator, world.stream)).items,
    .falls = &.{.{ .foot = .{ 10, 0, 4 }, .height = 9, .flow = 0.5 }},
    .shore = try bagel.nature.shore.shores(allocator, world.ground, sea_level, 4),
});
// each frame
air.sea = .{ .level = sea_level, .swell = 0.22, .period = 4.6 };
air.update(app.audio.?, app.camera.position, app.camera.target, app.conditions(), walking, dt);
```

Anything left out is silent and costs nothing. `air.rain` is millimetres an hour, and `air.thunder(mixer, at)` a flash that strikes now; both are off until a game sets them.

Sounds of a game's own go to the mixer with `play`, each stamped with the frame it is due. Bed levels go with `levels`, but `Nature` has all the beds. They cross to the audio thread through a queue of 1024. If it is full the sound is dropped and counted. The callback takes no lock, allocates nothing and reads no file. Sounds end by themselves, so there are no handles, no stop command and no sample playback.

## What drives each sound

| Sound | Driven by |
|---|---|
| Wind | The weather's wind speed and the same gust field that bends the plants, sheltered under crowns and in hollows, stronger on high ground. In the open it also tears at the ears themselves, more at the one that faces it |
| Leaves, needles and grass | Crown cover on each side of the listener, grass underfoot, gusts. Needles sigh at a pitch that rises with the wind |
| Brushing | Speed through grass and shrubs, on foot or flying low |
| Footsteps | Distance walked: 0.71 m a step, 1.25 m at a run. Grass, litter, gravel, rock and sand by the ground maps, sand wet as high as the last wave ran, and splashes in a stream or the sea. None in flight |
| Streams | Every stretch within 130 m, added as power. Riffles, brighter and with more splashes, where it falls more steeply |
| Falls | Each strand's flow and height, and how much of it lands in a pool. Near by, its drops one by one, and drips |
| Surf | Each stretch of shore within 350 m: a wave as it falls over and runs in as a bore, the wash up the sand, the hiss of its way back |
| Rain, thunder | `rain`, on leaves, ground and water. Leaves go on dripping. Thunder comes when it has had time to, and rolls or cracks by how far off it is |
| Birds | Six at a time out of `calls`: in crowns, over open grass, over the sea or on the shore, by the hour of the day. Some answer each other; none sing in a downpour |
| Crickets, cicadas, frogs, bees | Crickets in grass from dusk to dawn, and frogs by `pools`. Cicadas, if there are any, in broad-leaved crowns in the heat. Bees among `flowers` by day |

The brook in the gully under the forest's flowering bank is too small for the world's stream lines. `brook` in its sound.zig holds its course.

Decisions fall on ticks of the mixer's clock, a hundred a second and up to 60 ms ahead of it, so a slow frame is not heard. A jump across the world resets the stride and fades the rest.

## How it works

Everything that never stops is a power in each of nine octaves, for the left ear, for the right, and for what is the same in both. Sources add up, so any number costs the same 18 beds, two an octave, and a source as wide as a shore sounds as wide. On the way each octave loses what the air takes (ISO 9613-1, at 20 °C and 70 % humidity) and what the ground in between holds back (Maekawa's curve for the detour over it). Short sounds lose the same at their own pitch.

A wave is heard when it is seen because `shore.swellAt` is the formula the sea is drawn with (`swellAt` in [seawaves.slang](../shaders/seawaves.slang)). Change them together, and give both the same clock, `environment.seconds`, and the same `swell` and `period`.

Bubbles ring at 3.26 m/s over their radius and die away as van den Doel (2005) has it. Shapes of spectra come from published measurements, named beside each recipe in nature.zig, and were then set against field recordings: octave by octave, how the level swells and dips over a second, how far single splashes stand out, and how alike the two ears are. On that footing falls and streams come within some 3 dB in most octaves from 125 Hz up. Birds, frogs, cicadas and thunder were set by eye on a spectrogram only.

## Without a device

`--smoke`, `--bench` and `--frame` never open a device. With `--sound`, `--frame out.ppm --sequence N` also writes `out.wav` through the same mixer, 800 frames of sound for each picture:

```sh
zig-out/bin/forest --frame bank.ppm --view 15 --sequence 1200 --size 64x36 --sound
```

The keys work there too: `--hold r --stop 1200` in examples/places is twenty seconds of rain coming on.

## Not there yet

Tree trunks and buildings muffle nothing, and a cliff does not echo by its shape. Rain and thunder have nothing on screen. Wind has no pitch of its own round rocks or wires. The browser build is silent: it needs an AudioWorklet started by a click.
