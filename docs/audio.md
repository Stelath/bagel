# Audio

The forest makes its own sound while you play. Nothing is recorded: every sound is noise or tones shaped as they are needed. The recipes and levels come from an 18-second listening study, and the world decides when and where each is heard.

## Where things are

- **[src/audio/mixer.zig](../src/audio/mixer.zig)**: the mixer. 48 kHz stereo float, 16 continuous beds of filtered noise and 256 voices for short sounds, one set of outdoor echoes, a limiter, volume and mute. It works in slices of 160 frames counted from the start, so the output is the same whatever size of block is asked for.
- **[src/platform/speaker.zig](../src/platform/speaker.zig)**: SDL's default playback device, which pulls from the mixer on a thread of SDL's own. Where none opens, it logs one line and the game plays on in silence.
- **[samples/forest/src/sound.zig](../samples/forest/src/sound.zig)**: the forest's sounds and what drives them.

A game with a `listen` function gets a mixer in `app.audio` before its `init`. `listen` is called once a frame after the camera has moved, and posts sounds with `play` and bed levels with `levels`, each stamped with the frame it is due. They cross to the audio thread through a queue of 1024. If it is full the sound is dropped and counted. Volume and mute do not go through the queue. The callback takes no lock, allocates nothing and reads no file.

Sounds end by themselves and the beds are fixed, so there are no handles, no stop command and no sample playback. Add them with the first sound that needs them.

## What drives each sound

| Sound | Driven by |
|---|---|
| Wind | The weather's wind speed and the same gust field that bends the plants, sheltered under crowns and in hollows, stronger on high ground |
| Leaves and grass | Crown cover on each side of the listener, grass underfoot, gusts |
| Brushing | Speed through grass and shrubs, on foot or flying low |
| Footsteps | Distance walked: 0.71 m a step, 1.25 m at a run. Grass, litter, gravel and rock by the ground maps. None in flight |
| Water | All the stream within 130 m, added as power so that a bend or a denser line is no louder. Riffles, brighter and with more splashes, where it falls more steeply |
| Birds | Six at a time in crowns 15 to 170 m away, five calls, by the hour of the day. Some answer each other |
| Owl, crickets | From dusk to dawn |

The brook in the gully under the flowering bank is too small for the world's stream lines. `brook` in sound.zig holds its course.

Decisions fall on ticks of the mixer's clock, a hundred a second and up to 60 ms ahead of it, so a slow frame is not heard. A jump across the world resets the stride and fades the rest.

## Without a device

`--smoke`, `--bench` and `--frame` never open a device. With `--sound`, `--frame out.ppm --sequence N` also writes `out.wav` through the same mixer, 800 frames of sound for each picture:

```sh
zig-out/bin/forest --frame bank.ppm --view 15 --sequence 1200 --size 64x36 --sound
```

## Not there yet

Hills and trunks do not muffle what is behind them, and distance does not dull it. Wading sounds like walking on gravel. The browser build is silent: it needs an AudioWorklet started by a click.
