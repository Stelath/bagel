// The self-test's checks of textures that compute writes (src/render/volumetest.zig): cs_fill writes a volume, a grid and
// how many groups cs_read (built with READ) then runs, cs_add adds to the grid in place, and cs_read finds both as they
// were left: the volume filtered between its texels, the grid texel by texel.
import shared;

static const uint SIDE = 8;
uint3 texelOf(uint i) {
    return uint3(i % SIDE, i / SIDE % SIDE, i / SIDE / SIDE);
}

#ifdef READ
RWStructuredBuffer<Atomic<uint>> found; // threads that ran, that found the volume right, and the grid
Texture3D<float4> volume;
SamplerState volume_sampler; // linear, clamped to the edges
Texture3D<float> grid;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_read(uint3 id : SV_DispatchThreadID) {
    uint3 c = texelOf(id.x);
    found[0].add(1);
    // On the corner between eight texels; the last ones' is the edge.
    float3 mean = min(float3(c) + 0.5, float(SIDE - 1));
    float4 v = volume.SampleLevel(volume_sampler, float3(c + 1) / float(SIDE), 0);
    if (all(abs(v.xyz * float(SIDE) - mean) < 0.05) && v.w == 1) found[1].add(1);
    if (grid.Load(int4(int3(c), 0)) == float(id.x) + 0.5) found[2].add(1);
}
#else
[format("r32f")] RWTexture3D<float> grid;
[format("rgba16f")] WTexture3D<float4> volume;
RWStructuredBuffer<uint> groups; // from the fourth on, cs_read's

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_fill(uint3 id : SV_DispatchThreadID) {
    uint3 c = texelOf(id.x);
    grid[c] = float(id.x);
    volume.Store(c, float4(float3(c) / float(SIDE), 1));
    if (id.x < 6) groups[id.x] = id.x < 3 ? 0 : id.x == 3 ? SIDE * SIDE * SIDE / 64 : 1;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_add(uint3 id : SV_DispatchThreadID) {
    uint3 c = texelOf(id.x);
    grid[c] = grid[c] + 0.5;
}
#endif
