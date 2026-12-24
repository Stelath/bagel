// The indirect light's gather (src/render/gi.zig), after the visibility passes and before the resolve: per gathered
// texel, one scene pixel in `factor` squared, cosine-distributed cones through the clipmap (shaders/cones.slang)
// about the normal the depth gives, both sides for foliage. Temporal moments guide a
// short spatial filter on irradiance before materials are applied.
import shared;
import cones;
import sky;

Texture2D<float4> history; // Last filtered light for gather, current gather for moments/filter.
ConstantBuffer<Gi> params;
Texture2D<float4> moments; // Log luminance moments and octahedral normal.
ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<uint> ids;
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;
StructuredBuffer<float4> grid;
// Gather runs before the resolve overwrites this scene target. Its radiance
// is linear, before water, exposure and tone mapping.
Texture2D<float4> last_lit;
Texture2D<float4> horizons;
StructuredBuffer<float4> probes;

struct Cells : IGrid {
    float4 cell(uint index) {
        return grid[index];
    }
};

// Interpolate in world space. Reject probes on the back of the surface,
// inside solid geometry or across an opaque cell of the voxel field.
float3 volumeLight(float3 p, float3 n, bool foliage, float3 fallback) {
    float3 sampleAt = p + (foliage ? 0 : 0.28 * params.cell.x) * n;
    float3 pos = 0.5 * (sampleAt * params.cell.y - 1) - float3(params.probe_origin.xyz);
    float3 edge = min(pos, float3(PROBE_DIM - 1) - pos);
    float blend = smoothstep(0, 2.5, min(edge.x,min(edge.y,edge.z)));
    if (blend <= 0) return fallback;
    int3 base = int3(floor(pos));
    float3 f = frac(pos);
    float3 total = 0;
    float support = 0;
    int3 face = int3(n.x<0 ? 1 : 0,n.y<0 ? 3 : 2,n.z<0 ? 5 : 4);
    float3 cosine = n*n;
    [loop] for (int i=0; i<8; i++) {
        int3 o = int3(i&1,(i>>1)&1,i>>2);
        float3 offset = float3(o)-f;
        float3 weights = 1-abs(offset);
        float weight = weights.x*weights.y*weights.z;
        if (!foliage) weight *= smoothstep(-0.34,0.16,dot(n,offset));
        int mid = cellIndex(params,0,sampleAt+offset*params.cell.x);
        if (mid<0 || weight<0.0001) continue;
        int j = probeIndex(base+o);
        float4 light = probes[j+face.x]*cosine.x + probes[j+face.y]*cosine.y + probes[j+face.z]*cosine.z;
        weight *= light.a * exp(-grid[mid].a*length(offset)*params.cell.x);
        if (foliage) light.rgb += probes[j+(face.x^1)].rgb*cosine.x + probes[j+(face.y^1)].rgb*cosine.y + probes[j+(face.z^1)].rgb*cosine.z;
        total += weight * light.rgb;
        support += weight;
    }
    return lerp(fallback,total/max(0.001,support),blend*0.68*smoothstep(0.04,0.48,support));
}

/// Of a new frame's light, the share blended into the history: about 16 frames'.
static const float HISTORY_BLEND = 1.0 / 16;
/// The distance a texel with no surface records, which f16 holds.
static const float NO_SURFACE = 65000;

float3 relativeAt(int2 p, float d) {
    float2 ndc = float2((p.x + 0.5) / view.size.x * 2 - 1, 1 - (p.y + 0.5) / view.size.y * 2);
    return (view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz) * (view.near / d);
}

// Treat the sky and screen edges as distant neighbours.
float3 neighbour(int2 px) {
    float d = depth.Load(int3(clamp(px, int2(0), int2(view.size)-1), 0));
    return relativeAt(px, max(d, view.near / NO_SURFACE));
}

