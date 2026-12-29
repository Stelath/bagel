// Live water (src/render/live.zig): a square window of water near the eye that moves by the shallow water equations.
// What shaders/livestep.slang makes of it, as whatever draws water reads it. No globals.

/// Metres a side of the window. Mirrored in src/render/live.zig.
static const float LIVE_WINDOW = 64;
/// Seconds after the water has gone for its film to drain away, and for the ground to dry.
static const float LIVE_DRAIN = 7;
static const float LIVE_DRY = 120;
/// Below this depth the solver damps motion and the surface drains into the film.
static const float LIVE_THIN = 0.004;

/// Keep dry cells below the terrain even where its triangles cut across the bed, and those deeper with no water `about`
/// them, the deepest of the cells beside them: far off the triangles are coarser.
float drawnDepth(float h, float about) {
    return h - 0.012 * (1 - smoothstep(0, LIVE_THIN, h)) - 0.04 * (1 - smoothstep(0, LIVE_THIN, max(h, about)));
}

/// The shallow tail of a numerical front must not wet sand ahead of the visible sheet.
float coveredBy(float h) {
    return smoothstep(LIVE_THIN, 2 * LIVE_THIN, h);
}

/// Deeper water moves as if it were this deep, metres: longer waves than a wind sea's would feel the bottom there, and
/// they would cross more than half a cell a step, past which the steps blow up. Mirrored in src/render/live.zig and
/// src/audio/shore.zig.
static const float LIVE_DEEPEST = 2.5;

/// Mirrored by `live.Cell` in src/render/live.zig. A buffer of `Live.cells` holds the steps taken this frame past the last, in h.
struct LiveCell {
    float h; // metres of water
    float qx; // that times its speed along x and z
    float qz;
    float foam; // share of its surface that is white
    float film; // 1 under water, then what is left of the film it leaves
    float damp; // likewise of the damp in the ground
    float air; // how full of bubbles a breaking crest has beaten it, 0 to 1
    float curl; // how long the crest here has been breaking, in throws of its lip
    float2 way; // metres along x and z that it has come, less what it has forgotten: what rides on it is drawn from there
    float2 net_a; // likewise since each of two resets, which take turns (`netShare`): what is drawn on the water is never torn far
    float2 net_b;
};

/// Seconds between a net's resets.
static const float NET_LASTS = 2.5;

/// How much of `LiveCell.net_a` shows at `t`, the rest being `net_b`: neither does while it is reset. `apart`,
/// from 0 to 1, lets places change over at different times.
float netShare(float t, float apart) {
    float since = frac(t / NET_LASTS);
    return smoothstep(0.17, 0.33, min(since, 1 - since) + 0.2 * (apart - 0.5));
}

/// Likewise where the sea throws white water (`lively` is 2), whose froth has soft lumps as wide as an arm is long: that
/// they change would be seen, so they last longer, and change slowly.
static const float FROTH_LASTS = 4.5;
float frothShare(float t, float apart) {
    float since = frac(t / FROTH_LASTS);
    return smoothstep(0.1, 0.4, min(since, 1 - since) + 0.1 * (apart - 0.5));
}

/// Continue both drift fields from the wet sample to the shading point, using the same slopes as the texture stretch.
float4 foamDisplacement(float4 wet, float4 across, float4 along, float2 offset, float spacing) {
    return wet + (offset.x * across + offset.y * along) / spacing;
}

/// Motion relative to a breaking front. The top runs ahead, the bottom returns, and each follows its own slope.
float3 rollTurn(float2 heights, float2 way, float y, float rise, float thins, float3 churn) {
    float speed = sqrt(9.81 * heights.y) * saturate(heights.x / max(0.3 * heights.y, 1e-5));
    float shear = 2 * y - 1;
    return speed * (float3(shear * way.x, shear * rise + y * y * thins, shear * way.y) + churn);
}

