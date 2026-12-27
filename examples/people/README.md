# People

Shows somebody made from a few numbers (see [docs/people.md](../../docs/people.md)), alive or turning slowly, by day and in a room. The model the shapes come from has to be fetched first; that page says from where.

| | |
| --- | --- |
| `zig build run -Dmodel=FOLDER` | Shows `looks/first.zig`. `FOLDER` holds the model's files, as an absolute path. |
| `-Dlook=NAME` | Shows `looks/NAME.zig`. |
| `-Dtexels=2048` | Coarser textures of the face, made sooner; 4096 by default. |

Keys 1 to 5 look from the front, the side, behind and close up by day, 6 and 7 in the room, 8 against the sun, and 9 shows all of them: most to see with `-Dlook=cyclist`, who is dressed and posed. The arrows go round and nearer, Q and E move the sun, and space stops the turning. For pictures without a window: `zig-out/bin/people --frame someone.ppm --view 0,1,2,3,4,5,6,7,8,9,10`; 9 and 10 look from two and from six metres. 14 to 17 are what `-Dlook=surfer`, made without a head, sees of himself: his arms ahead and his feet, in the sun and then before a soft box.

Portraits have four digits, `1LPF`. `L` is the light: 0 a studio with one wide window, 1 the sun, 2 a soft box before a grey wall. `P` is what they do: 0 nothing, 1 blink, 2 smile, 3 all of it by themselves, 4 turning from front to side, both for films with `--sequence 300`. `F` is the framing: 0 from the front, 1 turned, 2 from the side, 3 an eye, 4 the ear and hairline, 5 all of them. So `--view 1020` is a smile in the studio. `-Dlook=second` is a woman with long hair.

To invent somebody else, copy the file in `looks/`, change its seed and numbers, and run again.
