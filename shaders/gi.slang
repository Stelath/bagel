// The indirect light's gather (src/render/gi.zig), after the visibility passes and before the resolve: per gathered
// texel, one scene pixel in `factor` squared, cosine-distributed cones through the clipmap (shaders/cones.slang)
// about the normal the depth gives, both sides for foliage. Temporal moments guide a
// short spatial filter on irradiance before materials are applied.
import shared;
import cones;
import sky;
import rooms;
import fromdepth;
#ifdef RAYS
import rays;
#endif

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
#ifdef ROOMS
#define NORMAL planeNormal
#else
#define NORMAL surfaceNormal
#endif
#ifdef ROOMS
ConstantBuffer<Rooms> rooms;
StructuredBuffer<uint> room_cells;
StructuredBuffer<uint4> room_faces;
StructuredBuffer<float4> looks; // the lookouts' (shaders/lookouts.slang)

struct Kept : IRooms {
    uint word(uint i) {
        return room_cells[i];
    }
    uint4 face(uint i) {
        return room_faces[i];
    }
};
#endif

#ifdef RAYS
RaytracingAccelerationStructure ray_scene;
StructuredBuffer<uint> ray_indices;
StructuredBuffer<uint> ray_materials;
StructuredBuffer<uint2> ray_meshes;
StructuredBuffer<Vertex> vertices;
Texture2DArray<float4> colours0;
Texture2DArray<float4> colours1;
Texture2DArray<float4> colours2;
Texture2DArray<float4> colours3;
SamplerState colour_sampler;

struct Traced : IRayWorld {
    RaytracingAccelerationStructure scene() { return ray_scene; }
    uint index(uint i) { return ray_indices[i]; }
    uint material(uint triangle) { return ray_materials[triangle]; }
    uint2 start(uint mesh) { return ray_meshes[mesh]; }
    Vertex vertex(uint i) { return vertices[i]; }
    Material materialOf(uint i) { return materials[i]; }

    float4 colour(Material m, float2 uv, float level) {
        if (m.base_color_texture == 0) return m.base_color_factor;
        float3 at = float3(uv, (m.base_color_texture - 1) >> 2);
        float4 texel;
        switch ((m.base_color_texture - 1) & 3) {
        case 0: texel = colours0.SampleLevel(colour_sampler, at, level); break;
        case 1: texel = colours1.SampleLevel(colour_sampler, at, level); break;
        case 2: texel = colours2.SampleLevel(colour_sampler, at, level); break;
        default: texel = colours3.SampleLevel(colour_sampler, at, level); break;
        }
        return texel * m.base_color_factor;
    }
};

/// How far rays look; past that they see the sky.
static const float RAY_FAR = 200;

/// The irradiance at `p`, `dist` from the eye, on a surface facing unit `n`, from `count` rays: at what each meets, the sun
/// if another ray finds it and the light the cells keep there, which holds every further bounce.
float3 tracedLight(int2 px, float3 p, float3 n, float dist, uint count, uint salt) {
    Traced w;
    Kept kept;
    float3 t, b;
    basis(n, t, b);
    float3 from = p + (0.002 + 0.0005 * dist) * n;
    float2 turn = float2(hash(uint2(px), salt), hash(uint2(px), salt + 1));
    float3 sum = 0;
    for (uint i = 0; i < count; i++) {
        float2 u = frac(turn + r2(params.frame * count + i));
        float s, c;
        sincos(2 * PI * u.y, s, c);
        float3 d = normalize(sqrt(u.x) * (t * c + b * s) + sqrt(1 - u.x) * n);
        RayHit hit = nearest(w, from, d, RAY_FAR);
        if (hit.t < 0) {
            sum += PI * openRadiance(params, d);
            continue;
        }
        float3 at = from + hit.t * d + 0.002 * hit.n;
        float4 more = roomLight(kept, rooms, at, hit.n, -d, ROOM_MET);
        // Past the cells, as open ground has it; what they do not know among them stays dark, or a room would glow.
        float3 e = more.rgb * more.w;
        if (roomSide(rooms, at) == 0) e = openIrradiance(params, hit.n);
        float facing = dot(hit.n, sky.sun_direction.xyz);
        float3 sun = sunLight(params);
        if (facing > 0 && any(sun > 0) && !blocked(w, at, sky.sun_direction.xyz, RAY_FAR)) e += facing * sun;
        sum += hit.albedo * e;
    }
    return sum / float(count);
}
#endif

