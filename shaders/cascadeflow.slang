// The upper river, free flight in travel-time coordinates, then water spreading out from impact.
// In flight xy are the depth and speed at release. Conservation of flux gives the thickness downstream.
import cascade;
ConstantBuffer<Basin> b;
Texture2D<float4> old;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture3D<float4> air;
RWStructuredBuffer<uint> deposit;
[format("rgba16f")] WTexture2D<float4> river;
Texture2D<float4> waves;

float4 sampleRow(float u, float row) {
    return old.SampleLevel(linearClamp,stripUv(u,row),0);
}
float4 neighbour(int2 c) {
    return old.Load(int3(clamp(c,int2(0,0),int2(1023,31)),0));
}
float4 evolve(int2 c) {
    float dt = b.pool.w;
    float u = (c.x+0.5)/1024;
    float arc = u*b.arc.y*b.rim.z;
    bool start = b.sun.w>0;
    // Coalescing drops on the front element. Gravity drains larger beads faster.
    if (c.y>=224) {
        if (c.x>=128) return 0;
        uint i = GLASS+(c.y-224)*128+c.x;
        float hit = start ? 0 : float(deposit[i])*0.001;
        deposit[i]=0;
        if(start) return 0;
        float2 uv = (float2(c)+0.5)/float2(1024,288);
        float h = old.Load(int3(c,0)).x;
        float a = old.Load(int3(c.x,max(224,c.y-1),0)).x;
        float2 d = float2(1.0/1024,0);
        float l = old.SampleLevel(linearClamp,uv-d,0).x;
        float r = old.SampleLevel(linearClamp,uv+d,0).x;
        h += hit + dt*(6*(a*saturate(a)-h*saturate(h))+1.5*(l+r-2*h)-0.45*h);
        return float4(clamp(h,0,3),r-l,a-h,0);
    }
    float2 channel=shelf(noise,wrap,arc);
    float bed=channel.x;
    float t = b.pool.z;
    if(c.y<32) {
        // Hydrostatic pressure gradient over the uneven bed, with semi-Lagrangian velocity advection.
        float2 cell = float2(b.arc.y*b.rim.z/1024,0.45);
        float2 p = float2(arc,c.y*cell.y-t*b.pool.y);
        float4 n = rough(noise,wrap,p*0.44) + 0.45*rough(noise,wrap,p*1.15);
        float4 surface=waves.SampleLevel(wrap,p*0.2,0);
        float4 inflow=float4(max(0.14,1-bed+0.26*n.x+0.27*surface.x),b.pool.y+0.7*n.y-0.65*bed,
                             0.56*n.z+0.09*surface.z,bed);
        if(start || c.y==0) return inflow;
        float4 v = neighbour(c);
        float4 left = neighbour(c-int2(1,0)), right = neighbour(c+int2(1,0));
        float4 ahead = neighbour(c+int2(0,1)), behind = neighbour(c-int2(0,1));
        float4 dx = (right-left)/(2*cell.x), dy = (ahead-behind)/(2*cell.y);
        float4 adv = sampleRow(u-dt*v.z/(cell.x*1024),max(0,c.y-dt*v.y/cell.y));
        adv.x *= 1-clamp(dt*(dx.z+dy.y),-0.1,0.1);
        adv.yz -= dt*9.81*float2(dy.x+dy.w,dx.x+dx.w);
        adv.xyz = lerp(adv.xyz,0.25*(left+right+ahead+behind).xyz,min(dt*9,0.45));
        adv.xyz = lerp(adv.xyz,inflow.xyz,dt*2.4);
        return float4(clamp(adv.xyz,float3(0.12,1,-2),float3(2.3,10,2)),bed);
    }
    if(c.y<160) {
        float age = (c.y-32)*b.grid.y/127;
        float4 n = rough(noise,wrap,float2(arc*0.68,(age-t)*2.7));
        float4 p = float4(1-bed+0.2*n.x,b.pool.y-0.65*bed+0.55*n.y,0.14*n.z,0.04);
        if(!start) {
            float4 lip = sampleRow(u,31);
            float4 incoming=float4(lip.x,max(1,lip.y+0.92*channel.y),lip.z*0.16+0.25*channel.x,0.035+0.11*abs(lip.z));
            p = age<=dt ? incoming : sampleRow(u,32+(age-dt)*127/b.grid.y);
        }
        // Shear entrains bubbles. The speed ratio is also the longitudinal stretch.
        float stretch = length(float2(p.y,9.81*age))/max(p.y,1);
        float2 q=float2(arc,(age-t)*b.pool.y);
        float breaker=abs(waves.SampleLevel(wrap,q/5,0).z);
        float rate=0.065+0.12*(stretch-1)+0.27*abs(n.z)+0.28*max(0,bed)+0.064*breaker;
        float step = start ? age : min(age,dt);
        p.w = 1-(1-p.w)*exp(-rate*step);
        p.z = clamp(p.z+step*n.z*0.32,-0.65,0.65);
        return p;
    }
    // Surface height, radial speed, bubbles and wet foam. The return current is in the submerged grid.
    float dist = (c.y-160)*0.9;
    float4 jet = start ? float4(1-bed,b.pool.y,0,0.5) : sampleRow(u,159);
    float r = lipAt(b,u)-b.grid.y*jet.y-dist;
    float2 xz = b.rim.xy + r*radial(b,u);
    float4 below = air.SampleLevel(linearClamp,airUv(b,float3(xz.x,b.pool.x-0.6*b.grid.z,xz.y)),0);
    float power = jet.x*jet.y/b.pool.y;
    float impact = exp(-dist*dist*0.06)*power;
    float4 n = rough(noise,wrap,float2(arc,dist-4*t)*0.33);
    float velocity = 3.4*power*exp(-dist*0.085) + n.y-dot(below.xz,radial(b,u))*0.18;
    if(start) return float4(n.z*0.3,velocity,impact,power*exp(-0.13*dist));
    float4 s = sampleRow(u+0.001*n.x*dt,clamp(c.y-velocity*dt/0.9,160,223));
    float4 back = sampleRow(u,max(160,c.y-1)), front = sampleRow(u,min(223,c.y+1));
    s.x += dt*(2*(back.y-front.y)+2*n.z+0.2*below.y-2*s.x);
    s.y += dt*(5.45*(back.x-front.x)+3*(velocity-s.y));
    s.xy = lerp(s.xy,(back.xy+front.xy)*0.5,dt*6);
    float rise=(0.85+0.5*abs(below.y))*s.z;
    float drainage=s.w*(0.28+0.32*s.w);
    s.z+=dt*(1.75*impact+below.w-rise-0.23*s.z);
    s.w+=dt*(rise-drainage);
    return clamp(s,float4(-1,-2,0,0),float4(1,8,3,3));
}

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint2 c = uint2(id.x%1024,id.x/1024);
    river.Store(c,evolve(int2(c)));
}
