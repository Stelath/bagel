// Lays the grains that shaders/graindraw.slang summed over the picture.
import shared;
import grain;

ConstantBuffer<Flight> flight;
StructuredBuffer<uint> sums;
StructuredBuffer<uint> reached;
Texture2D<float4> picture;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    uint2 p = uint2(position.xy);
    float4 c = picture.Load(int3(p, 0));
    uint2 t = p / GRAIN_TILE;
    if (reached[t.y * flight.tiles.x + t.x] != flight.stamp) return c;
    uint i = sumAt(p, flight.tiles);
    float thick = float(sums[i]) / THICK_UNIT;
    if (thick <= 0) return c;
    float3 light = float3(sums[i + 1], sums[i + 2], sums[i + 3]) / (LIGHT_UNIT * thick);
    return float4(lerp(light, c.rgb, exp(-thick)), c.a);
}
