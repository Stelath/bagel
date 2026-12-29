// Shared coordinates of the river strip and the local spray volume. Distances in metres, time in seconds.
struct Basin {
    float4 rim; // xz, radius, crest
    float4 pool; // level, discharge speed, clock, dt
    float4 sun; // direction, reset
    float4 grid; // lots across, time to impact, cell width, liquid domain start angle
    float4 arc; // where the rim starts and how far it goes round from there, clockwise from above, in radians; zw the wind, metres a second
    float4 foam; // what light keeps of itself each time it is thrown on, in water full of air; w cubic metres over a metre of the rim a second
    float4 clear; // and in water that the fall has beaten none into yet; w 1 where the air is left to itself, or 0
    float4 weft; // the falling water's own cells: x where along the rim they are finest, in the jet's metres, y how many lie before it, z how many parcels there are, w how many pixels wide those are that it is marched through
    float4 weft_was; // xy the last frame's; z how many stretches of the rim shoot up water, each by itself, w which of every four pixels the spray is marched through where frames share a step, 0 to 3
    float4 bends[16]; // how far the rim stands out beyond its radius, metres, at 64 even steps along it
    float4 turn; // xy which of every four pixels the falling water is marched through this frame, zw how far the frame is drawn off its pixels
    float4x4 was; // the last frame's view, drawn on its pixels; all 0 for none
    float4 round_; // a step of the parcels, which some frames share: xy the cells it is counted into, as weft; z the clock it ends at, w how long it is
    float4 sight; // the first and the last of the cells along the rim that can be in sight while they are used: xy of those the step is counted into, zw of those that are there. The others are left as they were
    float4 take; // x how many frames share it, y which of them this is, z how long ago the falling water stood as its cells have it, w 1 where the spray is marched beside the falling water and has the last frame's
};
/// Which of every four pixels the spray is marched through this frame.
float2 quarter(Basin b) { uint i=uint(b.weft_was.w); return float2(i==1 || i==2,i==1 || i==3); }
struct Parcel {
    float4 at; // xyz, diameter in mm (negative for entrained air)
    float4 velocity; // xyz, remaining life
};
/// Water shot up from the foot (src/render/cascade.zig, `shots`): a head on a stem that stands on the pool.
struct Shot {
    float3 head;
    float wide; // from its middle to its face
    float3 root;
    float thick; // 0 for none
    float young, since, seed, up; // 1 until it comes apart and falling then; seconds since; where in the noise it has its form; metres a second
};
static const uint ALIVE = 4; // of those for each stretch at once
static const uint3 BOX = uint3(128,40,128);
static const uint GLASS = 128*40*128*5;
float2 radial(Basin b, float u) {
    float a = b.arc.x - b.arc.y*u;
    return float2(cos(a),sin(a));
}
/// How far from the middle the rim is at `u` along it, and beyond its ends as at them.
float lipAt(Basin b, float u) {
    float at = u>0.5+3.141593/b.arc.y ? 0 : saturate(u)*63; // nearer the start than the end
    int i = min(int(at),62);
    float f = at-i;
    float4 v;
    [unroll] for(int k=0;k<4;k++) { int j=clamp(i+k-1,0,63); v[k]=b.bends[j/4][j%4]; }
    return b.rim.z+v.y+0.5*f*(v.z-v.x+f*(2*v.x-5*v.y+4*v.z-v.w+f*(3*(v.y-v.z)+v.w-v.x)));
}
/// How far along the rim, 0 to 1, a place off its middle by `delta` is; past its end over 1.
float alongRim(Basin b, float2 delta) {
    return frac((b.arc.x-atan2(delta.y,delta.x))/6.283185)*6.283185/b.arc.y;
}
/// The same for a place `x` metres along the simulated liquid.
float alongJet(Basin b, float x) { return frac((x/b.rim.z+b.arc.x-b.grid.w)/6.283185)*6.283185/b.arc.y; }
float2 stripUv(float u, float row) {
    return float2(u,(row+0.5)/288);
}
float3 corner(Basin b) {
    return float3(b.rim.x,b.pool.x,b.rim.y)-float3(64,4,64)*b.grid.z;
}
float3 airUv(Basin b, float3 p) {
    return (p-corner(b))/(b.grid.z*float3(BOX));
}
/// How much the wind heaps the spray up at `offset` from the rim's middle: 0 where it blows away from the rim, up to 10 on the far side.
float heaped(Basin b, float2 offset) {
    return clamp(min(dot(offset,b.arc.zw)/max(length(offset),0.01),dot(offset,b.arc.zw)/50+1.5),0,10);
}
/// What a place in the spray is moved by each second to stay with its billows: they sink, and the wind takes them along.
float3 drifting(Basin b) { return float3(-0.2*b.arc.z,2.6,-0.2*b.arc.w); }
float4 rough(Texture2D<float4> noise, SamplerState wrap, float2 q) {
    float2 f = frac(q);
    return noise.SampleLevel(wrap,(floor(q)+f*f*(3-2*f)+0.5)/256,0)-0.5;
}
/// sky.slang's billows, from a table of their own (src/render/clouds.zig, `heaps`): four slices a texel, so that one read has the two about `p`.
float billow(Texture2D<float4> heaps, SamplerState linearClamp, float3 p) {
    float z=frac(p.y)*36, slice=min(floor(z),35), three=floor(slice/3), at=slice-3*three;
    float4 v=heaps.SampleLevel(linearClamp,(float2(fmod(three,4),floor(three/4))*42+1+frac(p.xz)*40)/float2(168,126),0);
    return lerp(at<1 ? v.x : at<2 ? v.y : v.z,at<1 ? v.y : at<2 ? v.z : v.w,z-slice);
}
float4 eddy(Texture2D<float4> noise, SamplerState wrap, float3 q) {
    float2 uv = q.xy + floor(q.z)*float2(37,17);
    float f = frac(q.z);
    return lerp(rough(noise,wrap,uv),rough(noise,wrap,uv+float2(37,17)),f*f*(3-2*f));
}
float3 sheetPoint(Basin b, float u, float age, float4 field) {
    float2 dir = radial(b,u);
    float r = lipAt(b,u) - age*field.y - field.z;
    float y = b.rim.w - 4.905*age*age + (field.x-1)*0.42/(1+age);
    return float3(b.rim.x+r*dir.x,y,b.rim.y+r*dir.y);
}

