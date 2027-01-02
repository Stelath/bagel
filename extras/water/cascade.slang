struct Basin {
    float4 rim;
    float4 pool;
    float4 sun;
    float4 grid;
    float4 arc;
    float4 foam;
    float4 clear;
    float4 weft;
    float2 weft_was;
    float shot_stretches;
    float spray_quarter;
    float4 bends[16];
    float4 turn;
    float4x4 was;
    float2 lap_weft;
    float lap_ends;
    float lap_lasts;
    float2 sight_counted;
    float2 sight_standing;
    float takes;
    float take;
    float cells_age;
    float spray_beside;
};
float2 quarter(Basin b) { uint i=uint(b.spray_quarter); return float2(i==1 || i==2,i==1 || i==3); }
struct Parcel {
    float4 at;
    float4 velocity;
};
struct Shot {
    float3 head;
    float wide;
    float3 root;
    float thick;
    float whole, since_apart, seed, _pad;
};
static const uint STRETCH_SHOTS = 4;
int lastShotOfStretch(int i) { return i|(int(STRETCH_SHOTS)-1); }
static const uint3 BOX = uint3(128,40,128);
static const uint GLASS = 128*40*128*5;
float2 radial(Basin b, float u) {
    float a = b.arc.x - b.arc.y*u;
    return float2(cos(a),sin(a));
}
float lipAt(Basin b, float u) {
    float at = u>0.5+3.141593/b.arc.y ? 0 : saturate(u)*63;
    int i = min(int(at),62);
    float f = at-i;
    float4 v;
    [unroll] for(int k=0;k<4;k++) { int j=clamp(i+k-1,0,63); v[k]=b.bends[j/4][j%4]; }
    return b.rim.z+v.y+0.5*f*(v.z-v.x+f*(2*v.x-5*v.y+4*v.z-v.w+f*(3*(v.y-v.z)+v.w-v.x)));
}
float alongRim(Basin b, float2 delta) {
    return frac((b.arc.x-atan2(delta.y,delta.x))/6.283185)*6.283185/b.arc.y;
}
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
float heaped(Basin b, float2 offset) {
    return clamp(min(dot(offset,b.arc.zw)/max(length(offset),0.01),dot(offset,b.arc.zw)/50+1.5),0,10);
}
float3 drifting(Basin b) { return float3(-0.2*b.arc.z,2.6,-0.2*b.arc.w); }
float4 rough(Texture2D<float4> noise, SamplerState wrap, float2 q) {
    float2 f = frac(q);
    return noise.SampleLevel(wrap,(floor(q)+f*f*(3-2*f)+0.5)/256,0)-0.5;
}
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

float2 shelf(Texture2D<float4> noise, SamplerState wrap, float arc) {
    float shoulder=rough(noise,wrap,float2(arc*0.18,9)).y;
    float ridge=rough(noise,wrap,float2(arc*0.55+shoulder,18)).z;
    float rill=rough(noise,wrap,float2(arc*1.26+ridge,21)).x;
    return float2(0.88*shoulder+0.73*ridge+0.34*rill,ridge+0.37*rill);
}

float fallen(float3 q) { return sqrt(max(q.y,0)/4.905); }

static const uint3 WEAVE = uint3(3072,360,80);
static const uint WOVEN=WEAVE.x*WEAVE.y*WEAVE.z;
static const float FINEST = 0.06;
static const float WIDENS = 860;
static const float BEFORE=33;
static const float COUNTED=16777216;
static const float ABOVE=1.5;
static const uint STRETCH_PARCELS = 65536;
static const float TORN_DIMS_A_METRE=900;
uint2 tiled(uint lot,uint within,uint2 size) { uint wide=(size.x+7)/8; return 8*uint2(lot%wide,lot/wide)+uint2(within%8,within/8); }
uint3 blocked(uint lot,uint within,uint3 block,uint3 size) {
    uint3 n=size/block;
    return block*uint3(lot%n.x,lot/n.x%n.y,lot/(n.x*n.y))+uint3(within%block.x,within/block.x%block.y,within/(block.x*block.y));
}
float weaveRow(Basin b) { return (sqrt(b.rim.w-b.pool.x+2*ABOVE)-sqrt(ABOVE))/float(WEAVE.y); }
float weaveDeep(float3 q) { return 0.04*(1+0.75*fallen(q)); }
float3 weaveSize(Basin b,float2 weft,float3 q) {
    float off=(q.x-weft.x)/(FINEST*WIDENS);
    return float3(FINEST*sqrt(1+off*off),2*sqrt(max(q.y,-ABOVE)+2*ABOVE)*weaveRow(b),weaveDeep(q));
}
float3 weaveAt(Basin b,float2 weft,float3 q) {
    float off=(q.x-weft.x)/(FINEST*WIDENS);
    return float3(weft.y+WIDENS*sign(off)*log(abs(off)+sqrt(1+off*off)),
        (sqrt(max(q.y,-ABOVE)+2*ABOVE)-sqrt(ABOVE))/weaveRow(b),
        BEFORE+(q.z-b.pool.y*fallen(q))/weaveDeep(q));
}
uint begun(uint lots,uint take,uint takes) { return uint(max(0,int(5*take*lots/(4*takes))-int(lots/4))); }
uint weaveIndex(uint3 c) { return c.x+WEAVE.x*(c.y+WEAVE.y*c.z); }
void ledges(Texture2D<float4> noise,SamplerState wrap,float along,out float4 shelves,out float4 steps,out float4 rills) {
    shelves=rough(noise,wrap,float2(along/7.3,61));
    steps=rough(noise,wrap,float2(along/2.1+shelves.x,83));
    rills=rough(noise,wrap,float2(along/0.7+steps.x,97));
}
float calm(float4 shelves,float4 steps,float4 rills) { float a=saturate(0.45+1.8*(0.5*shelves.w+steps.x+0.7*rills.w)); return a*a; }