/// A fleck of foam (shaders/livefoam.slang). Mirrored by `live.Fleck` in src/render/live.zig.
struct Fleck {
    float2 at; // world x and z
    float life; // seconds it has left among others; below 0 for none
    float age; // seconds at the surface, negative while a bubble is rising
};

/// A fleck of white water surfaces over a quarter second, then drains from five layers to one.
float2 fleckLayers(float age) {
    float risen = smoothstep(0, 0.25, age);
    return float2(1 - risen, risen * (1 + 4 * exp(-max(age, 0) / 2)));
}

/// A clump of drops in the air (shaders/livespray.slang). Mirrored by `live.Clump` in src/render/live.zig.
struct Clump {
    float3 at; // in the world
    float age; // seconds it has flown, negative on landing in water, 0 for none
    float3 velocity;
    float size; // half its width in metres as it leaves the water
};

/// Seconds a clump flies at most.
static const float SPRAY_LASTS = 1.4;

/// Mirrored by `live.Uniform` in src/render/live.zig.
struct Live {
    float2 corner; // world x and z of the window's corner
    float cell; // metres a cell
    float step; // seconds a step
    int2 shift; // cells the window has moved since the step before this frame's first
    uint fresh; // 1 when nothing came before this frame's first step
    float on; // 0 when it is not to be drawn
    float4 map; // `Sea.map`
    float4 shore; // `Sea.shore` at this frame's first step
    float level; // what the still water's levels are measured from
    uint pours; // how many of `pour` there are
    float tide; // `Sea.tile.z`
    uint posts; // how many of `post` there are
    uint lively; // 1 when the sea there may break: `held`, the foam and `live_way` are kept; 2 when it throws white water (`Settings.parcels`)
    uint side; // cells a side
    float2 wind; // metres a second along x and z
    uint foam_side; // texels a side of the foam's map
    uint flecks; // how many there may be of these
    uint clumps;
    uint cells; // `side` times itself
    float4 pour[32]; // where water falls in: x and z, its radius, and the metres of water its weight comes to
    float4 post[32]; // what stands in the water: x and z, and its radius
};

/// Where the cell `c` is among those of a window of `side` a side.
uint liveAt(int2 c, uint side) {
    return uint(c.y) * side + uint(c.x);
}

/// Seconds a breaking crest takes to throw its lip over and land it.
static const float LIVE_THROW = 0.5;
/// The same where the sea throws white water: as long as water falls from a crest 1.6 swells over its trough, as high as they break.
float throwLasts(Live live) {
    return live.lively == 2 ? clamp(sqrt(2 * 1.6 * live.shore.z / 9.81), 0.2, 2 * LIVE_THROW) : LIVE_THROW;
}

/// The bed's height where a post stands, metres: past any wave.
static const float LIVE_POST = 1000;

/// How much of the water at `xz` is the window's: all but near its sides, where it runs into the water around it.
float liveShare(Live live, float2 xz) {
    float2 q = (xz - live.corner) / live.cell;
    float side = min(min(q.x, q.y), float(live.side) - max(q.x, q.y));
    return live.on * smoothstep(8, 28, side);
}

/// Seconds the sea is drawn ahead of its own flow: crests, which run faster than the troughs before them, lean over and
/// their fronts stand up, as a height for every place cannot.
static const float LIVE_LEAN = 0.2;

/// How far from its cell water that is `deep` metres deep and moves at `flow` is drawn.
float2 liveLean(float2 flow, float deep, float cell) {
    // Opposing currents must not fold a cell over its neighbour. Only the breaking lip may overturn.
    float2 shift = LIVE_LEAN * smoothstep(0.03, 0.15, deep) * flow;
    float limit = 0.34 * cell;
    return shift * (limit * rsqrt(limit * limit + dot(shift, shift)));
}

float2 liveUv(Live live, float2 xz) {
    return (xz - live.corner) / LIVE_WINDOW;
}
