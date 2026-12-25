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
    float d=b.rim.z-b.grid.y*b.pool.y-radius;
    float h=p.y-b.pool.x;
    float high=b.rim.w-b.pool.x;
    bool start=b.sun.w>0;
    float dt=b.pool.w;
    float sector=smoothstep(-0.35,-0.15,dir.x)+(1-smoothstep(-0.15,0.05,dir.y));
    float hit=exp(-d*d/28)*saturate(sector);
    float t=b.pool.z;
    float3 q=p+float3(-0.82,3.8,0.57)*t;
    float4 n=eddy(noise,wrap,q*0.096);
    float4 m=eddy(noise,wrap,q*0.205+1.2*n.xyz);
    // Entrain air down the face, turn it outwards at the pool and roll the margins around that jet.
    float fall=max(high-h,0);
    float gap=b.rim.z-radius-b.pool.y*sqrt(2*fall/9.81);
    float core=exp(-0.027*gap*gap);
    float wall=saturate(sector);
    float turn=exp(-0.13*max(0,h));
    float2 inward=-(1.4+5*turn+1.6*n.x)*dir;
    float up=-(2.7+6.2*core+2.2*m.y)*(1-turn)+1.2*turn;
    float3 target=float3(inward.x,up,inward.y)+3*n.yzw+1.8*m.xyz;
    // Start with an established bank of spray. Subsequent frames transport that mass and replenish
    // it at the impact and the free surface, where the liquid parcels shed fine droplets.
    float4 roll=eddy(noise,wrap,0.058*q+0.42*n.yzw);
    float crest=high*(0.52+0.16*saturate(-dir.y))+10*roll.y+7*n.x+4*m.z;
    float width=8+0.16*h+6*n.y;
    float r=(d-0.52*h-6*roll.w)/max(3,width);
    float body=exp(-r*r)*smoothstep(-4,2,crest-h)*smoothstep(-5,6,d);
    float spray=core*smoothstep(4,19,fall)*smoothstep(-2,2,gap);
    float source=wall*(body*(0.15+0.18*n.w+0.11*m.x)+spray*(0.13+0.15*m.y));
    source*=smoothstep(-0.25,0.26,-dir.y);
    float foot=smoothstep(11,22,fall)*smoothstep(-2,2,gap)*(1-smoothstep(5,12,gap));
    source+=foot*wall*(0.125+0.12*roll.y+0.15*n.x)*smoothstep(-0.3,0.1,-dir.y);
    // Flow in the inner part of the bend converges into a lower bank of dense spray.
    float inland=smoothstep(4,19,d)*smoothstep(0,12,51-d);
    source+=0.006*inland*smoothstep(0,4,high*0.50+14*roll.w+5*n.w-h);
    // The spray turns with the current and thins on its way across the open pool.
    source*=0.27+0.73*smoothstep(0.02,0.63,-dir.y);
    // The leading edge of the impact cloud breaks into parcels. Downward motion follows
    // the jet and the rolling edge spreads toward the centre of the pool.
    float rim=b.rim.z*(1.832596-atan2(dir.y,dir.x));
    float clumps=0;
    [unroll] for(int k=0;k<2;k++) {
        float lane=rim/12+0.5*k;
        float4 seed=rough(noise,wrap,float2(floor(lane),14*k+3));
        float life=frac(t*0.16+seed.z+0.27*k);
        float weight=smoothstep(0,0.21,life)*(1-smoothstep(0.67,1,life));
        float3 delta=float3(12*(frac(lane)-0.5),gap-1-6*life-3*seed.y,fall-8-high*0.60*life-5*seed.x);
        float radius=4.6+1.6*n.y+0.93*m.w;
        float shape=1-smoothstep(radius-1.8,radius+0.6,length(delta*float3(1,0.74,0.73)));
        clumps+=weight*shape*(1-smoothstep(4.4,6,abs(delta.x)));
    }
    source+=wall*0.22*clumps*smoothstep(4,11,fall)*smoothstep(-0.18,0.25,-dir.y);
    source+=0.31*hit*smoothstep(0,5,10+6*m.y-h);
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
        // Optical depth toward the sun, cached once for all sightlines.
        [unroll] for(int k=0;k<5;k++) shadow+=was(p+b.sun.xyz*(2+4*k)).w*4;
    } else shadow=source*10;
    [unroll] for(uint k=0;k<5;k++) deposit[id.x*5+k]=0;
    state.w=clamp(state.w,0,c.y<4 ? 2 : 0.45);
    float2 crossing=offset+b.sun.xz*max(b.rim.w-p.y,0)/max(b.sun.y,0.05);
    float shade=smoothstep(b.rim.z-3,b.rim.z+1,length(crossing));
    next.Store(c,state);
    light.Store(c,float4(c.y<4 ? 0 : state.w,exp(-shadow)*(1-0.83*shade),saturate(h/high),0));
}
