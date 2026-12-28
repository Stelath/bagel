// The engine's own air, the part `air` when a game picks no other: the sky's haze with the weather's fog and mist
// (sky.slang), and the sun's shafts through them (mist.slang).
import shared;
import sky;
import shadow;
import lighting;

struct Haze : IAir {
    /// The sun is followed along the near part of the sightline. Beyond the cascades the air has the mean light.
    static float4 between(float3 world, float2 uv) {
#if defined(WEATHER) && !defined(MEAN_CLOUDS)
        if (sky.fog_shadow_range > 0 && shadow.count > 0) {
            float3 ray = world - sky.eye.xyz;
            float dist = max(length(ray), 1e-4);
            float reach = min(dist, sky.fog_shadow_range);
            float3 dir = ray / dist;
            float occluded;
            float3 around = 0;
            if (gi.on != 0) {
                float2 scale = min(gi.scene * 0.5, float2(1024,640));
                float2 at = uv * ceil(scale) - 0.5;
                float2 f = frac(at);
                float4 sum = 0;
                float weight = 0;
                [unroll] for (int i = 0; i < 4; ++i) {
                    int2 o = int2(i & 1, i >> 1);
                    int2 texel = clamp(int2(floor(at)) + o, int2(0), int2(ceil(scale))-1);
                    float4 t = gi_light.Load(int3(texel + int2(0,GI_SIZE.y),0));
                    float diff = (reach-t.y)/(0.12*reach+0.05);
                    float w = (o.x==0 ? 1-f.x : f.x)*(o.y==0 ? 1-f.y : f.y)/(1+diff*diff);
                    sum += w*float4(t.x, unpackShare(t.zw));
                    weight += w;
                }
                sum /= max(weight,1e-6);
                occluded = sum.x;
                around = sum.yzw;
            } else {
                float jitter = gradientNoise(floor(uv*shadow.screen) + 5.588238 * float(shadow.frame & 63));
                occluded = shadowedAir(dir,reach,jitter,shadow.frame==0 ? 12 : 4);
            }
            float shade = occluded * reach / dist;
            return hazeUpTo(world, uv, shade, gi.on != 0 && gi.probe_origin.w != 0 ? around : 1 - 0.45 * shade);
        }
#endif
        return hazeUpTo(world, uv);
    }

    override static float4 quick(float3 world, float2 uv) { return hazeUpTo(world, uv); }
};