// Narrow liquid domain unwrapped along the rim. Axes are arc length, down and inward, in metres.
// shortcut: the water leaves towards the middle, not square to a rim that slants; where it slants by more than some 30
// degrees, unwrap it along the rim's own line.
static const uint3 JET = uint3(384,112,56);
float spacing(Basin b) {
    return max(0.16,max((b.rim.w-b.pool.x)/96, b.pool.y*b.grid.y/34));
}
float3 toJet(Basin b, float3 p) {
    float2 delta=p.xz-b.rim.xy;
    float a=b.grid.w-atan2(delta.y,delta.x);
    a-=6.283185*round(a/6.283185);
    return float3(a*b.rim.z,b.rim.w-p.y,lipAt(b,alongRim(b,delta))-length(delta));
}
float3 jetUv(Basin b,float3 p) {
    return (p/spacing(b)+float3(0,6,5))/float3(JET);
}
float3 fromJet(Basin b,float3 q) {
    float a=b.grid.w-q.x/b.rim.z;
    float2 xz=b.rim.xy+(lipAt(b,alongJet(b,q.x))-q.z)*float2(cos(a),sin(a));
    return float3(xz.x,b.rim.w-q.y,xz.y);
}
uint jetIndex(uint3 c) { return c.x+JET.x*(c.y+JET.y*c.z); }
uint3 jetCell(uint i) { return uint3(i%JET.x,(i/JET.x)%JET.y,i/(JET.x*JET.y)); }

// Both the unresolved channels and the resolved jets see the same irregular rock shelves at release.
float2 shelf(Texture2D<float4> noise, SamplerState wrap, float arc) {
    float shoulder=rough(noise,wrap,float2(arc*0.18,9)).y;
    float ridge=rough(noise,wrap,float2(arc*0.55+shoulder,18)).z;
    float rill=rough(noise,wrap,float2(arc*1.26+ridge,21)).x;
    return float2(0.88*shoulder+0.73*ridge+0.34*rill,ridge+0.37*rill);
}

