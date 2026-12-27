// What parcels of water do that fly close together, whoever throws them: a great fall's lip (shaders/cascadeparcel.slang) or a
// breaking wave's (shaders/surfparcel.slang). Each is counted into cells, and meets the others there as what the cell holds.
// No globals.
import shared;

/// The most that a drop torn off falls through the air at, metres a second: those of 3 mm.
static const float FALLS_AT=8;
/// Below this share of water in a cell what is there flies alone, and the air has it.
static const float LOOSE=0.025;
/// From this share on there is no more room.
static const float FULL=0.35;

/// How `v` of a parcel changes in `dt` seconds among the others: `there` how they go and the share of the place that is
/// water, `slope` how that share rises a metre, `meet` how fast they run together, 1 / s. `sets` keeps it from starting at once.
float3 among(float3 v,float4 there,float3 slope,float meet,float sets,float dt) {
    if(there.w>1e-5) v=lerp(there.xyz,v,exp(-sets*dt*(60*there.w+4*max(0,meet))));
    // Draws towards the thicker water, and keeps off where there is no more room.
    float3 pull=slope/(there.w+0.01);
    return v+sets*dt*(there.w>FULL ? -8 : 1.2)*pull/(1+0.4*length(pull));
}

/// How much alone it flies, 0 to 1.
float alone(float4 there,float sets) { return sets/(1+there.w/LOOSE); }

/// What the air takes in `dt` seconds from a parcel that goes `past` it, metres a second.
float3 dragged(float3 past,float alone,float dt) { return past*min(0.5,dt*alone*9.81*length(past)/(FALLS_AT*FALLS_AT)); }

/// Of sunlight, the share that water full of air sends to the eye from a place that `shade` lies before: `first` of what
/// comes straight, and what is thrown on from drop to drop, which gets deeper than that.
float thrownOn(float shade,float first) { return first*exp(-shade)+0.12*exp(-0.22*shade)+0.075*exp(-0.04*shade); }
/// The same by how much a cloud of drops that take nothing of the light lets through (Bohren 1987), for one that is small enough
/// to shine through: 0.45 of it comes back from where it is thick, and drops throw all but 0.15 of it on forward.
float thrownThrough(float shade,float first) { return first*exp(-shade)+0.45/(1+0.75*0.15*shade); }
