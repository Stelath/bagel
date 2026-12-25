// More vertices per metre near the viewer, with no separate LOD seams.
import shared;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture2D<float4> river;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture2D<float4> waves;

struct Point {
    float4 position : SV_Position;
    float2 coord : TEXCOORD0;
};

[shader("vertex")]
Point vs_main(uint vid:SV_VertexID,uint iid:SV_InstanceID) {
    uint across=uint(b.grid.x);
    float u=float((iid%across)*16+vid%17)/(16*across);
    float row=float((iid/across)*16+vid/17);
    float2 offset=view.eye.xz-b.rim.xy;
    float centre=saturate((1.832596-atan2(offset.y,offset.x))/ARC);
    float scale=0.76*saturate(length(offset)/b.rim.z);
    u-=scale*(sin(6.283185*(u-centre))+sin(6.283185*centre))/6.283185;
    float age=(row-16)/143*b.grid.y;
    // Filter the launch speed across the neighbouring jets before displacing the sheet. A raw
    // cell-to-cell jump folds one row of triangles over the next at grazing angles.
    float2 st=stripUv(u,row<16 ? max(0,2*row-8) : min(159,32+127*age/b.grid.y));
    float2 du=float2(1.3/1024,0);
    float4 field=river.SampleLevel(linearClamp,st,0);
    float4 sides=river.SampleLevel(linearClamp,st+du,0)+river.SampleLevel(linearClamp,st-du,0);
    field=0.46*field+0.27*sides;
    field.y=lerp(b.pool.y,field.y,0.74);
    float3 p=sheetPoint(b,u,max(0,age),field);
    float2 n=radial(u);
    float2 q=float2(u*b.rim.z*ARC,(age-b.pool.z)*b.pool.y);
    float4 coarse=rough(noise,wrap,q*0.75);
    float4 fine=rough(noise,wrap,q*2.1+coarse.xy);
    float spectrum=waves.SampleLevel(wrap,q/5,0).x;
    float relief=coarse.x+0.47*fine.y+0.75*spectrum;
    float2 ledge=shelf(noise,wrap,q.x);
    float release=smoothstep(0,0.6,age);
    float2 tangent=float2(n.y,-n.x);
    p.xz+=tangent*(0.41*ledge.y+0.2*coarse.z)*release;
    p.xz+=n*(0.54*ledge.x+0.18*ledge.y*age);
    p.xz+=n*(0.46*relief+0.13*fine.w)*saturate(age*2);
    p.y+=0.29*relief+0.2*ledge.y;
    if(row<16) {
        // Outside the simulated inflow, stretch the last four rings to the atmospheric horizon.
        float upstream=0.9*(16-row)+max(0,exp2(3*(4-row))-1);
        p.xz=b.rim.xy+n*(b.rim.z+upstream);
        age=-upstream/b.pool.y;
        p.y=b.rim.w+(field.x+field.w-1)*0.42+0.13*relief;
    }
    Point o;
    o.position=projectRelative(view,p-view.eye.xyz);
    o.coord=float2((u-0.4)*2,age);
    return o;
}

[shader("fragment")]
float4 fs_main(Point v):SV_Target {
    float u=v.coord.x*0.5+0.4;
    float age=v.coord.y;
    if(age>0.45) {
        float4 field=river.SampleLevel(linearClamp,stripUv(u,min(159,32+127*age/b.grid.y)),0);
        float thickness=field.x*field.y/length(float2(field.y,9.81*age));
        float2 q=float2(u*b.rim.z*ARC,(age-b.pool.z)*b.pool.y);
        float4 fold=rough(noise,wrap,q*float2(1.75,3.6));
        float hole=fold.y+0.58*rough(noise,wrap,q*float2(4,12)+1.2*fold.zw).x;
        // Thin ligaments retract faster at the Taylor-Culick speed.
        float retreat=sqrt(0.000148/max(0.001,thickness))*age;
        float shear=smoothstep(0.45,1.9,age)*saturate(0.56+fold.x);
        if(thickness < retreat*(1.05+hole+shear)) discard;
    }
    return float4(v.coord,0,1);
}
