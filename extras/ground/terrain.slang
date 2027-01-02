import shared;
import heightfield;
import lighting;
import shading;
import shadow;
import sky;

static const uint MAX_LAYERS = 8;
static const uint BLEND_LAYERS = 3;

struct Ground {
    float4 mean[MAX_LAYERS];
    float4 tiling[MAX_LAYERS];
    uint layers;
    uint contact;
    uint excludes_grass;
    uint mixed;
    float4 marks[2];
    uint varied;
    uint _pad0;
    uint _pad1;
    uint _pad2;
};

ConstantBuffer<View> view;
ConstantBuffer<Terrain> terrain;
StructuredBuffer<Patch> patches;
[format("r16ui")] Texture2D<uint> heights;
ConstantBuffer<Ground> ground;
Texture2DArray<float4> ground_weights;
Texture2DArray<float4> ground_color;
Texture2DArray<float4> ground_normal;
Texture2DArray<float4> ground_roughness;
SamplerState ground_sampler;
Texture2DArray<float4> marks;
Texture2D<float4> contact;

static const float SECOND_REPEAT = 4.37;
static const float2 SECOND_TURN = float2(0.825336, 0.564642);
static const float FADE_FROM = 128;
static const float FADE_TO = 24;
/// Mishkinis 2013, "Advanced Terrain Texture Splatting".
static const float BLEND_DEPTH = 0.2;
static const float PROJECTION_SHARPNESS = 6;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint n = terrain.grid + 1;
    VsOut o;
    o.world = patchVertex(heights, terrain, patches[iid], float2(float(vid % n), float(vid / n)), view.eye.xyz);
    o.position = projectRelative(view, o.world - view.eye.xyz);
    return o;
}

float fade(float pixels) {
    float t = saturate((log2(FADE_FROM) - log2(pixels)) / (log2(FADE_FROM) - log2(FADE_TO)));
    return t * t * (3 - 2 * t);
}

float3 mapNormal(float2 xy, float3 normal, float3 u) {
    float3 t = normalize(u - normal * dot(u, normal));
    return t * xy.x + cross(normal, t) * xy.y + normal * sqrt(saturate(1 - dot(xy, xy)));
}

struct Projection {
    float3 u;
    float3 up;
    float weight;
};

Projection axisProjection(uint axis, float3 normal, float weight) {
    Projection p;
    p.weight = weight;
    float s = normal[axis] < 0 ? -1.0 : 1.0;
    p.u = axis == 0 ? float3(0, 0, -s) : (axis == 1 ? float3(1, 0, 0) : float3(s, 0, 0));
    p.up = axis == 1 ? float3(0, 0, -1) : float3(0, 1, 0);
    return p;
}

float2 reliefUv(uint layer, float2 uv, float2 dx, float2 dy, float2 travel) {
    float2 start = uv + travel * (1 - ground.mean[layer].a);
    float lastGap = 1 - ground_color.SampleGrad(ground_sampler, float3(start, layer), dx, dy).a;
    [loop] for (int i = 1; i <= 12; ++i) {
        float t = float(i) / 12;
        float2 pos = start - travel * t;
        float gap = (1 - t) - ground_color.SampleGrad(ground_sampler, float3(pos, layer), dx, dy).a;
        if (gap <= 0) {
            float mid = t - 0.5/12;
            float midGap = (1-mid)-ground_color.SampleGrad(ground_sampler,float3(start-travel*mid,layer),dx,dy).a;
            if (midGap <= 0) {
                pos = start - travel * mid;
                gap = midGap;
            } else lastGap = midGap;
            return pos + travel * (saturate(-gap / max(lastGap-gap,1e-5)) / 24);
        }
        lastGap = gap;
    }
    return uv;
}

struct Shifts {
    float2 a;
    float2 b;
    float w;
};

/// Quilez 2015, "Texture repetition".
Shifts shiftsAt(uint layer, float2 uv) {
    Shifts s = { float2(0), float2(0), 0 };
    if ((ground.varied & (1u << layer)) == 0) return s;
    float k = 12 * valueNoise(uv * 0.7, 4096, 61);
    uint i = uint(k);
    s.a = float2(hash01(uint2(i, 0), 62), hash01(uint2(i, 1), 62));
    s.b = float2(hash01(uint2(i + 1, 0), 62), hash01(uint2(i + 1, 1), 62));
    s.w = smoothstep(0.3, 0.7, k - i);
    return s;
}

