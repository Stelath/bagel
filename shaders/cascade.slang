// Shared coordinates of the river strip and the local spray volume. Distances in metres, time in seconds.
struct Basin {
    float4 rim; // xz, radius, crest
    float4 pool; // level, discharge speed, clock, dt
    float4 sun; // direction, reset
    float4 grid; // lots across, time to impact, cell width, liquid domain start angle
    float4 arc; // where the rim starts and how far it goes round from there, clockwise from above, in radians; zw the wind, metres a second
    float4 foam; // what light keeps of itself each time it is thrown on, in water full of air
    float4 clear; // and in water that the fall has beaten none into yet
    float4 bends[16]; // how far the rim stands out beyond its radius, metres, at 64 even steps along it
    float4 turn; // xy which of every four pixels the falling water is marched through this frame, zw how far the frame is drawn off its pixels
    float4x4 was; // the last frame's view, drawn on its pixels; all 0 for none
};
struct Parcel {
    float4 at; // xyz, diameter in mm (negative for entrained air)
    float4 velocity; // xyz, remaining life
};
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
/// What a place in the spray is moved by each second to stay with its billows: they rise, and the wind takes them along.
float3 drifting(Basin b) { return float3(-0.2*b.arc.z,-1.8,-0.2*b.arc.w); }
float4 rough(Texture2D<float4> noise, SamplerState wrap, float2 q) {
    float2 f = frac(q);
    return noise.SampleLevel(wrap,(floor(q)+f*f*(3-2*f)+0.5)/256,0)-0.5;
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