/// Seconds since the water at `q` left the lip.
float fallen(float3 q) { return sqrt(max(q.y,0)/4.905); }

// The cells that the falling water's parcels are counted into (shaders/cascadeparcel.slang). They lie along the sheet that
// water thrown from the lip at the river's speed makes: across the rim finest next to the eye and wider with distance, down
// it closer where it still falls slowly, and through it spreading as it does.
static const uint3 WEAVE = uint3(3072,360,80);
static const uint WOVEN=WEAVE.x*WEAVE.y*WEAVE.z;
static const float FINEST = 0.06; // metres
static const float WIDENS = 860; // how many cells from the finest they are half as wide again
static const float BEFORE=33; // how many lie behind the sheet
/// What a cubic metre of water counts for.
static const float COUNTED=16777216;
/// Water above the crest still has cells, up to here.
static const float ABOVE=1.5;
/// How many of the parcels are worked on as one stretch of the rim.
static const uint STRETCH = 65536;
/// What a metre of the drops dims that the air has torn off, where one of its cells were all water and has hardly begun to fall: they are small, and so many.
static const float TORN=900;
/// The texel that thread `within` of lot `lot` works on, eight by eight to a lot: rays side by side meet the same water, and wait less for each other. It may
/// lie outside `size`.
uint2 tiled(uint lot,uint within,uint2 size) { uint wide=(size.x+7)/8; return 8*uint2(lot%wide,lot/wide)+uint2(within%8,within/8); }
/// The cell of a grid that thread `within` of lot `lot` works on, where a lot has a block of them: neighbours all round read much the same.
uint3 blocked(uint lot,uint within,uint3 block,uint3 size) {
    uint3 n=size/block;
    return block*uint3(lot%n.x,lot/n.x%n.y,lot/(n.x*n.y))+uint3(within%block.x,within/block.x%block.y,within/(block.x*block.y));
}
float weaveRow(Basin b) { return (sqrt(b.rim.w-b.pool.x+2*ABOVE)-sqrt(ABOVE))/float(WEAVE.y); }
/// How thick a cell is.
float weaveDeep(float3 q) { return 0.04*(1+0.75*fallen(q)); }
float3 weaveSize(Basin b,float4 weft,float3 q) {
    float off=(q.x-weft.x)/(FINEST*WIDENS);
    return float3(FINEST*sqrt(1+off*off),2*sqrt(max(q.y,-ABOVE)+2*ABOVE)*weaveRow(b),weaveDeep(q));
}
/// Where `q` lies among the cells; cell i goes from i to i+1.
float3 weaveAt(Basin b,float4 weft,float3 q) {
    float off=(q.x-weft.x)/(FINEST*WIDENS);
    return float3(weft.y+WIDENS*sign(off)*log(abs(off)+sqrt(1+off*off)),
        (sqrt(max(q.y,-ABOVE)+2*ABOVE)-sqrt(ABOVE))/weaveRow(b),
        BEFORE+(q.z-b.pool.y*fallen(q))/weaveDeep(q));
}
/// How many of the parcels' `lots` the frames before `take` of the `takes` that share a step have: src/render/weave.zig, `begun`.
uint begun(uint lots,uint take,uint takes) { return uint(max(0,int(5*take*lots/(4*takes))-int(lots/4))); }
uint weaveIndex(uint3 c) { return c.x+WEAVE.x*(c.y+WEAVE.y*c.z); }
/// The lip's shelves of rock at a place along it, wide ones, steps on them and rills on those.
void ledges(Texture2D<float4> noise,SamplerState wrap,float along,out float4 shelves,out float4 steps,out float4 rills) {
    shelves=rough(noise,wrap,float2(along/7.3,61));
    steps=rough(noise,wrap,float2(along/2.1+shelves.x,83));
    rills=rough(noise,wrap,float2(along/0.7+steps.x,97));
}
/// How smooth the water leaves them, 0 to 1: so it stays whole and clear for longer, and hangs green between the white strands.
float calm(float4 shelves,float4 steps,float4 rills) { float a=saturate(0.45+1.8*(0.5*shelves.w+steps.x+0.7*rills.w)); return a*a; }