float4 groundTexel(Texture2DArray<float4> t, uint layer, float2 uv, float2 dx, float2 dy, Shifts s) {
    float4 c = 0;
    if (s.w < 1) c += (1 - s.w) * t.SampleGrad(ground_sampler, float3(uv + s.a, layer), dx, dy);
    if (s.w > 0) c += s.w * t.SampleGrad(ground_sampler, float3(uv + s.b, layer), dx, dy);
    return c;
}

struct Pressed {
    float2 at;
    float height;
    float loose;
    float2 slope;
    float near;
};

static const float MARK_RISE = 0.012;
static const float MARK_FALL = 0.035;

float2 markAt(float2 xz, uint k) {
    float2 m = marks.SampleLevel(ground_sampler, float3((xz - ground.marks[k].xy) * ground.marks[k].z, k), 0).rg;
    return float2(clamp(m.x, -MARK_FALL, MARK_RISE), saturate(m.y));
}

float withinMarks(float2 xz, uint k) {
    float2 d = abs((xz - ground.marks[k].xy) * ground.marks[k].z - 0.5);
    return smoothstep(0, 0.2, 0.5 - max(d.x, d.y));
}

float2 markSlope(float2 xz, uint k) {
    float e = 1 / (2048 * ground.marks[k].z);
    return float2(markAt(xz + float2(e, 0), k).x - markAt(xz - float2(e, 0), k).x, markAt(xz + float2(0, e), k).x - markAt(xz - float2(0, e), k).x) / (2 * e);
}

Pressed pressedAt(float3 position, float3 normal, float footprint) {
    Pressed p = { position.xz, 0, 0, float2(0), 0 };
    if (ground.marks[0].z == 0 || normal.y < 0.7) return p;
    float far = withinMarks(position.xz, 1);
    if (far <= 0) return p;
    p.near = withinMarks(position.xz, 0);
    if (p.near > 0) {
        static const int STEPS = 10;
        float3 v = view.eye.xyz - position;
        float2 lean = p.near * v.xz / max(v.y, 0.15 * length(v));
        float above = MARK_RISE;
        float gap = above - markAt(position.xz + lean * above, 0).x;
        [loop] for (int i = 1; i <= STEPS && gap > 0; ++i) {
            float next = lerp(MARK_RISE, -MARK_FALL, float(i) / STEPS);
            float under = next - markAt(position.xz + lean * next, 0).x;
            if (under <= 0) {
                above = lerp(above, next, gap / (gap - under + 1e-6));
                break;
            }
            above = next;
            gap = under;
        }
        p.at += lean * above;
        float2 m = markAt(p.at, 0);
        p.height = p.near * m.x;
        p.loose = p.near * m.y;
        p.slope = p.near * markSlope(p.at, 0);
    }
    if (p.near < 1) {
        float2 m = markAt(p.at, 1);
        float w = far * (1 - p.near);
        p.height += w * m.x;
        p.loose += w * m.y;
        p.slope += w * markSlope(p.at, 1);
    }
    p.slope *= 1 - smoothstep(0.04, 0.16, footprint);
    return p;
}

float pressedSun(Pressed p, float3 sun) {
    if (p.near <= 0 || sun.y <= 0) return 1;
    float run = max(length(sun.xz), 1e-4);
    float rise = sun.y / run;
    float reach = min((MARK_RISE - p.height) / max(rise, 0.02), 0.35);
    float hidden = 0;
    [loop] for (int i = 1; i <= 12; ++i) {
        float t = reach * (i * i) / 144.0;
        hidden = max(hidden, (markAt(p.at + sun.xz * (t / run), 0).x - p.height - rise * t) / (0.0007 + 0.0093 * t));
    }
    return 1 - p.near * saturate(hidden);
}

