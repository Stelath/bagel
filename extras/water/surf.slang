import shared;

static const uint BRICK = 8;
static const uint HELD=BRICK*BRICK*BRICK;
static const uint RIMMED=BRICK+2;
static const float COUNTED=1e9;
static const uint3 POOL = uint3(128, 32, 32);
static const uint BRICKS=POOL.x*POOL.y*POOL.z;
static const uint TALL = 48;
static const uint BLOCK = 8;
static const uint USED=0, CRESTS=1, IDLE=2, IDLE_WAS=3, CLEARS=4, SLOTS = 16;
static const float FILLED=0.04;

struct Surf {
    float4 corner;
    float4 clock;
    float4 eye;
    float4 drops;
};

struct Flying {
    float4 at;
    float4 velocity;
};

uint brickAt(uint3 c,uint side) { return c.x+side*(c.z+side*c.y); }
uint blockOf(uint3 c,uint side) { return side*side*TALL+brickAt(c/BLOCK,side/BLOCK); }
uint withinBrick(uint3 c) { c%=BRICK; return c.x+BRICK*(c.y+BRICK*c.z); }
uint3 poolSlot(uint brick) { return uint3(brick%POOL.x,brick/POOL.x%POOL.y,brick/(POOL.x*POOL.y)); }

float parcelAt(Surf surf,float away) { return surf.clock.z*clamp(away*away/25,0.2,100); }