// Visibility sectors in a view-aligned slice, following Therrien et al.
// (2023). A thin leaf covers only a short interval behind its front face.
// Count a sector once, at the closest hit in the outward screen walk. Lengths
// are in the finest cells, which this light fills in.
float3 nearbyLight(int2 px, float3 p, float3 n, bool twoSides, float3 farLight) {
    float3 eye = view.eye.xyz - p;
    float distance = length(eye);
    float cell = params.cell.x;
    float radius = min(112.0, view.proj_px * 1.15 * cell / max(distance, 0.01 * cell));
    if (radius < 3) return farLight;
    float3 v = eye / distance;
    float phase = frac(hash(uint2(px), 23) + float(params.frame) * 0.618034);
    float3 change = 0;
    float weightSum = 0;
    const int directions = 4;
    [loop] for (int slice = 0; slice < directions; ++slice) {
        float angle = (float(slice) + phase) * (2 * PI / directions);
        float2 axis = float2(cos(angle), sin(angle));
        uint seen = 0;
        [loop] for (int k = 0; k < 5; ++k) {
            float t = float(k) / 4;
            int2 hit = px + int2(round(axis * (1.4 + (radius - 1.4) * t * t)));
            if (any(hit < 0) || any(hit >= int2(view.size))) break;
            float z = depth.Load(int3(hit,0));
            if (z <= 0) continue;
            float3 q = view.eye.xyz + relativeAt(hit,z);
            float3 delta = q - p;
            float len = length(delta);
            float far = len * params.cell.y;
            if (far < 0.012 || far >= 1.15) continue;
            float nv = dot(n, delta) / len;
            float cosine = saturate((twoSides ? abs(nv) : nv) - 0.055);
            if (cosine <= 0) continue;
            float along = dot(delta,v);
            float span = sqrt(max(0, dot(delta,delta) - along * along));
            uint id = ids.Load(int3(hit,0));
            bool thin = isGrass(id) || (id < VOXEL_BASE && ((id >> 27) & TWO_SIDED_LIST) != 0);
            float thickness = (thin ? 0.035 : 0.20) * cell;
            // Uniform bins in cos(theta) give equal solid angles.
            float front = along / len;
            float behind = along - thickness;
            float back = behind * rsqrt(max(1e-8, span * span + behind * behind));
            uint a = uint(clamp(round(16 * (1 + back)), 0, 32));
            uint b = uint(clamp(round(16 * (1 + front)), 0, 32));
            if (a >= b) continue;
            uint mask = (0xffffffffu << a) & (0xffffffffu >> (32u - b));
            uint fresh = mask & ~seen;
            if (fresh == 0) continue;
            seen |= mask;
            float weight = float(countbits(fresh)) * cosine * (1 - smoothstep(0.32,1.15,far));
            float4 clip = mul(params.last_view_proj, float4(q-params.last_eye.xyz,1));
            if (clip.w <= 0) continue;
            float2 uv = (clip.xy / clip.w) * float2(0.5,-0.5) + 0.5;
            if (any(uv < 0) || any(uv >= 1)) continue;
            int2 last = int2(uv * params.scene);
            float prevDist = abs(history.Load(int3(last / int(params.factor),0)).a);
            float expected = length(q - params.last_eye.xyz);
            // Only replace directions with a matching surface in history.
            // Disocclusions and unresolved edges retain the voxel estimate.
            float tolerance = 0.025 * cell + 0.018 * expected;
            float confidence = 1 - smoothstep(tolerance, 2 * tolerance, abs(prevDist - expected));
            if (confidence <= 0) continue;
            float3 incoming = last_lit.Load(int3(last,0)).rgb;
            float3 estimate = farLight / (twoSides ? 2 * PI : PI);
            float3 reflected = clamp(incoming, 0, 2.5 * estimate);
            weight *= confidence * (thin ? 0.42 : 1);
            weightSum += weight;
            change += (reflected - estimate) * weight;
        }
    }
    float solidAngle = 4 * PI / (32 * directions);
    float covered = weightSum * solidAngle / (twoSides ? 2 * PI : PI);
    float fade = 1 - smoothstep(9, 32, distance * params.cell.y);
    return farLight + change * (solidAngle * fade * 0.65 / max(1.0, covered));
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// Covers only the active `[0, params.size]` region of the fixed 1024x640 gather texture.
[shader("vertex")]
float4 vs_gather(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * (params.size * float2(1.0 / 1024.0, 1.0 / 640.0));
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
}

[shader("vertex")]
float4 vs_filter(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * params.size;
    return float4(uv.x / 512 - 1, 1 - uv.y / 640, 0, 1);
}

float3 surfaceNormal(int2 px, float3 local) {
    // The normal from depth, across the nearer neighbour on each axis.
    float3 l = neighbour(px - int2(1, 0));
    float3 r = neighbour(px + int2(1, 0));
    float3 u = neighbour(px - int2(0, 1));
    float3 w = neighbour(px + int2(0, 1));
    float3 dr = r - local;
    float3 dl = local - l;
    float3 dw = w - local;
    float3 du = local - u;
    float3 dx = dot(dr, dr) < dot(dl, dl) ? dr : dl;
    float3 dy = dot(dw, dw) < dot(du, du) ? dw : du;
    float3 n = normalize(cross(dy, dx));
    if (!(dot(n, n) > 0.5)) n = normalize(-local); // both neighbours on an axis the sky's
    if (dot(n, -local) < 0) n = -n;
    return n;
}

float2 foldOct(float2 p) {
    return (1-abs(p.yx))*float2(p.x<0?-1:1,p.y<0?-1:1);
}

// Store the surface class in disjoint ranges of octahedral X.
float surfaceClass(uint id, bool foliage) {
    return isGrass(id) ? 1 : (id == TERRAIN_ID ? 2 : (foliage ? 3 : 4));
}

float3 decodeNormal(float2 e) {
    e.x -= 4 * round(e.x * 0.25);
    float3 n = float3(e, 1-abs(e.x)-abs(e.y));
    if (n.z<0) n.xy = foldOct(n.xy);
    return normalize(n);
}

// Relight the four horizon probes with the current sky.
// Only use the estimate at terrain height, never on a branch above the canopy.
float3 groundTransfer(float3 p, float3 n) {
    float2 uv=p.xz*params.inverse_world + 0.5;
    const float2 dirs[4]={float2(1,0),float2(-1,0),float2(0,1),float2(0,-1)};
    float4 obstruction=horizons.SampleLevel(sky_sampler,uv,0);
    float3 lit=0;
    float total=0;
    [unroll] for (int i=0;i<4;i++) {
        float2 dir=dirs[i];
        float blocked=obstruction[i];
        float3 axis=normalize(float3(dir.x,1.4,dir.y));
        float weight=saturate(dot(n,axis));
        lit+=weight*skyIrradiance(axis)*(1-0.88*blocked*blocked);
        total+=weight;
    }
    return lit/max(0.001,total);
}

[shader("fragment")]
float4 fs_gather(float4 position : SV_Position) : SV_Target {
    int2 gp = int2(position.xy);
    if (any(gp >= int2(params.size))) discard;
    int2 px = min(gp * int(params.factor) + int(params.factor) / 2, int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return float4(openIrradiance(params, float3(0, 1, 0)) + openIrradiance(params, float3(0, -1, 0)), NO_SURFACE);
    // Avoid subtracting kilometre-scale coordinates to recover millimetre gradients.
    float3 local = relativeAt(px, d);
    float3 p = view.eye.xyz + local;
    float3 n = surfaceNormal(px,local);
    uint id = ids.Load(int3(px, 0));
    // Grass takes the light of the ground it stands on: its blades are too thin for the depth's normal.
    if (isGrass(id)) n = float3(0, 1, 0);
    // Voxel splats are lit as foliage, both sides.
    bool foliage = id >= VOXEL_BASE && id != TERRAIN_ID && !isGrass(id);
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        foliage = m.two_sided != 0 && m.alpha_cutoff != 0;
    }
    Cells cells;
    float3 e = gather(cells, params, p, n, uint2(px), 11);
    if (foliage) e += gather(cells, params, p, -n, uint2(px), 13);
    if (params.inverse_world>0 && (id==TERRAIN_ID || isGrass(id)))
        e=lerp(e,groundTransfer(p,n),lerp(0.22,0.56,smoothstep(28,180,length(local))));
    if (params.probe_origin.w != 0) e=volumeLight(p,n,foliage,e);
    float dist = length(local);
    // Signed depth keeps two-sided irradiance out of one-sided history.
    float side = foliage ? -1.0 : 1.0;
    if (params.history != 0) {
        if (params.screen_bounce != 0 && dist < 32 * params.cell.x && !isGrass(id) && id != CANOPY_ID)
            e = nearbyLight(px, p, n, foliage, e);
        float4 c = mul(params.last_view_proj, float4(local + (view.eye.xyz-params.last_eye.xyz), 1));
        float2 uv = float2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5);
        if (c.w > 0 && all(uv >= 0) && all(uv < 1)) {
            // Reproject onto the sample centres. A nearest lookup jumps by
            // a whole light texel when the camera pans across a boundary.
            float2 at = (uv * params.scene - 0.5 - float(params.factor / 2)) / float(params.factor);
            int2 base = int2(floor(at));
            float2 f = frac(at);
            float last = length(p - params.last_eye.xyz);
            float tolerance = (foliage ? 0.14 : 0.065) * last + 0.06 * params.cell.x;
            float3 sum = 0;
            float confidence = 0;
            [unroll] for (uint i=0; i<4; ++i) {
                int2 offset = int2(i & 1, i >> 1);
                float4 h = history.Load(int3(clamp(base + offset, int2(0), int2(params.size) - 1), 0));
                float weight = (offset.x == 0 ? 1-f.x : f.x) * (offset.y == 0 ? 1-f.y : f.y);
                weight *= 1 - smoothstep(0.5 * tolerance, tolerance, abs(h.a * side - last));
                float4 stat=moments.Load(int3(clamp(base+offset,int2(0),int2(params.size)-1),0));
                float agreement=dot(n,decodeNormal(stat.zw));
                if (round(stat.z*0.25) != surfaceClass(id,foliage)) weight *= 0.12;
                weight *= lerp(0.18,1.0,smoothstep(0.12,0.88,foliage?abs(agreement):agreement));
                sum += weight * h.rgb;
                confidence += weight;
            }
            if (confidence > 0.001) {
                float3 prev = sum/confidence;
                float change = abs(log2((1+luminance(e))/(1+luminance(prev))));
                float keep = (1-HISTORY_BLEND) * smoothstep(0,0.24,confidence);
                if (params.probe_origin.w != 0)
                    keep *= 1 - 0.43*smoothstep(0.72,2.4,change);
                e = lerp(e,prev,keep);
            }
        }
    }
    return float4(e, dist * side);
}

