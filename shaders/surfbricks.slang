// The bricks of cells that white water's parcels are counted into (src/render/surf.zig): RESET begins a frame's tally, NUMBER
// gives each place where one is wanted its own and says how much there is to clear and to fill, FILL works out of the counts
// how much of each cell is water, with the row of the neighbours' cells about it.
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
    uint3 groups=(used*uint3(HELD/4,HELD/8,RIMMED*RIMMED*RIMMED)+255)/256;
    [unroll] for(uint i=0;i<3;i++) { tally[CLEARS+3*i]=groups[i]; tally[CLEARS+3*i+1]=1; tally[CLEARS+3*i+2]=1; }
}
#else
ConstantBuffer<Surf> surf;
StructuredBuffer<uint> bricks;
StructuredBuffer<uint> places;
StructuredBuffer<uint> water;
[format("r32f")] WTexture3D<float> pool;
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
    pool.Store(poolSlot(brick)*RIMMED+uint3(texel),much/(COUNTED*surf.corner.w*surf.corner.w*surf.corner.w));
}
#endif