Surface groundSurface(float3 position, float3 normal, float3 p_dx, float3 p_dy, out float specular, out Pressed pressed) {
    specular = 1;
    float footprint = sqrt(length(p_dx) * length(p_dy));
    pressed = pressedAt(position, normal, footprint);
    float3 met = float3(pressed.at.x, position.y, pressed.at.y);
    float texels = float(terrain.map_texels);
    float scale = 1 / (terrain.map_spacing * texels);
    float2 map = clamp((position.xz - terrain.origin) * scale + 0.5 / texels, 0.5 / texels, 1 - 0.5 / texels);
    float4 w0 = ground_weights.SampleGrad(ground_sampler, float3(map, 0), p_dx.xz * scale, p_dy.xz * scale);
    float4 w1 = ground.layers > 4 ? ground_weights.SampleGrad(ground_sampler, float3(map, 1), p_dx.xz * scale, p_dy.xz * scale) : 0;

    float mineral = 0;
    if (ground.excludes_grass != 0) {
        for (uint i=0; i<ground.layers; ++i) {
            if ((ground.excludes_grass & (1u << i)) != 0) mineral += i < 4 ? w0[i] : w1[i-4];
        }
    }
    float edge = 0;
    if (mineral > 0) {
        float fadeOut = smoothstep(25, 80, length(view.eye.xyz - position));
        edge = (1 - fadeOut) * bareCover(position.xz, mineral);
    }
    float top[BLEND_LAYERS + 1];
    uint ids[BLEND_LAYERS + 1];
    [unroll] for (uint k = 0; k <= BLEND_LAYERS; k++) {
        top[k] = 0;
        ids[k] = 0;
    }
    [unroll] for (uint i = 0; i < MAX_LAYERS; i++) {
        float w = i < ground.layers ? (i < 4 ? w0[i] : w1[i - 4]) : 0;
        if (edge > 0) {
            float exposed = (ground.excludes_grass & (1u << i)) != 0 ? w / mineral : 0;
            w = lerp(w, exposed, edge * 0.72);
        }
        uint id = i;
        [unroll] for (uint k = 0; k <= BLEND_LAYERS; k++) {
            if (w > top[k]) {
                float tw = top[k];
                uint ti = ids[k];
                top[k] = w;
                ids[k] = id;
                w = tw;
                id = ti;
            }
        }
    }
    if (top[0] <= 0) top[0] = 1;
    if (top[0] == top[BLEND_LAYERS]) top[BLEND_LAYERS] = 0;

    float3 a = abs(normal);
    uint minor = a.x <= a.y && a.x <= a.z ? 0 : (a.z <= a.y ? 2 : 1);
    uint axes[2] = { minor == 1 ? 0 : 1, minor == 2 ? 0 : 2 };
    float pw0 = pow(max(a[axes[0]] - a[minor], 0), PROJECTION_SHARPNESS);
    float pw1 = pow(max(a[axes[1]] - a[minor], 0), PROJECTION_SHARPNESS);
    float psum = max(pw0 + pw1, 1e-12);
    Projection proj[2] = { axisProjection(axes[0], normal, pw0 / psum), axisProjection(axes[1], normal, pw1 / psum) };
    [unroll] for (uint p = 0; p < 2; p++) if (proj[p].weight < 0.01) proj[p].weight = 0;
    psum = proj[0].weight + proj[1].weight;
    if (psum == 0) {
        proj[0].weight = 1;
        psum = 1;
    }
    proj[0].weight /= psum;
    proj[1].weight /= psum;

    static const float2x2 SECOND_TURN_MAT = float2x2(SECOND_TURN.x, -SECOND_TURN.y, SECOND_TURN.y, SECOND_TURN.x) * (1 / SECOND_REPEAT);
    float2 p_uv[2], p_dx2[2], p_dy2[2];
    float2 t_uv[2], t_dx2[2], t_dy2[2];
    [unroll] for (uint p = 0; p < 2; p++) {
        Projection pr = proj[p];
        p_uv[p] = float2(dot(met, pr.u), -dot(met, pr.up));
        p_dx2[p] = 0.7 * float2(dot(p_dx, pr.u), -dot(p_dx, pr.up));
        p_dy2[p] = 0.7 * float2(dot(p_dy, pr.u), -dot(p_dy, pr.up));
        t_uv[p] = mul(SECOND_TURN_MAT, p_uv[p]);
        t_dx2[p] = mul(SECOND_TURN_MAT, p_dx2[p]);
        t_dy2[p] = mul(SECOND_TURN_MAT, p_dy2[p]);
    }

    float weights[BLEND_LAYERS];
    float4 colours[BLEND_LAYERS];
    float fades[BLEND_LAYERS][2];
    float2 surfaceUv[BLEND_LAYERS][2];
    float3 eye = view.eye.xyz - position;
    float3 v = eye / max(length(eye), 1e-4);
    float relief = (1 - smoothstep(5, 20, length(eye))) / max(dot(normal, v), 0.23);
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        uint id = ids[j];
        weights[j] = top[j] - top[BLEND_LAYERS];
        float r = ground.tiling[id].x;
        float repeats = ground.tiling[id].z > 0 ? 3.2 : 1;
        float near = fade(repeats / (r * footprint));
        float far = fade(repeats * SECOND_REPEAT / (r * footprint));
        fades[j][0] = near;
        fades[j][1] = far;
        float4 first = 0;
        float4 second = 0;
        surfaceUv[j][0] = surfaceUv[j][1] = float2(0);
        if (weights[j] > 0) {
            [unroll] for (uint p = 0; p < 2; p++) {
                Projection pr = proj[p];
                if (pr.weight <= 0) continue;
                float2 uv = p_uv[p] * r;
                float2 dx = p_dx2[p] * r;
                float2 dy = p_dy2[p] * r;
                float depth = relief * (1 - near) * ground.tiling[id].w;
                if (depth > 0) {
                    float3 tangent = v - normal * dot(v, normal);
                    float2 stepUv = depth * float2(dot(tangent, pr.u), -dot(tangent, pr.up));
                    surfaceUv[j][p] = reliefUv(id, uv, dx, dy, stepUv) - uv;
                }
                if (near < 1) first += pr.weight * groundTexel(ground_color, id, uv + surfaceUv[j][p], dx, dy, shiftsAt(id, uv));
                if (near > 0 && far < 1) second += pr.weight * groundTexel(ground_color, id, t_uv[p] * r, t_dx2[p] * r, t_dy2[p] * r, shiftsAt(id, t_uv[p] * r));
            }
        }
        colours[j] = lerp(lerp(first, second, near), ground.mean[id], far);
    }

    float best = -1e30;
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) if (weights[j] > 0) best = max(best, colours[j].a + weights[j]);
    float sum = 0;
    float plain = 0;
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) plain += weights[j];
    float blend[BLEND_LAYERS];
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        float sharp = weights[j] > 0 ? max(colours[j].a + weights[j] - best + BLEND_DEPTH, 0) : 0;
        blend[j] = sharp;
        sum += sharp;
    }
    float total = 0;
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        blend[j] = lerp(blend[j] / sum, weights[j] / plain, fades[j][1]);
        total += blend[j];
    }

    float3 base = 0;
    float3 n = 0;
    float roughness = 0;
    [unroll] for (uint j = 0; j < BLEND_LAYERS; j++) {
        float b = blend[j] / total;
        if (b <= 0) continue;
        uint id = ids[j];
        float r = ground.tiling[id].x;
        float near = fades[j][0];
        float far = fades[j][1];
        float3 first = 0;
        float3 second = 0;
        float rough = 0;
        [unroll] for (uint p = 0; p < 2; p++) {
            Projection pr = proj[p];
            if (pr.weight <= 0) continue;
            if (near < 1) {
                float2 uv = p_uv[p] * r;
                float2 dx = p_dx2[p] * r;
                float2 dy = p_dy2[p] * r;
                float2 at = uv + surfaceUv[j][p];
                Shifts shifts = shiftsAt(id, uv);
                float2 slopes = groundTexel(ground_normal, id, at, dx, dy, shifts).xy * 2 - 1;
                slopes *= 1 + 0.45 * saturate(ground.tiling[id].w * 24);
                first += pr.weight * mapNormal(slopes, normal, pr.u);
                rough += pr.weight * groundTexel(ground_roughness, id, at, dx, dy, shifts).g;
            }
            if (near > 0 && far < 1) {
                float3 u = SECOND_TURN.x * pr.u + SECOND_TURN.y * pr.up;
                second += pr.weight * mapNormal(groundTexel(ground_normal, id, t_uv[p] * r, t_dx2[p] * r, t_dy2[p] * r, shiftsAt(id, t_uv[p] * r)).xy * 2 - 1, normal, u);
            }
        }
        float3 layer = lerp(lerp(first, second, near), normal, far);
        float3 colour = colours[j].rgb;
        float cavity = saturate((ground.mean[id].a - colours[j].a) * 3);
        colour *= 1 - 0.46 * saturate(ground.tiling[id].w * 26) * cavity * (1 - near);
        if (ground.tiling[id].w > 0 && normal.y < 0.94) {
            float exposed = (1 - smoothstep(0.63,0.94,normal.y)) * lerp(0.48,1,far);
            colour *= lerp(float3(1), lerp(mineralTint(position,footprint), cliffTint(position,normal,footprint), smoothstep(0.85, 0.62, normal.y)), exposed);
        }
        if (ground.tiling[id].z > 0) {
            float bloom = ground_weights.SampleGrad(ground_sampler, float3(map, ground.tiling[id].z), p_dx.xz * scale, p_dy.xz * scale).r;
            specular -= 0.87 * b;
            rough = max(rough, 0.85);
            float patch = valueNoise(position.xz * 0.44, 1024, 41);
            float tuft = valueNoise(position.xz * 4.0, 1024, 83);
            float grain = 1 - smoothstep(0.11, 0.46, footprint);
            tuft = lerp(0.5, tuft, grain);
            float swath = valueNoise(position.xz * float2(0.11,0.19), 1024, 195);
            float strand = valueNoise(position.xz * float2(11,6), 1024, 169);
            strand = lerp(0.5, strand, 1 - smoothstep(0.035, 0.17, footprint));
            float distant = smoothstep(15, 60, length(position - view.eye.xyz));
            float flecks = smoothstep(0.70, 0.93, valueNoise(position.xz * 7.3, 4096, 91)) * grain * smoothstep(0.34, 0.66, patch);
            bool tall = dot(p_dy.xz, p_dy.xz) > dot(p_dx.xz, p_dx.xz);
            float2 along = tall ? p_dy.xz : p_dx.xz;
            float octave = log2(max(2.4 * length(tall ? p_dx.xz : p_dy.xz), 0.25));
            float sward = -0.5;
            [unroll] for (int k = 0; k < 4; ++k) {
                float2 at = (position.xz + along * (0.25 * k - 0.375)) * exp2(-floor(octave));
                sward += 0.25 * lerp(valueNoise(at, 65536, 227), valueNoise(at * 0.5, 65536, 227), frac(octave));
            }
            bool mixed = (ground.mixed & (1u << id)) != 0;
            colour *= lerp(1, tussock(position.xz, mixed), distant * (1 - smoothstep(0.06, 0.32, footprint)));
            colour *= 0.69 + 0.18 * patch + 0.23 * tuft + 0.20 * swath + (mixed ? 1.25 : 0.75) * sward * distant;
            if (!mixed) colour *= 1 + 0.8 * (strand - 0.5);
            if (mixed) {
                float broad = valueNoise(position.xz * 0.033, 1024, 67);
                colour *= lerp(float3(1), lerp(float3(0.84, 0.90, 0.98), float3(1.13, 1.08, 0.94), broad), distant) * swardDepth(length(position - view.eye.xyz));
            }
            colour *= lerp(0.36, 1, smoothstep(14, 60, length(position - view.eye.xyz)));
            if (view.wind.field.y > 0) colour *= lerp(1, grassSheen(grassPress(view.wind, position.xz, 0, length(along)), view.wind.field.y), distant);
            float2 tip = float2(tuft - 0.5, strand - 0.5);
            layer = normalize(layer + float3(tip.x, 0, tip.y) * (0.46 * distant));
            colour += bloom * (0.05 + 2.6 * flecks) * float3(0.125, 0.102, 0.025) * distant;
        }
        base += b * colour;
        n += b * layer;
        roughness += b * lerp(rough, ground.tiling[id].y, near);
    }

    base *= lerp(1, ground.marks[0].w, pressed.loose);
    n -= length(n) * float3(pressed.slope.x, 0, pressed.slope.y);

    Surface s;
    s.position = position;
    s.normal = dot(n,n) > 1e-8 ? normalize(n) : normal;
    s.base_color = base;
    s.metallic = 0;
    s.roughness = clamp(roughness, MIN_ROUGHNESS, 1);
    s.foliage = false;
    s.veined = false;
    s.cloth = false;
    s.through = 1;
    s.geo = normal;
    s.round = normal;
    s.bend = 0;
