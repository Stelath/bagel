// The bricks of cells that white water's parcels are counted into (src/render/surf.zig): RESET begins a frame's tally, NUMBER
// gives each place where one is wanted its own and says how much there is to clear and to fill, FILL works out of the counts
// how thick the water is in each cell, with the row of the neighbours' cells about it; before that HEAPS counts together what
// larger cells hold.
import shared;
import surf;

#ifdef RESET
RWStructuredBuffer<uint> tally;
[shader("compute")]
[numthreads(1,1,1)]
void cs_main() {
    tally[IDLE_WAS]=tally[IDLE];
    tally[IDLE]=0;
    tally[USED]=0;
    tally[CRESTS]=0;
}
#elif defined(NUMBER)
RWStructuredBuffer<uint> bricks;
RWStructuredBuffer<Atomic<uint>> tally;
RWStructuredBuffer<uint> places; // where each brick lies
[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    if(bricks[id.x]==0) return;
    uint n=tally[USED].add(1);
    if(n<BRICKS) places[n]=id.x;
    bricks[id.x]=n<BRICKS ? n+1 : 0;
}
#elif defined(ARGS)
RWStructuredBuffer<uint> tally;
[shader("compute")]
[numthreads(1,1,1)]
void cs_main() {
    uint used=min(tally[USED],BRICKS);
    uint4 groups=(used*uint4(HELD/4,HELD/8,8,RIMMED*RIMMED*RIMMED)+255)/256;
    [unroll] for(uint i=0;i<4;i++) { tally[CLEARS+3*i]=groups[i]; tally[CLEARS+3*i+1]=1; tally[CLEARS+3*i+2]=1; }
}
#elif defined(HEAPS)
ConstantBuffer<Surf> surf;
StructuredBuffer<int> push; // of eight cells together: how much, and three more
RWStructuredBuffer<float> heaps; // of each eighth of a brick, the share of the place that is water
[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    if(id.x>=BRICKS*8) return;
    uint3 at=2*uint3(id.x&1,(id.x>>1)&1,(id.x>>2)&1);
    float much=0;
    [unroll] for(uint k=0;k<8;k++) {
        uint3 c=at+uint3(k&1,(k>>1)&1,k>>2);
        much+=float(push[4*(id.x/8*HELD/8+c.x+4*(c.y+4*c.z))]);
    }
    heaps[id.x]=much/(COUNTED*HELD/8*surf.corner.w*surf.corner.w*surf.corner.w);
}
#else
ConstantBuffer<Surf> surf;
StructuredBuffer<uint> bricks;
StructuredBuffer<uint> places;
StructuredBuffer<uint> water;
StructuredBuffer<float> heaps;
[format("r32f")] WTexture3D<float> pool;

/// The share of the place about `q`, in cells from the corner, that is water, smoothly from heap to heap.
float about(float3 q,int side) {
    float3 h=q/(BRICK/2)-0.5;
    int3 from=int3(floor(h));
    float3 f=h-from;
    float sum=0;
    [unroll] for(uint k=0;k<8;k++) {
        int3 delta=int3(k&1,(k>>1)&1,k>>2), c=from+delta;
        float3 w=lerp(1-f,f,float3(delta));
        if(any(c<0) || any(c>=2*int3(side,TALL,side))) continue;
        uint n=bricks[brickAt(uint3(c)/2,side)];
        if(n>0) sum+=w.x*w.y*w.z*heaps[8*(n-1)+uint(c.x&1)+2*uint(c.y&1)+4*uint(c.z&1)];
    }
    return sum;
}
[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    const uint each=RIMMED*RIMMED*RIMMED;
    uint brick=id.x/each, k=id.x%each, side=uint(surf.eye.w);
    if(brick>=BRICKS) return;
    int3 texel=int3(k%RIMMED,k/RIMMED%RIMMED,k/(RIMMED*RIMMED));
    uint place=places[brick];
    int3 c=int3(place%side,place/(side*side),place/side%side)*BRICK+texel-1;
    float much=0;
    if(all(c>=0) && all(c<int3(side,TALL,side)*BRICK)) {
        uint n=bricks[brickAt(uint3(c)/BRICK,side)];
        if(n>0) much=float(water[(n-1)*HELD+withinBrick(uint3(c))]);
    }
    float cell=surf.corner.w, share=much/(COUNTED*cell*cell*cell);
    // Where there is no more than a lone parcel leaves it hangs together in threads and large drops, which cover less.
    float lone=parcelAt(surf,length(surf.corner.xyz+cell*(float3(c)+0.5)-surf.eye.xyz))/(cell*cell*cell);
    float cover=share*share*share/(share*share+lone*lone+1e-12);
    // Where parcels lie on all sides they stand for more than there are, and it is closed froth, a third of it water. Its
    // surface is as rough as they lie.
    float mean=about(float3(c)+0.5,int(side));
    cover=max(cover,0.3*smoothstep(0.004,0.012,mean)*smoothstep(0.012,0.028,0.55*mean+0.45*share));
    pool.Store(poolSlot(brick)*RIMMED+uint3(texel),cover);
}
#endif
