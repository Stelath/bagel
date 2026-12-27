// xyz velocity; w suspended mist above the water and entrained air below. The lower four slices form the
// local particle-in-cell impact layer. flowpress projects both velocities before the next step.
import cascade;
ConstantBuffer<Basin> b;
Texture3D<float4> air;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
RWStructuredBuffer<uint> deposit;
[format("rgba16f")] WTexture3D<float4> next;
[format("rgba16f")] WTexture3D<float4> light;

float4 was(float3 p) {
    return air.SampleLevel(linearClamp,airUv(b,p),0);
}

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint3 c = uint3(id.x%128,(id.x/128)%40,id.x/5120);
    float3 p = corner(b)+(float3(c)+0.5)*b.grid.z;
    float2 offset = p.xz-b.rim.xy;
    float radius=length(offset);
    float2 dir = offset/max(radius,0.01);
    float lip=lipAt(b,alongRim(b,offset));
    float d=lip-b.grid.y*b.pool.y-radius;
    float h=p.y-b.pool.x;
    float high=b.rim.w-b.pool.x;
    bool start=b.sun.w>0;
    float dt=b.pool.w;
    // Where the rim ends, so does its spray.
    float along=frac((b.arc.x-atan2(dir.y,dir.x))/6.283185)*6.283185;
    float wall=1-smoothstep(0,0.3,along>b.arc.y ? min(along-b.arc.y,6.283185-along) : 0);
    float hit=exp(-d*d/28)*wall;
    float t=b.pool.z;
    float3 q=p+drifting(b)*t;
    float4 n=eddy(noise,wrap,q*0.096);
    float4 m=eddy(noise,wrap,q*0.205+1.2*n.xyz);
    // Entrain air down the face, turn it outwards at the pool and roll the margins around that jet.
    float fall=max(high-h,0);
    float gap=lip-radius-b.pool.y*sqrt(2*fall/9.81);
    float core=exp(-0.027*gap*gap);
    float turn=exp(-0.13*max(0,h));
    float2 inward=-(1.4+5*turn+1.6*n.x)*dir;
    float up=-(2.7+6.2*core+2.2*m.y)*(1-turn)+1.2*turn;
    float3 target=float3(inward.x,up,inward.y)+3*n.yzw+1.8*m.xyz;
    // Spray stands before the fall as a bank and thins out over the pool. The grid carries it on, and what lands
    // replenishes it. The wind heaps it up on the far side, and leaves the near half of a wide pool open.
    float4 roll=eddy(noise,wrap,0.024*q+0.3*n.yzw);
    float heaped=clamp(min(dot(dir,b.arc.zw),dot(offset,b.arc.zw)/50+1.5),0,10);
    float away=saturate((d+6+24*roll.w)/(40+28*heaped));
    float top=high*(0.98+0.4*roll.x+0.22*n.x+0.1*m.z)*(1-away*away)*(1+0.12*heaped);
    float source=0.33*(1-0.5*away)*wall*smoothstep(0,0.3+0.05*heaped,1-max(h,0)/max(top,1))*smoothstep(-9,-2,d)*(1-smoothstep(0.6,1,away));
    // What is fine enough hangs over all of the pool.
    source=max(source,0.022*wall*smoothstep(-9,-2,d)*(1-smoothstep(0.5,1,h/high)));
    // The foot itself is never clear of it.
    source=max(source,0.2*wall*smoothstep(-9,-2,d)*(1-smoothstep(16,37,d))*(1-smoothstep(0.2,0.55,h/high)));
    source=max(source,0.3*hit*smoothstep(0,5,10+6*m.y-h));
    // What the air tears off the falling water, most where the wind blows away from it: a thin veil before all of it, and
    // tongues that begin at different depths.
    float from=lerp(0.2,0.55,saturate(0.5+1.6*roll.y+0.6*n.y));
    float torn=wall*saturate(-0.15-0.15*dot(dir,b.arc.zw))*exp(-gap*gap/120)*(0.3*smoothstep(0.14,0.4,fall/high)+0.7*smoothstep(from,from+0.4,fall/high));
    if(c.y<4) {
        float2 turn=dir*(c.y<2 ? 3 : -3)*exp(-0.006*d*d);
        target=float3(turn.x,2*exp(-0.012*(d-9)*(d-9))-6*hit,turn.y)+n.xyz;
        source=hit*0.6;
    }
    float4 state=float4(target,source);
    float shadow=0;
    if(!start) {
        float3 previous=was(p).xyz;
        float3 back=p-dt*was(p-0.5*dt*previous).xyz;
        back.y=b.pool.x+(c.y<4 ? min(-0.5*b.grid.z,back.y-b.pool.x) : max(0.5*b.grid.z,back.y-b.pool.x));
        state=was(back);
        // Turbulent shear at the edge of the descending jet feeds the rolling eddies.
        float3 dx=was(p+float3(b.grid.z,0,0)).xyz-was(p-float3(b.grid.z,0,0)).xyz;
        float3 dy=was(p+float3(0,b.grid.z,0)).xyz-was(p-float3(0,b.grid.z,0)).xyz;
        float3 dz=was(p+float3(0,0,b.grid.z)).xyz-was(p-float3(0,0,b.grid.z)).xyz;
        float3 curl=float3(dy.z-dz.y,dz.x-dx.z,dx.y-dy.x)/(2*b.grid.z);
        float3 stirring=cross(n.xyz,curl);
        state.xyz=lerp(state.xyz,target,saturate(dt*2.4))+dt*clamp(stirring,-2,2);
        state.w=lerp(state.w,source,saturate(dt*(0.62+hit+0.64*core)));
        uint j=id.x*5;
        float mass=float(deposit[j])/32;
        float3 impulse=float3(asint(uint3(deposit[j+1],deposit[j+2],deposit[j+3])))/32;
        float mixMass = c.y<4 ? 85 : 150;
        state.xyz=(mixMass*state.xyz+impulse)/(mixMass+mass);
        state.w+=dt*float(deposit[j+4])*(c.y<4 ? 0.001 : 0.0003);
        // How much dims the sun on its way here, for all sightlines: as many metres of the thickest spray.
        float reach=0;
        [unroll] for(int k=0;k<5;k++) {
            float further=4.5*(k+1)+1.4*k*k;
            shadow+=saturate(2.6*was(p+b.sun.xyz*0.5*(reach+further)).w)*(further-reach);
            reach=further;
        }
    } else shadow=30*source;
    [unroll] for(uint k=0;k<5;k++) deposit[id.x*5+k]=0;
    state.w=clamp(state.w,0,c.y<4 ? 2 : 0.45);
    float2 crossing=offset+b.sun.xz*max(b.rim.w-p.y,0)/max(b.sun.y,0.05);
    float over=length(crossing)-lipAt(b,alongRim(b,crossing));
    float shade=smoothstep(-3,1,over);
    next.Store(c,state);
    light.Store(c,float4(c.y<4 ? 0 : state.w,shadow+3.5*shade,saturate(h/high),torn));
}
