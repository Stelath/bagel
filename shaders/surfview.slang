// White water over the shaded sea: the cells that its parcels were counted into (src/render/surf.zig), marched along each
// sightline from brick to brick. What a metre of it dims follows from how much of the place is water and how small the drops are.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import watermedium;
import live;
import surf;
import parcels;
import drops;

ConstantBuffer<View> view;
ConstantBuffer<Surf> surf;
ConstantBuffer<Live> live;
ConstantBuffer<Water> medium;
StructuredBuffer<uint> bricks;
Texture3D<float> pool;
SamplerState linearClamp;
Texture2D<float> depth; // the scene's with the sea in it, reversed

[shader("vertex")]
float4 vs_main(uint vid:SV_VertexID):SV_Position { return fullScreen(vid); }

/// The brick that holds `q`, in cells from the corner, from 1; 0 for none.
uint brickOf(float3 q) {
    int3 c=int3(floor(q/BRICK));
    uint side=uint(surf.eye.w);
    return any(c<0) || any(c>=int3(side,TALL,side)) ? 0 : bricks[brickAt(uint3(c),side)];
}
/// The share of the place at `q` that is water, as far as it covers.
float wet(float3 q) {
    uint n=brickOf(q);
    return n==0 ? 0 : pool.SampleLevel(linearClamp,(float3(poolSlot(n-1)*RIMMED)+1+q-floor(q/BRICK)*BRICK)/float3(POOL*RIMMED),0);
}
/// What a metre of it dims: drops of one size, 1.5 share / radius; where there is much it is froth, of bubbles a quarter as large.
float dims(float share) { return 1.5*share/surf.drops.x*lerp(1,4,smoothstep(0.02,0.15,share)); }
/// What light goes through within `reach` metres along `way`, looked at closer the nearer it is. In froth it is thrown on
/// sideways and round, and comes as deep as in water a sixth as full.
float before(float3 q,float3 way,float reach) {
    float sum=0, from=0;
    [unroll] for(int k=0;k<5;k++) {
        float to=reach*float(1<<k)/16, mid=0.5*(from+to);
        sum+=(to-from)*dims(min(wet(q+mid*way/surf.corner.w),0.05));
        from=to;
    }
    return sum;
}

[shader("fragment")]
float4 fs_main(float4 position:SV_Position):SV_Target {
    float3 ray=viewRay(view,position.xy), eye=view.eye.xyz;
    float cell=surf.corner.w;
    float3 low=surf.corner.xyz-eye, high=low+cell*BRICK*float3(surf.eye.w,TALL,surf.eye.w);
    float3 a=low/ray, b=high/ray, near=min(a,b), far=max(a,b);
    float t=max(max(near.x,max(near.y,near.z)),0.3);
    float end=min(min(far.x,min(far.y,far.z)),view.near/max(depth.Load(int3(int2(position.xy),0))*dot(ray,view.ray_z.xyz),1e-6));
    float jitter=gradientNoise(position.xy+5.588238*float(shadow.frame&63));
    float3 sun=sky.sun_direction.xyz;
    float c=dot(ray,sun), g=0.8;
    float ahead=0.25*(1-g*g)/pow(1+g*g-2*g*c,1.5);
    float3 total=0;
    float tr=1;
    float3 sunlight=0, open=0;
    bool lit=false;
    // Light goes some five times the way on which it is turned round, through as much water as follows from the drops' size.
    float3 keeps=exp(-5*surf.drops.x/(1.5*0.15)*medium.absorption.rgb);
    [loop] for(int i=0;i<400 && t<end && tr>0.02;i++) {
        float3 q=(eye+t*ray-surf.corner.xyz)/cell;
        int3 place=int3(floor(q/BRICK));
        uint side=uint(surf.eye.w);
        bool inside=all(place>=0) && all(place<int3(side,TALL,side));
        if(!inside || bricks[brickAt(uint3(place),side)]==0) {
            float wide=inside && bricks[blockOf(uint3(place),side)]==0 ? BRICK*BLOCK : BRICK;
            float3 to=(floor(q/wide)+float3(ray>0))*wide;
            float3 left=(to-q)*cell/ray;
            t+=max(min(left.x,min(left.y,left.z)),0)+0.05*cell;
            continue;
        }
        float step=max(0.6*cell,0.001*t);
        float3 at=q+jitter*step*ray/cell;
        // The grid is already trilinear. Only widen the filter with the pixel footprint.
        float radius=min(0.9,0.5*t/(view.proj_px*cell));
        float share=0;
        [unroll] for(int n=0;n<4;n++) share+=0.25*wet(at+radius*float3(n&1 ? 1 : -1,n&2 ? 1 : -1,(n==0||n==3) ? 1 : -1));
        if(share>1e-4) {
            if(!lit) {
                lit=true;
                float3 p=eye+t*ray;
                sunlight=sky.sun_illuminance.rgb/PI*sunAt(eye,p);
                open=(gi.on!=0 ? giAt(p) : skyIrradiance(float3(0,1,0)))/PI;
            }
            float shade=before(at,sun,0.5);
            float sees=0;
            [unroll] for(int k=0;k<4;k++) sees+=0.25*exp(-0.22*before(at,normalize(float3(k==0 ? 1 : k==1 ? -1 : 0,0.9,k==2 ? 1 : k==3 ? -1 : 0)),0.3));
            // The deeper light has been thrown about, the more of the water's colour it has.
            float3 colour=pow(keeps,1+2*(1-sees));
            // How its lumps face the sun and the sky, by where the water thins fastest, over what a pixel shows.
            float e=max(2.5,1.5*t/(view.proj_px*cell));
            float3 thins=float3(wet(at-float3(e,0,0))-wet(at+float3(e,0,0)),wet(at-float3(0,e,0))-wet(at+float3(0,e,0)),wet(at-float3(0,0,e))-wet(at+float3(0,0,e)));
            float3 face=thins/(length(thins)+0.3*share+1e-4);
            float facing=saturate(0.4+0.6*dot(face,sun));
            float3 light=colour*(sunlight*(0.42*facing*exp(-shade)+min(ahead,1.5)*exp(-3*shade)+0.26*exp(-0.22*shade)+0.12*exp(-0.04*shade))+open*(0.15+0.85*sees)*(0.75+0.25*face.y));
            float alpha=1-exp(-dims(share)*step);
            total+=tr*alpha*light;
            tr*=1-alpha;
        }
        t+=step;
    }
    if(tr>0.999) discard;
    return float4(total/(1-tr),1-tr);
}
