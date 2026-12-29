// White water over the live water (src/render/surf.zig): parcels that a breaking crest throws and that tumble before it, each
// flying by itself, counted into cells that exist only where there are any: bricks of BRICK cells a side, one or
// two to a cell of the live water. Shared coordinates; no globals.
import shared;

/// Cells a side of a brick, and with the row of its neighbours' about it that a filtered look needs.
static const uint BRICK = 8;
static const uint HELD=BRICK*BRICK*BRICK;
static const uint RIMMED=BRICK+2;
/// What a cubic metre of water counts for.
static const float COUNTED=1e9;
/// How many bricks there may be, and how they lie in their texture.
static const uint3 POOL = uint3(128, 32, 32);
static const uint BRICKS=POOL.x*POOL.y*POOL.z;
/// Bricks upwards in the window.
static const uint TALL = 48;
/// Bricks a side of a block. Whether any brick in one is wanted is told behind the bricks themselves, so that a sightline crosses empty air fast.
static const uint BLOCK = 8;
/// Slots of `tally`: bricks in use, crests that throw, parcels at rest; then three arguments for each indirect dispatch.
static const uint USED=0, CRESTS=1, IDLE=2, IDLE_WAS=3, CLEARS=4, SLOTS = 16;
/// The share of the place that is water in the roll before a wave: as much as closes it.
static const float FILLED=0.04;

/// Mirrored by `Uniform` in src/render/surf.zig.
struct Surf {
    float4 corner; // the bricks' corner in the world, and metres across a cell
    float4 clock; // seconds, seconds since the last frame, cubic metres in a parcel five metres off, how many parcels
    float4 eye; // and how many bricks a side of the window is
    float4 drops; // x half the width of the drops that white water is torn into, metres; y how fast it dies, 1 / s
};

/// Mirrored by `parcel_bytes` in src/render/surf.zig.
struct Flying {
    float4 at; // in the world, and how much water, cubic metres
    float4 velocity; // and seconds since it was thrown, 0 for one at rest
};

uint brickAt(uint3 c,uint side) { return c.x+side*(c.z+side*c.y); }
/// Where it is told of the block that brick `c` lies in.
uint blockOf(uint3 c,uint side) { return side*side*TALL+brickAt(c/BLOCK,side/BLOCK); }
/// Which cell of a brick `c` is, counted over all of them.
uint withinBrick(uint3 c) { c%=BRICK; return c.x+BRICK*(c.y+BRICK*c.z); }
uint3 poolSlot(uint brick) { return uint3(brick%POOL.x,brick/POOL.x%POOL.y,brick/(POOL.x*POOL.y)); }

/// Cubic metres of water in a parcel born `away` metres from the eye: those far off are larger, so that there are about as many
/// to a pixel.
float parcelAt(Surf surf,float away) { return surf.clock.z*clamp(away*away/25,0.2,100); }
