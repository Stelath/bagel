import shared;

static const float FALLS_AT=8;
static const float LOOSE=0.025;
static const float FULL=0.35;

float3 among(float3 v,float4 there,float3 slope,float meet,float sets,float dt) {
    if(there.w>1e-5) v=lerp(there.xyz,v,exp(-sets*dt*(60*there.w+4*max(0,meet))));
    float3 pull=slope/(there.w+0.01);
    return v+sets*dt*(there.w>FULL ? -8 : 1.2)*pull/(1+0.4*length(pull));
}

float alone(float4 there,float sets) { return sets/(1+there.w/LOOSE); }

float3 dragged(float3 past,float alone,float dt) { return past*min(0.5,dt*alone*9.81*length(past)/(FALLS_AT*FALLS_AT)); }

float thrownOn(float shade,float first) { return first*exp(-shade)+0.12*exp(-0.22*shade)+0.075*exp(-0.04*shade); }
/// Bohren 1987.
float thrownThrough(float shade,float first) { return first*exp(-shade)+0.45/(1+0.75*0.15*shade); }