#ifdef ROOMS
/// The light one lookout found, from `looks`.
Sides sidesOf(uint i) {
    Sides s;
    for (uint k = 0; k < 6; k++) s.on[k] = looks[i + 2 + k].rgb;
    for (uint k = 0; k < 2; k++) s.slope[k] = looks[i + 8 + k].rgb;
    return s;
}

/// The tiles about one, the nine nearest first.
static const int2 LOOK_ROUND[25] = {
    int2(-1, -1), int2(0, -1), int2(1, -1), int2(-1, 0), int2(0, 0), int2(1, 0), int2(-1, 1), int2(0, 1), int2(1, 1),
    int2(-2, -2), int2(-1, -2), int2(0, -2), int2(1, -2), int2(2, -2), int2(-2, -1), int2(2, -1), int2(-2, 0), int2(2, 0), int2(-2, 1), int2(2, 1), int2(-2, 2), int2(-1, 2), int2(0, 2), int2(1, 2), int2(2, 2),
};

/// The irradiance at `p`, `dist` from the eye and shown at `px`, on a surface facing unit `n`, from the lookouts about it
/// that stand on the same one, or on what is small or curved, where none does, those close by; in w how far to trust it, 0
/// where there are none. `age` is the frames of light
/// they have.
float4 lookLight(int2 px, float3 p, float3 n, float dist, out float age) {
    int2 size = int2(lookGrid(params));
    float side = lookTile(params);
    int2 tile = px / int(side);
    float3 e = 0;
    float total = 0;
    float own = 0;
    age = 0;
    // The nine tiles about it; where none of theirs stands on this surface, as on a strip narrower than a tile, those round them.
    for (uint k = 0; k < 25 * LOOK_SLOTS && (k < 9 * LOOK_SLOTS || own < 0.02); k++) {
        bool wide = k >= 9 * LOOK_SLOTS;
        int2 c = tile + LOOK_ROUND[k / LOOK_SLOTS];
        if (any(c < 0) || any(c >= size)) continue;
        uint i = LOOK_WORDS * (LOOK_SLOTS * uint(c.y * size.x + c.x) + k % LOOK_SLOTS);
        float4 stands = looks[i];
        if (stands.w == 0) continue;
        float3 to = stands.xyz - p;
        float off = abs(dot(to, n)) / (0.02 + 0.004 * dist);
        // By where it stands itself, not its tile: then none counts for more or less all at once as they pass from tile to tile.
        float4 clip = projectRelative(view, stands.xyz - view.eye.xyz);
        float2 away = abs((clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * view.size - float2(px) - 0.5) / side;
        float w = max(1 - away.x, 0) * max(1 - away.y, 0) + 0.02 * max(1.5 - away.x, 0) * max(1.5 - away.y, 0);
        if (wide) w = 0.3 * max(3 - away.x, 0) * max(3 - away.y, 0);
        if (w <= 0) continue;
        float4 faces = looks[i + 1];
        w *= saturate(1.5 - off) * smoothstep(0.7, 0.95, dot(faces.xyz, n));
        if (wide) w *= 1 - own / 0.02;
        else {
            own += w;
            w += 0.01 / (1 + dot(to, to) / (LOOK_HAND * LOOK_HAND));
        }
        e += w * sidesOn(sidesOf(i), sideAxes(faces.xyz), n);
        total += w;
        age += w * faces.w;
    }
    if (total <= 0) return 0;
    age /= total;
    return float4(e / total, smoothstep(0, 0.004, total));
}
#endif

/// From the eye, how the last frame saw gathered texel `t`.
float3 lastRay(int2 t) {
    float3 ahead = params.last_view_proj[3].xyz;
    float2 shift = float2(dot(params.last_view_proj[0].xyz, ahead), dot(params.last_view_proj[1].xyz, ahead)); // its jitter
    float3 x = params.last_view_proj[0].xyz - shift.x * ahead;
    float3 y = params.last_view_proj[1].xyz - shift.y * ahead;
    float2 ndc = (float2(t * int(params.factor) + int(params.factor) / 2) + 0.5) / params.scene * float2(2, -2) + float2(-1, 1) - shift;
    return normalize(ahead + ndc.x * x / dot(x, x) + ndc.y * y / dot(y, y));
}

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

// Visibility sectors in a view-aligned slice, following Therrien et al.
// (2023). A thin leaf covers only a short interval behind its front face.
// Count a sector once, at the closest hit in the outward screen walk.
// `reach` is the farthest it looks, in metres.
float3 nearbyLight(int2 px, float3 p, float3 n, bool twoSides, float3 farLight, float reach) {
    float3 eye = view.eye.xyz - p;
    float distance = length(eye);
    float cell = params.cell.x;
    float radius = min(112.0, view.proj_px * reach / max(distance, 0.01 * cell));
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
            float3 q = view.eye.xyz + relativeAt(view, hit,z);
            float3 delta = q - p;
            float len = length(delta);
            if (len < 0.012 * cell || len >= reach) continue;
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
            float weight = float(countbits(fresh)) * cosine * (1 - smoothstep(0.28 * reach,reach,len));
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
    return max(farLight + change * (solidAngle * fade * 0.65 / max(1.0, covered)), 0.05 * farLight);
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// Covers only the active `[0, params.size]` region of the gather's texture.
[shader("vertex")]
float4 vs_gather(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * (params.size / float2(GI_SIZE));
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
}

[shader("vertex")]
float4 vs_filter(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * params.size;
    return float4(2 * uv.x / GI_SIZE.x - 1, 1 - uv.y / GI_SIZE.y, 0, 1);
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
    float3 local = relativeAt(view, px, d);
    float3 p = view.eye.xyz + local;
    float3 n = NORMAL(depth, view, px,local);
    uint id = ids.Load(int3(px, 0));
    // Grass takes the light of the ground it stands on: its blades are too thin for the depth's normal.
    if (isGrass(id)) n = float3(0, 1, 0);
    // Voxel splats are lit as foliage, both sides.
    bool foliage = id >= VOXEL_BASE && id != TERRAIN_ID && !isGrass(id);
    bool cloth = false;
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        cloth = m.two_sided == 2;
        foliage = cloth || isLeaf(m);
    }
    float3 e = 0;
    float blend = HISTORY_BLEND;
#ifdef ROOMS
    Kept kept;
    float age = 0;
#ifdef RAYS
    float4 near = float4(tracedLight(px, p, n, length(local), params.cones, 41), 1);
    if (foliage) near.rgb += tracedLight(px, p, -n, length(local), params.cones, 43);
    const bool fine = false; // rays see a leaf as it is
#else
    float4 near = (cloth || !foliage) && !isGrass(id) ? lookLight(px, p, n, length(local), age) : 0;
    // As young as the lookouts' light is this: the first guess must not stay in it for longer than in theirs.
    if (near.w > 0) blend = max(blend, 1 / (age + 1));
    // Leaves and grass are too fine for the cells: they take the cones' light, as without rooms, but for a plant indoors.
    bool fine = isGrass(id) || (foliage && !cloth);
    if (near.w < 1 && !fine) {
        float4 of = roomLight(kept, rooms, p, n, -local / length(local));
        near = float4(lerp(of.rgb, near.rgb, near.w), max(of.w, near.w));
    }
    if (cloth) {
        // Cloth hangs, so along it the light behind it changes less than from cell to cell.
        float4 behind = 0;
        // The wide cells only where none of it is in small ones: about its ends they hold the wall's other side.
        for (uint level = 0; level < ROOM_LEVELS && behind.w == 0; level++) for (int i = -3; i <= 3; i++) {
            float4 there = roomLight(kept, rooms, level, p + float3(0, 0.75 * float(i) * ROOM_SIDES[0], 0), -n, local / length(local), ROOM_BEHIND);
            behind += float4(there.rgb * there.w, there.w);
        }
        behind = behind.w > 0 ? float4(behind.rgb / behind.w, near.w) : 0;
        near = float4(near.rgb + behind.rgb, min(near.w, behind.w));
    }
#endif
    if (near.w < 1) {
#endif
    Cells cells;
    e = gather(cells, params, p, n, uint2(px), 11);
    if (foliage) e += gather(cells, params, p, -n, uint2(px), 13);
    if (params.inverse_world>0 && (id==TERRAIN_ID || isGrass(id)))
        e=lerp(e,groundTransfer(p,n),lerp(0.22,0.56,smoothstep(28,180,length(local))));
    if (params.probe_origin.w != 0) e=volumeLight(p,n,foliage,e);
#ifdef ROOMS
    if (fine && !isGrass(id)) {
        float4 about = roomLightAbout(kept, rooms, p);
        // The cones see the sky through a wall. Where the cells about it have far less light than that, and less than any
        // shade out of doors, there is one, and it is what keeps the sun off, not a crown.
        float bright = luminance(about.rgb);
        float walled = about.w * (1 - smoothstep(0.3, 0.6, 2 * bright / max(luminance(e), 1e-6))) * (1 - smoothstep(0.5, 1, bright / (OUTSIDE * rooms.shut)));
        e = lerp(e, 2 * about.rgb / DEEP_LEAF, walled);
    }
    }
    e = lerp(e, near.rgb, near.w);
#endif
    float dist = length(local);
    // Signed depth keeps two-sided irradiance out of one-sided history.
    float side = foliage ? -1.0 : 1.0;
    if (params.history != 0) {
#ifndef RAYS
        if (params.screen_bounce != 0 && dist < 32 * params.cell.x && !isGrass(id) && id != CANOPY_ID
#ifdef ROOMS
            // Cells and lookouts know what stands about, and the folds what is nearer (shaders/folds.slang), without the noise.
            && near.w <= 0.5
#endif
        )
            e = nearbyLight(px, p, n, foliage, e, 1.15 * params.cell.x);
#endif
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
#ifdef ROOMS
                // Of the same surface: a coat hangs nearer to its wall than depths alone can tell.
                if (!foliage) weight *= saturate(1.5 - abs(dot(lastRay(clamp(base + offset, int2(0), int2(params.size) - 1)) * h.a - (p - params.last_eye.xyz), n)) / (0.005 * last + 0.005));
#endif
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
                float keep = (1-blend) * smoothstep(0,0.24,confidence);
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
    float3 at=relativeAt(view, px,d);
    uint id=ids.Load(int3(px,0));
    float3 n=isGrass(id) ? float3(0,1,0) : NORMAL(depth, view, px,at);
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
    // The way it looks has turned a little since, for all of them alike.
    float3 ray = lastRay(i);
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
        // Indoors a coat hangs nearer to its wall than that.
        if (params.on == 2 && center.a > 0) trust *= saturate(1.5 - abs(dot(ray * center.a - lastRay(q) * light.a, n)) / (0.004 * center.a + 0.004));
        trust*=saturate(1-abs(stat.x-other.x)/(0.16+2*sigma));
        float w=trust*lerp(0.04,0.38,smoothstep(0.012,0.20,sigma));
        if(k>=4) w*=0.48;
        sum+=light.rgb*w;
        total+=w;
    }
    return float4(sum/total,center.a);
}

#ifdef ROOMS
/// The spread of the ways one texel looks in turn, as the alpha of a fairly smooth surface.
static const float GLOSS_ALPHA = 0.06;
/// Of a new frame's reflection, the share blended into the history.
static const float GLOSS_BLEND = 1.0 / 10;

/// What was mirrored where `local`, from the eye, lay in the last frame, by those of its texels on the plane through `p` with
/// unit normal `n`; w is their share.
float4 pastGloss(float3 local, float3 p, float3 n) {
    float4 clip = mul(params.last_view_proj, float4(local + (view.eye.xyz - params.last_eye.xyz), 1));
    float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
    if (clip.w <= 0 || any(uv < 0) || any(uv >= 1)) return 0;
    float2 at = (uv * params.scene - 0.5 - float(params.factor / 2)) / float(params.factor);
    int2 base = int2(floor(at));
    float2 f = at - float2(base);
    float3 from = p - params.last_eye.xyz;
    float near = 0.005 * length(from) + 0.005;
    float4 sum = 0;
    for (uint k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        int2 q = clamp(base + o, int2(0), int2(params.size) - 1);
        float4 old = history.Load(int3(q + int2(GI_GLOSS, 0), 0));
        if (old.a <= 0) continue;
        float w = (o.x != 0 ? f.x : 1 - f.x) * (o.y != 0 ? f.y : 1 - f.y);
        w *= saturate(1.5 - abs(dot(lastRay(q) * old.a - from, n)) / near);
        sum += float4(w * old.rgb, w);
    }
    return float4(sum.rgb / max(sum.w, 1e-6), sum.w);
}

/// What a smooth surface mirrors at each gathered texel: one ray through the cells about it, whose light where it
/// lands is the last frame's picture if that shows the place, else what the cells keep; past them a cone. In a the distance,
/// below 0 on what does not mirror.
[shader("fragment")]
float4 fs_gloss(float4 position : SV_Position) : SV_Target {
    int2 gp = int2(position.xy);
    if (any(gp >= int2(params.size))) discard;
    int2 px = min(gp * int(params.factor) + int(params.factor) / 2, int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    // Never so: WebGPU's automatic layout leaves out what an entry point does not name, and this one takes the gather's group.
    if (params.factor == 0) return moments.Load(0) + horizons.Load(0) + probes[0] + looks[0];
    if (d <= 0) return float4(0, 0, 0, NO_SURFACE);
    float3 local = relativeAt(view, px, d);
    float dist = length(local);
    // What is too rough to mirror, and leaves and grass, take none of it (`answer` in shaders/lighting.slang).
    uint id = ids.Load(int3(px, 0));
    if (id >= VOXEL_BASE && id != TERRAIN_ID) return float4(0, 0, 0, -dist);
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        if (isLeaf(m) || (m.metallic_roughness_texture == 0 && m.roughness_factor > 0.55)) return float4(0, 0, 0, -dist);
    }
    float3 p = view.eye.xyz + local;
    float3 n = NORMAL(depth, view, px, local);
    float3 t, b;
    basis(n, t, b);
    float2 u = frac(float2(hash(uint2(px), 31), hash(uint2(px), 32)) + float(params.frame) * float2(0.7548777, 0.5698403));
    float s, c;
    sincos(2 * PI * u.y, s, c);
    float3 h = normalize(n + GLOSS_ALPHA * sqrt(u.x / (1.1 - u.x)) * (t * c + b * s));
    float3 r = reflect(local / dist, h);
    r = normalize(r + max(0.02 - dot(r, n), 0) * n);
    Kept kept;
    // Along the ray itself out of the cells the surface lies in, so that it does not start past the far side of a gap.
    float side = roomSide(rooms, p);
    float skip = min(0.35 / dot(r, n), 1.5) * side;
    float3 from = p + skip * r;
    RoomRay ray = traceRoom(kept, rooms, 0, from, r, true, sunLight(params));
    // What the picture shows to stand nearer than that is met first.
    for (uint i = 1; i <= 4; i++) {
        int2 at;
        if (sight(depth, view, local + 0.25 * float(i) * skip * r, at) != HIDDEN) continue;
        ray.light = roomLight(kept, rooms, p, n, -local / dist).rgb * (0.5 / PI);
        ray.kept = 0;
        ray.t = 0;
        break;
    }
    float3 light = ray.light;
    float reach = ray.t;
    if (ray.kept > 0.01) {
        Cells cells;
        Cone cone = march(cells, params, from + r * ray.t, r, 0.1, side > 0 ? 0.5 : finestSide(params, p), 0);
        light += ray.kept * (cone.light + cone.kept * openRadiance(params, r));
        reach += 30 * ray.kept;
    }
    if (params.history == 0) return float4(light, dist);
    if (ray.kept < 0.5) {
        float3 q = from + r * (ray.t + 0.5 * ROOM_SIDES[0]);
        float4 clip = mul(params.last_view_proj, float4(q - params.last_eye.xyz, 1));
        float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
        if (clip.w > 0 && all(uv > 0) && all(uv < 1)) {
            int2 last = int2(uv * params.scene);
            float expected = length(q - params.last_eye.xyz);
            float off = abs(abs(history.Load(int3(last / int(params.factor), 0)).a) - expected);
            float2 rim = min(uv, 1 - uv);
            // Nor the lit side of what it meets from behind, as a table from below.
            if (dot(decodeNormal(moments.Load(int3(last / int(params.factor), 0)).zw), r) < 0) light = lerp(light, last_lit.Load(int3(last, 0)).rgb, (1 - ray.kept) * (1 - smoothstep(0.12, 0.3, off)) * smoothstep(0, 0.05, min(rim.x, rim.y)));
        }
    }
    // A reflection moves with what it shows: it lies as far behind the surface as that lies before it. On a narrow bar there
    // is none kept there; what the place itself showed does then.
    float4 past = pastGloss(local * (1 + reach / dist), p, n);
    if (past.w < 0.24) {
        float4 here = pastGloss(local, p, n);
        past = float4(lerp(here.rgb, past.rgb, past.w / 0.24), max(here.w, past.w));
    }
    // One ray in many that meets the sun would show as a spot.
    float most = 4 * luminance(past.rgb) + rooms.shut;
    if (past.w > 0) light *= min(1, most / max(luminance(light), 1e-6));
    light = lerp(light, past.rgb, (1 - GLOSS_BLEND) * smoothstep(0, 0.24, past.w));
    return float4(light, dist);
}

[shader("vertex")]
float4 vs_gloss_filter(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * params.size + float2(GI_GLOSS, 0);
    return float4(2 * uv.x / GI_SIZE.x - 1, 1 - uv.y / GI_SIZE.y, 0, 1);
}

/// The reflections beside the light, each blended with its neighbours on the same surface.
[shader("fragment")]
float4 fs_gloss_filter(float4 position : SV_Position) : SV_Target {
    int2 i = int2(position.xy) - int2(GI_GLOSS, 0);
    if (any(i < 0) || any(i >= int2(params.size))) discard;
    float4 center = history.Load(int3(i, 0));
    if (center.a < 0) return center;
    float3 sum = 0;
    float total = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float4 v = history.Load(int3(clamp(i + int2(x, y), int2(0), int2(params.size) - 1), 0));
        float w = (2 - abs(x)) * (2 - abs(y)) * saturate(1 - abs(v.a - center.a) / (0.05 * center.a + 0.02));
        sum += w * v.rgb;
        total += w;
    }
    return float4(sum / max(total, 1e-4), center.a);
}
#endif
