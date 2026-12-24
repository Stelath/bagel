# Classroom

A school room on a late afternoon, lit by its windows and nothing else, after a path-traced picture. White walls, thin desks and chairs, a dark hall behind a sliding door: the opposite of the house in `../backyard`, to see that indoor light holds in more than one room.

```sh
cd examples/classroom && zig build run -Doptimize=ReleaseFast "-Dassets=$HOME/3D Assets"
```

W A S D walk, Shift runs, and the right mouse button looks around. F plays a fixed walk of 40 seconds through the room and out into the hall, and again hands the camera back where it is; `-- --walk 23.5` starts there. `--view 0,300 --frame out.ppm` writes frames of the walk, 30 to its second; view 0 is the path-traced picture's.

Without `-Dassets` the room is a few plain boxes.

## The model

Nothing of the room is in this repository. It is 'Japanese Classroom' by [NovaZeeke](http://www.blendswap.com/blends/view/75940), CC BY 3.0, as [Benedikt Bitterli](https://benedikt-bitterli.me/resources/) prepared it for renderers. Download the scene's Tungsten form there, unpack it, and make the model with Python and Pillow:

```sh
python3 tools/import.py <scene>/scene.json "$HOME/3D Assets/converted/rooms/classroom.glb" door=Mesh019
```

The importer thickens loose sheets by two millimetres, leaves out the glass, and keeps no surface lighter than 0.9. It reads the other scenes of that page as well.
