// Depth of field's first and last passes (src/render/lens.zig): the scene at half its size with how far each point
// blurs, and the scene with the blur laid over it.
import shared;

ConstantBuffer<Lens> lens;
// coc reads the first two, over all four.
Texture2D<float4> scene;
Texture2D<float> depth;
Texture2D<float4> half_scene; // coc's: light, and the radius of its disc
Texture2D<float4> gathered; // shaders/blurgather.slang's

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// The radius of the disc a point at reversed `depth` blurs to, in half-size pixels, negative beyond the sharp distance.
float discOf(float depth) {
    return clamp(lens.blur * (depth - lens.sharp), -lens.blur_most, lens.blur_most);
}

int2 clampTo(int2 p) {
    int2 size;
    scene.GetDimensions(size.x, size.y);
    return clamp(p, int2(0), size - 1);
}

/// Half the scene's size: the light of the nearest of four pixels and those about as near, and its disc's radius.
[shader("fragment")]
float4 fs_coc(float4 position : SV_Position) : SV_Target {
    int2 corner = int2(position.xy) * 2;
    float radius[4];
    float nearest = -1e6;
    int k;
    for (k = 0; k < 4; k++) {
        radius[k] = discOf(depth.Load(int3(clampTo(corner + int2(k & 1, k >> 1)), 0)));
        nearest = max(nearest, radius[k]);
    }
    float4 sum = 0;
    for (k = 0; k < 4; k++) {
        float3 c = scene.Load(int3(clampTo(corner + int2(k & 1, k >> 1)), 0)).rgb;
        sum += float4(any(isnan(c)) ? 0 : max(c, 0), 1) * saturate(1 - (nearest - radius[k]));
    }
    return float4(sum.rgb / sum.a, nearest);
}

/// The scene under the blur, from the half-size pixels around whose own is most like this one's.
[shader("fragment")]
float4 fs_over(float4 position : SV_Position) : SV_Target {
    int3 at = int3(int2(position.xy), 0);
    float4 sharp = scene.Load(at);
    float own = discOf(depth.Load(at));
    float2 p = position.xy / 2 - 0.5;
    float2 f = p - floor(p);
    int2 size;
    gathered.GetDimensions(size.x, size.y);
    float4 sum = 0;
    float weights = 0;
    for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        int3 q = int3(clamp(int2(floor(p)) + o, int2(0), size - 1), 0);
        float w = (o.x == 0 ? 1 - f.x : f.x) * (o.y == 0 ? 1 - f.y : f.y) / (1 + abs(half_scene.Load(q).a - own));
        sum += gathered.Load(q) * w;
        weights += w;
    }
    sum /= max(weights, 1e-6);
    float3 c = sharp.rgb * saturate(1 - sum.a) + sum.rgb;
    // Blurred edges reach past the depth the anti-aliasing follows them by, so it takes mostly this frame's there while the
    // camera moves (shaders/taa.slang): under a wide blur, or one that something nearer lays over this. A narrow one still
    // shows its samples. Alphas not over 0 name moving objects.
    float laid = sum.a - smoothstep(0.25, 1, abs(own)); // shaders/blurgather.slang's `blurred`
    float share = max(smoothstep(1, 2.5, abs(own)), saturate(4 * laid - 0.4)) * lens.blur_follow;
    return float4(c, sharp.a > 0 && share > 0 ? 2 + share : sharp.a);
}
