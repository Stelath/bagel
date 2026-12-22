// The largest disc nearer than the sharp distance in each tile of the half-size scene, for shaders/blurgather.slang.
import shared;

ConstantBuffer<Lens> lens;
Texture2D<float4> half_scene;
RWStructuredBuffer<float> tiles;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    int2 size;
    half_scene.GetDimensions(size.x, size.y);
    int side = int(ceil(lens.blur_most));
    int2 count = (size + side - 1) / side;
    int2 from = int2(int(id.x) % count.x, int(id.x) / count.x) * side;
    if (from.y >= size.y) return;
    int2 to = min(from + side, size);
    float most = 0;
    for (int y = from.y; y < to.y; y++)
        for (int x = from.x; x < to.x; x++) most = max(most, half_scene.Load(int3(x, y, 0)).a);
    tiles[id.x] = most;
}
