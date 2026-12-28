// The engine's own sky, the part `sky` when a game picks no other: the air over flat land with the weather's clouds, as
// sky.slang has them.
import sky;
import lighting;

struct Dome : ISky {
    static float3 behind(float3 dir) { return skyRadiance(dir); }
};
