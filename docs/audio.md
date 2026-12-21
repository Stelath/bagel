# Audio for Bagel

**Status** — proposed engine design and an offline listening study. The forest executable is silent. The preview uses original synthesized sounds. No recorded audio from the reference was used.

## What we want to hear

In the 19-second reference excerpt I hear close brushing and short impacts over broad, moving air, then intermittent calls from farther away. Around 14–15 seconds the mix changes to prominent, textured running water. The recording does not establish how the sounds were produced. The useful lesson is to give each sound a cause, a location and its own timescale.

The 18-second Bagel preview demonstrates four separately mixed stereo stems. It follows a scripted timeline. In play the same decisions should come from the world.

| Preview | Audible event | Live trigger |
| --- | --- | --- |
| 0–6 s | Tall grass, planted steps, bird phrases and gusts | Speed along the slope, cover weight, open sky and wind |
| 6–9 s | Softer wind, leaf-litter crunch and canopy calls | Crown cover and the ground material under the listener |
| 9–12 s | A brush through nearby hazel, no footfalls | Relative motion through shrub bounds and gust strength |
| 12–18 s | Gravel, a distinct current and small splashes | Distance to the stream polyline, local fall and water depth |

## Boundary between library and game

- **Engine in `src/audio`** — a deterministic stereo mixer, a sample clock, listener and emitter transforms, looping clips, procedural source callbacks, gain ramps, attenuation, panning, buses, voice limits and output metering. Use metres and the same right-handed coordinate system as the renderer. No terrain, birds or forest data in the mixer.
- **Output in `src/platform`** — one desktop playback stream via the existing SDL3 dependency. Request stereo float PCM at 48 kHz. Let SDL convert to the device format. Start playback only after mixer state is ready. Close the stream before freeing callback data. If opening fails, log once and keep the game usable. See [SDL playback streams](https://wiki.libsdl.org/SDL3/SDL_OpenAudioDeviceStream) and [stream callbacks](https://wiki.libsdl.org/SDL3/SDL_SetAudioStreamGetCallback).
- **Forest in `samples/forest`** — scene-owned emitters, sounds, habitat choices, local weather, footstep scheduling and level presets. Feed the listener after camera movement in [camera.zig](../samples/forest/src/camera.zig). Sample the existing terrain, cover maps and stream lines on the simulation thread. The audio thread never dereferences a streamed region or waits for the GPU.
- **Offline capture** — call the same mixer directly with no device. At 60 Hz advance 800 sample frames per simulation frame, exactly once even with 16 subpixel samples. For other rates use an integer sample accumulator. Write WAV next to the sequence, then mux after capture. The preview script is a sound-design reference, with no Python dependency for Bagel.
- **Web later** — retain the mixer and use a gesture-activated [AudioWorklet](https://developer.mozilla.org/en-US/docs/Web/API/AudioWorklet) output if needed. Prioritize native playback first.

## First implementation

1. **Mixer and playback.** Start with a listener, mono one-shots, stereo ambience, per-voice gain and stop, plus a master mute. Use generation-checked handles like the editable instance API. Mix in bounded blocks and preallocate voices and scratch buffers. Start with 32 audible voices and measure. Copy timestamped commands through a bounded single-producer queue. Coalesce transform updates and count drops. Keep stop and mute reliable under overload. Do no allocation, logging, locking, asset decoding or file I/O from the mix callback. Ramp transitions over 10–50 ms and leave headroom for overlapping peaks.
2. **One playable route.** Ship the meadow-to-river walk first. Schedule steps by accumulated horizontal travel corrected for slope, about 0.71 m per step at walking speed. Blend heel, debris and release using the local material weights. Alternate sides subtly. Reset stride on a teleport. Silence footsteps while flying, stopped or paused. Keep wind and birds running while the camera is stationary.
3. **Weather, wildlife and water.** Layer filtered noise at different scales for distant air and nearby leaves. Use the same wind speed, heading and simulation time as vegetation, with shelter from the crown map. Place a few persistent bird voices on suitable tree stands. Seed per patch and vary spacing and replies. For believable species use a small set of clean, licensed recordings alongside synthesis. For the stream project onto the nearest segments, crossfade between adjacent spans and blend a broad current with localized riffles at steep drops. Use distance to the wet edge, rather than centreline distance alone. Keep one continuous bed per reach so a dense polyline cannot multiply loudness.
4. **Spatial polish.** Start with equal-power azimuth panning, a clamped near radius and distance rolloff. Add smoothed terrain occlusion, air absorption and short outdoor reflections after testing the dry mix. Use the CPU heightfield and canopy cover at low frequency. Avoid feeding temporally noisy pixel data into gain. Treat camera cuts as teleports, with a crossfade and no artificial velocity spike.
5. **Content and performance.** Keep the generated layer recipes and sound choices in the sample. Decode small WAVs at load. Add streaming for long sources only when needed. Keep downloaded recordings and source licenses with local assets. On low settings reduce distant emitters and reflection taps first, preserving step timing and nearby stream continuity.

## Acceptance checks

- A headless impulse and pan test verifies orientation, gain ramps, finite output, voice reuse and shutdown. Compare identical seeded captures across block sizes and 15, 30, 60 and 120 render FPS.
- An 18-second 48 kHz test must contain 864,000 stereo frames. Compare a regular and supersampled render for identical timing. No repeated steps during GPU stalls.
- Walk, stop, sprint, switch to flight, cross the bank and turn 180 degrees. Listen for reversed panning, abrupt shoreline jumps, repetitive loops and clicks. Confirm neighboring emitters survive tile changes without restarting.
- Run the full-detail forest for ten minutes with profiling enabled. Record active voices, peak output, callback p95/p99, underruns and dropped commands. Exercise mute, device disconnection, missing sounds, window focus and teardown. Repeat with no audio device.
