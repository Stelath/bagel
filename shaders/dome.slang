import sky;
import lighting;

struct Dome : ISky {
    static float3 behind(float3 dir) { return skyRadiance(dir); }
};