#ifdef WEATHER
    wetGround(s);
    float3 sx = ddx(s.normal), sy = ddy(s.normal);
    float variance = min(0.05,0.10*max(dot(sx,sx),dot(sy,sy)));
    s.roughness = min(1,sqrt(sqrt(pow(s.roughness,4) + variance)));
#endif
    return s;
}

Surface groundAt(float2 pixel, float3 world, out float specular, out Pressed pressed) {
    float distance = length(world - view.eye.xyz);
    float3 n = normalAt(heights, terrain, world.xz, distance / view.proj_px);
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    float3 q = view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz;
    float nq = dot(n, q);
    nq = (nq < 0 ? -1.0 : 1.0) * max(abs(nq), 1e-4);
    float depth = dot(world - view.eye.xyz, view.ray_z.xyz);
    float3 p_dx = (2 * depth / view.size.x) * (view.ray_x.xyz - q * (dot(n, view.ray_x.xyz) / nq));
    float3 p_dy = (-2 * depth / view.size.y) * (view.ray_y.xyz - q * (dot(n, view.ray_y.xyz) / nq));
    if (wideOf(view.view_proj) != 0) {
        float3 here = world - view.eye.xyz;
        float3 right = viewWay(view, ndc + float2(2 / view.size.x, 0)), below = viewWay(view, ndc - float2(0, 2 / view.size.y));
        p_dx = right * (dot(n, here) / min(dot(n, right), -1e-4)) - here;
        p_dy = below * (dot(n, here) / min(dot(n, below), -1e-4)) - here;
    }
    return groundSurface(world, n, p_dx, p_dy, specular, pressed);
}