[shader("fragment")]
float4 fs_stats(float4 position : SV_Position) : SV_Target {
    int2 i=int2(position.xy);
    if (any(i>=int2(params.size))) discard;
    int2 px=min(i*int(params.factor)+int(params.factor)/2,int2(view.size)-1);
    float d=depth.Load(int3(px,0));
    if(d<=0) return 0;
    float3 at=relativeAt(px,d);
    uint id=ids.Load(int3(px,0));
    float3 n=isGrass(id) ? float3(0,1,0) : surfaceNormal(px,at);
    float4 light=history.Load(int3(i,0));
    float kind=surfaceClass(id, light.a<0);
    float y=log2(1+max(0,luminance(light.rgb)));
    float2 m=float2(y,y*y);
    if(params.history!=0) {
        float4 last=mul(params.last_view_proj,float4(at+(view.eye.xyz-params.last_eye.xyz),1));
        if(last.w>0) {
            float2 uv=(last.xy/last.w)*float2(0.5,-0.5)+0.5;
            if(all(uv>=0) && all(uv<1)){
                int2 prev=min(int2(uv*params.scene)/int(params.factor),int2(params.size)-1);
                float4 old=moments.Load(int3(prev,0));
                float alignment=dot(decodeNormal(old.zw),n);
                float keep=smoothstep(0.4,0.95,alignment)*(1-smoothstep(0.4,1.5,abs(y-old.x)));
                if (round(old.z*0.25)==kind) m=lerp(m,old.xy,0.8*keep);
            }
        }
    }
    float2 oct=n.xy/max(dot(abs(n),1),1e-5);
    if (n.z<0) oct=foldOct(oct);
    return float4(m,oct.x+4*kind,oct.y);
}

[shader("fragment")]
float4 fs_filter(float4 position : SV_Position) : SV_Target {
    int2 i=int2(position.xy);
    if(any(i>=int2(params.size))) discard;
    float4 center=history.Load(int3(i,0));
    if(params.screen_bounce==0 || center.a>=60000) return center;
    float4 stat=moments.Load(int3(i,0));
    float sigma=sqrt(max(0,stat.y-stat.x*stat.x));
    float3 n=decodeNormal(stat.zw);
    float3 sum=center.rgb;
    float total=1;
    const int2 taps[4]={int2(1,0),int2(-1,0),int2(0,1),int2(0,-1)};
    // Widen only where the log moments still show noise after reprojection.
    int rings = params.probe_origin.w!=0 && sigma>0.055 ? 2 : 1;
    [loop] for(int k=0;k<4*rings;k++) {
        int2 q=clamp(i+taps[k%4]*(1+k/4),int2(0),int2(params.size)-1);
        float4 light=history.Load(int3(q,0));
        float4 other=moments.Load(int3(q,0));
        if (round(other.z*0.25)!=round(stat.z*0.25)) continue;
        float agreement=dot(n,decodeNormal(other.zw));
        float trust=smoothstep(0.45,0.95,center.a<0?abs(agreement):agreement);
        trust*=saturate(1-abs(light.a-center.a)/(0.06*abs(center.a)+0.08*params.cell.x));
        trust*=saturate(1-abs(stat.x-other.x)/(0.16+2*sigma));
        float w=trust*lerp(0.04,0.38,smoothstep(0.012,0.20,sigma));
        if(k>=4) w*=0.48;
        sum+=light.rgb*w;
        total+=w;
    }
    return float4(sum/total,center.a);
}