[shader("fragment")]
Shaded fs_main(VsOut input) : SV_Target {
    float c = ground.contact != 0 ? contact.SampleLevel(sky_sampler, input.position.xy / view.size, 0).r : 1.0;
    float specular;
    Pressed pressed;
    Surface s = groundAt(input.position.xy, input.world, specular, pressed);
    float2 about = nearShadow(input.position.xy);
    float3 sun = sky.sun_direction.xyz;
    float walls = min(0.5 * (1 - s.normal.y) + 8 * max(-pressed.height, 0), 0.5);
    float3 thrown = 0;
    if (walls > 0.02 && sun.y > 0 && shadow.show < SHOW_COLOUR) {
        uint cascade;
        float facing = lerp(sun.y, 0.6, saturate(-dot(s.normal.xz, sun.xz) / max(length(s.normal.xz), 1e-3)) * walls * 2);
        thrown = s.base_color * s.base_color / PI * sky.sun_illuminance.rgb * (walls * facing * c * about.x * sunVisibility(s.position, s.geo, cascade));
    }
    c *= pressedSun(pressed, sun);
    return shaded(shade(s, view.eye.xyz, float2(c, 1 - walls) * about, specular) + thrown);
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
    return TERRAIN_ID;
}

[shader("fragment")]
uint fs_depth(VsOut input) : SV_Target {
    return asuint(input.position.z);
}

[shader("fragment")]
float4 fs_ground(VsOut input) : SV_Target {
    float specular;
    Pressed pressed;
    Surface s = groundAt(input.position.xy, input.world, specular, pressed);
    return float4(s.base_color, s.roughness * s.normal.y);
}
