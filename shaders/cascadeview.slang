// Reconstruct the continuous sheet from its travel time, then integrate the light through liquid and bubbles.
import shared;
import sky;
import waterlight;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture2D<float4> river;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture2D<float> depth;
Texture2D<float> grid;
Texture2D<float2> moved;
Texture2D<float4> scene;
Texture2D<float4> mist;
Texture2D<float4> front;
Texture3D<float4> liquid;
Texture2D<float4> waves;
Texture3D<float4> air;

float3 rayLight(float3 n,float3 ray,float alpha,float visibility) {
    float3 h=normalize(b.sun.xyz-ray);
    float nh=saturate(dot(h,n));
    float den=1+(alpha*alpha-1)*nh*nh;
    float ndf=alpha*alpha/(PI*den*den);
    float f=0.0204+0.9796*pow(1-saturate(-dot(ray,h)),5);
    float3 glint=sky.sun_illuminance.rgb*ndf*f*saturate(dot(n,b.sun.xyz)*12)/(4*max(0.15,-dot(n,ray)));
    float3 refl=reflect(ray,n);
    return skyDiffuse(refl)*(0.0204+0.9796*pow(1-saturate(-dot(ray,n)),5))+glint*visibility;
}

// Integrate diffuse whitewater outside the dense core. The velocity variance and the local
// air fraction set how quickly the edge of a jet loses its transparency.
float3 fringe(float3 colour,float3 p,float3 ray,float3 face,float3 skyLight,float distance,float amount) {
    if(amount<0.015) return colour;
    float step=min(0.19,distance*0.115);
    float tr=1;
    float3 total=0;
    float3 start=toJet(b,p);
    float3 along=float3(dot(ray.xz,float2(-face.z,face.x)),-ray.y,dot(ray,face));
    float3 light=sky.sun_illuminance.rgb;
    [loop] for(int i=0;i<7;i++) {
        float3 q=start-step*(6.4-i)*along;
        float3 uv=jetUv(b,q);
        if(any(uv<0) || any(uv>1)) continue;
        float4 mass=liquid.SampleLevel(linearClamp,uv,0);
        if(mass.w<0.01) continue;
        float3 velocity=mass.xyz/max(mass.w,0.01);
        float age=sqrt(max(0,q.y)/4.905);
        float3 fluid=float3(q.x, (age-b.pool.z)*b.pool.y*2.2, q.z-b.pool.y*age);
        float4 a=eddy(noise,wrap,fluid*3.6);
        float4 m=eddy(noise,wrap,fluid*8.7+1.37*a.xzw);
        float4 f=eddy(noise,wrap,fluid*22.0+m.xyz+a.zyx);
        float voids=saturate(1-mass.w*0.09);
        float shear=abs(velocity.x)+abs(velocity.z-b.pool.y);
        float breakup=smoothstep(-0.11,0.42,a.x+0.78*m.y+0.39*f.w+0.082*shear);
        float opacity=1-exp(-amount*breakup*step*min(5,mass.w*2.5)*voids);
        float phase=saturate(0.51+0.50*a.y+0.45*m.x+0.25*f.z+0.16*dot(face,b.sun.xyz));
        float3 foam=(0.43*skyLight+light*(0.035+0.36*phase))/PI;
        foam*=exp(-float3(1.05,0.24,0.18)*(1.18-voids*0.72));
        total+=tr*opacity*foam;
        tr*=1-opacity;
    }
    return colour*tr+total;
}

float3 sheet(float2 coord,float3 ray,float distance,float4 volume,float cover) {
    float2 at=view.eye.xz+ray.xz*distance-b.rim.xy;
    float u=(1.832596-atan2(at.y,at.x))/ARC;
    if(u<0 || u>1) u=coord.x*0.5+0.4;
    float drop=max(0,b.rim.w-view.eye.y-distance*ray.y);
    float age=lerp(coord.y,sqrt(drop/4.905),cover*smoothstep(0.04,0.9,drop));
    float row=age<0 ? 24+age*b.pool.y/0.45 : 32+127*age/b.grid.y;
    float4 field=river.SampleLevel(linearClamp,stripUv(u,clamp(row,0,159)),0);
    float speed=length(float2(field.y,9.81*max(age,0)));
    float thick=field.x*field.y/max(speed,1);
    thick=lerp(thick,min(2.7,volume.y),cover*0.72);
    float arc=u*b.rim.z*ARC;
    float2 q=float2(arc,(age-b.pool.z)*b.pool.y);
    float gap=b.rim.z-length(at)-b.pool.y*age;
    // The material label along gravity trajectories remains continuous across an occlusion.
    float3 material=float3(arc,q.y*2.25,gap);
    float3 curl=eddy(noise,wrap,material*3.3).xyz;
    material+=0.083*curl;
    // A finite pixel at grazing incidence covers several particle paths. Carry sub-cell
    // fluctuations in the material frame of the layer itself.
    float3 small=material*float3(11.0,15.0,10.0);
    float4 wake=eddy(noise,wrap,small);
    float4 frothlet=eddy(noise,wrap,small*2.4+1.4*wake.xyz);
    float4 beads=eddy(noise,wrap,small*5.9+1.7*frothlet.zxy);
    float4 rollers=eddy(noise,wrap,material*1.67);
    float4 flocks=eddy(noise,wrap,material*4.3+1.2*rollers.yzw);
    float4 spindrift=eddy(noise,wrap,material*10+1.05*flocks.xyz+rollers.yzw);
    float4 churn=rollers+0.77*flocks+0.47*spindrift;
    float footprint=distance/view.proj_px;
    float resolved=1-smoothstep(0.012,0.11,footprint);
    float2 ledge=shelf(noise,wrap,arc);
    float4 ribbon=rough(noise,wrap,float2(arc*0.34,0.038*q.y));
    float4 group=rough(noise,wrap,float2(arc*0.83,0.084*q.y));
    // Deform the small scales by the eddies that carry them. Rotating each octave breaks lattice alignment.
    float2 warp=q*float2(1,2.15)+0.67*group.xz;
    warp.x+=0.53*ledge.y+0.21*rough(noise,wrap,q*1.4).x;
    float4 roll=rough(noise,wrap,warp*0.54);
    warp+=0.51*roll.zw;
    float4 n=rough(noise,wrap,warp*0.72);
    float2 q1=float2(0.8*warp.x-0.6*warp.y,0.6*warp.x+0.8*warp.y);
    float4 m=rough(noise,wrap,q1*1.55+n.xy);
    float4 f=rough(noise,wrap,warp*3.6+1.2*m.yz+n.xw);
    float4 fine=rough(noise,wrap,q1*8.3+1.2*f.xz+m.wy);
    float4 fine2=rough(noise,wrap,warp*20.2+1.52*f.xz+fine.wy);
    float4 r=0.74*n+0.66*m+0.44*f+resolved*(0.28*fine+0.15*fine2);
    float2 dir=radial(u);
    float3 face=float3(-dir.x,0,-dir.y);
    float3 up=float3(0,1,0);
    float3 tangent=float3(-dir.y,0,dir.x);
    float3 normal=normalize(face*(9.81*max(age,0))-up*field.y);
    normal=normalize(normal-ray*max(0,dot(normal,ray)+0.04));
    float3 point=view.eye.xyz+ray*distance;
    float3 loc=jetUv(b,toJet(b,point));
    float3 grad=0;
    if(cover>0.002 && all(loc>0) && all(loc<1)) {
        [unroll] for(int k=0;k<3;k++) {
            float3 d=float3(k==0 ? 1 : 0,k==1 ? 1 : 0,k==2 ? 1 : 0)*0.7/float3(JET);
            grad[k]=liquid.SampleLevel(linearClamp,loc+d,0).w-liquid.SampleLevel(linearClamp,loc-d,0).w;
        }
        float3 outward=grad.x*tangent+grad.y*up-grad.z*face;
        outward/=max(0.01,length(outward));
        outward-=ray*max(0,dot(outward,ray));
        normal=normalize(normal+outward*cover*0.88);
    }
    float3 along=cross(normal,tangent);
    // Short gravity-capillary waves travel in the material frame.
    float2 st=q/5;
    float4 ocean=waves.SampleLevel(wrap,st,0);
    float2 slope=float2(waves.SampleLevel(wrap,st+float2(1.0/128,0),0).x,waves.SampleLevel(wrap,st+float2(0,1.0/128),0).x)-ocean.xx;
    float wave=0;
    [unroll] for(int i=0;i<3;i++) {
        float k=117*exp2(float(i));
        float2 direction=normalize(float2(0.6-0.42*i,0.8));
        // Stretch the longitudinal wavelength with the jet, retaining k along the crest.
        float localK=k*length(direction*float2(1,field.y/max(speed,1)));
        wave+=sin(k*dot(q,direction)-b.pool.z*sqrt(9.81*localK+0.000074*localK*localK*localK))*exp(-0.13*footprint*footprint*localK*localK);
    }
    normal=normalize(normal+tangent*(0.39*r.y+0.034*wave+1.1*slope.x*resolved)+along*(0.26*r.z+slope.y*resolved));
    float shear=0.88*ribbon.y+0.77*group.z-0.33*field.z+0.41*r.x+0.21*f.w+0.21*roll.z;
    float white=smoothstep(0.16,0.59,shear+0.27*ledge.y+0.08*ocean.z);
    float down=smoothstep(0.22,1.64,age);
    float exposed=smoothstep(-0.06,0.36,dot(face,b.sun.xyz));
    float bubbles=saturate(0.02+field.w*0.54+0.4*down+0.72*white+0.17*r.w+0.14*exposed);
    float channel=smoothstep(0.11,0.32,0.53*group.y+0.81*ribbon.x+0.25*r.x+0.48*ledge.y);
    bubbles*=lerp(0.11+0.98*channel,1,saturate(down+exposed));
    float broken=saturate(volume.z*0.61+0.021*length(grad)+0.31*churn.z);
    bubbles=lerp(bubbles,saturate(0.75*bubbles+0.45*broken+0.31*churn.w+0.12*m.w-0.12),cover);
    if(age<0) bubbles*=0.15;
    float3 refracted=refract(ray,normal,1/1.333);
    float path=thick/max(0.22,abs(dot(refracted,normal)));
    float3 back=refract(refracted,normalize(normal+0.27*r.z*tangent),1.333);
    float4 exitClip=projectRelative(view,ray*distance+refracted*path);
    float2 exitPixel=toPixel(view,exitClip);
    int3 behind=int3(int2(clamp(exitPixel,0,view.size-1)),0);
    float3 scattered=skyDiffuse(back)*0.075;
    float3 transmitted=depth.Load(behind)>0 && depth.Load(behind)<view.near/max(0.01,exitClip.w) ? lerp(scattered,scene.Load(behind).rgb,0.14) : scattered;
    if(dot(back,back)<0.5) transmitted=skyDiffuse(reflect(refracted,normal))*0.065;
    float3 extinction=float3(0.62,0.149,0.18)+0.27;
    float3 through=exp(-extinction*path);
    float facing=saturate(dot(normal,b.sun.xyz));
    float light=saturate(0.34+0.55*dot(face,b.sun.xyz)+0.27*r.y+0.23*r.z+0.31*churn.y);
    float occlusion=lerp(1,0.24+0.76*volume.w,cover);
    float3 sun=sky.sun_illuminance.rgb*occlusion;
    float3 skyLight=skyIrradiance(up);
    float3 clear=through*min(transmitted,0.009*sun)+float3(0.018,0.19,0.21)*(1-through)*(skyLight+0.22*sun)/PI;
    float scatter=1-exp(-bubbles*bubbles*(2.0+path*0.45));
    float forward=pow(saturate(dot(ray,b.sun.xyz)),4);
    float3 foam=(skyLight*0.39+sun*(0.037+0.38*light+0.07*facing+0.08*forward))/PI;
    foam*=exp(-float3(1.04,0.18,0.105)*(1.48-bubbles));
    float3 water=lerp(clear,foam,scatter);
    // Fine spray next to the wall shares its velocity, rounding off the folds at glancing angles.
    float3 froth=eddy(noise,wrap,float3(arc*2.1,q.y*4.8,0.41*q.x+age)).xyz;
    float skin=down*saturate(0.23+0.38*roll.x+0.42*froth.x+0.17*m.x+0.11*f.y);
    water=lerp(water,foam*(1+0.39*froth.y),skin);
    float3 reflected=rayLight(normal,ray,0.26+0.27*bubbles+0.05*(1-resolved),exposed);
    water*=lerp(0.10+1.12*channel,1,saturate(0.65*down+exposed));
    float direct=saturate(0.35+0.35*facing+0.29*r.y+0.16*r.z+0.43*churn.x);
    float3 whitewater=(skyLight*0.52+sky.sun_illuminance.rgb*(0.05+direct*0.35*occlusion))/PI;
    whitewater*=exp(-float3(1.13,0.23,0.16)*(1.3-bubbles));
    float nearSpray=down*saturate(0.27+0.67*broken+0.53*churn.y);
    water=lerp(water,whitewater,nearSpray);
    float3 clusters=material*float3(6.8,8.1,7.4)+1.4*rollers.wyz;
    float4 torn=eddy(noise,wrap,clusters+0.8*flocks.xyz);
    float4 salts=eddy(noise,wrap,clusters*2.37+1.45*torn.xzw);
    water*=1+down*(0.36*churn.y+0.26*churn.w+0.35*torn.z+0.29*salts.y);
    water=fringe(water,point,ray,face,skyLight,distance,cover*down*0.82);
    float trails=0.42*wake.z+0.32*frothlet.x+0.17*beads.y;
    float lobes=smoothstep(-0.04,0.33,0.58*torn.y+0.24*salts.x+trails+0.24*churn.z);
    float3 edgeLight=(0.54*skyLight+sky.sun_illuminance.rgb*(0.04+0.29*direct))/PI;
    edgeLight*=float3(0.74,0.90,0.94);
    water=lerp(water,edgeLight,0.64*resolved*down*lobes);
    water*=1+resolved*down*(0.18*wake.w+0.11*frothlet.z+0.06*beads.x);
    water+=min(reflected,0.019*sun)*(0.11-0.07*scatter);
    if(age<0) {
        float3 upstream=float3(0.022,0.078,0.082)*(skyLight+sun*saturate(b.sun.y))/PI+reflected;
        water=lerp(water,upstream,smoothstep(0,6,-age*b.pool.y));
        water=lerp(water,skyDiffuse(ray),1-exp(-0.0025*max(0,distance-120)));
    }
    // Light is preferentially transmitted through the thick, clear parts of the crest.
    // The sun skims the backs of the jets. A thick one casts into the trough on its lee side.
    float2 upstream=shelf(noise,wrap,arc-0.69);
    float relief=ledge.x-upstream.x+0.29*churn.x+0.15*fine.w;
    float ridge=smoothstep(0.18,0.63,relief);
    float flute=0.68*ledge.x+0.53*group.z+0.26*flocks.y;
    float cavity=(1-exposed)*(1-0.86*down);
    float3 shadow=lerp(float3(0.07,0.16,0.23),float3(1.15),ridge);
    water*=lerp(float3(1),shadow,cavity);
    float filament=smoothstep(0.19,0.5,flute);
    water+=cavity*ridge*foam*0.65;
    water=lerp(water,foam*(1.0+0.29*churn.y),filament*(0.73+0.2*down));
    water*=1-0.45*cavity*(1-ridge)*(1-filament);
    // Air threaded through a jet glows in transmission where its edge faces the sun.
    float limb=smoothstep(0.25,0.62,0.62*group.y+0.46*ledge.y+0.36*ribbon.z+0.24*rollers.z);
    water+=limb*(0.035+0.16*ridge)*sky.sun_illuminance.rgb*(1-down)*float3(0.6,0.85,0.92);
    return water*lerp(float3(1),float3(0.94,0.94,0.94),smoothstep(0.04,0.95,age)*exposed);
}

// Flux focused by the refracted sun rays at one attenuation length below the surface.
float2 bentSun(float2 q) {
    float4 a=rough(noise,wrap,q*0.64);
    float4 m=rough(noise,wrap,q*1.8+a.xy-b.pool.z*0.52);
    float2 slope=0.32*a.xy+0.22*m.zw;
    float3 light=refract(-b.sun.xyz,normalize(float3(slope.x,1,slope.y)),1/1.333);
    return q+1.8*light.xz/max(-light.y,0.1);
}

float3 pool(float3 p,float3 ray) {
    float2 delta=p.xz-b.rim.xy;
    float u=saturate((1.832596-atan2(delta.y,delta.x))/ARC);
    float4 jet=river.SampleLevel(linearClamp,stripUv(u,159),0);
    float d=b.rim.z-b.grid.y*jet.y-length(delta);
    float row=clamp(160+d/0.9,160,222);
    float4 flow=river.SampleLevel(linearClamp,stripUv(u,row),0);
    float slope=(river.SampleLevel(linearClamp,stripUv(u,row+1),0).x-flow.x)/0.9;
    float2 q=p.xz+radial(u)*b.pool.z*0.65;
    float4 a=rough(noise,wrap,q*0.64);
    float4 m=rough(noise,wrap,q*1.8+a.xy-b.pool.z*0.52);
    float4 n=rough(noise,wrap,q*5.3+m.zw);
    float4 fft=waves.SampleLevel(wrap,q/5,0);
    float2 grad=0.09*fft.xy+0.27*a.xy+0.18*m.zw+0.09*n.yz+radial(u)*slope;
    float3 normal=normalize(float3(grad.x,1,grad.y));
    float2 origin=bentSun(q);
    float2 dx=bentSun(q+float2(0.12,0))-origin;
    float2 dy=bentSun(q+float2(0,0.12))-origin;
    float caustic=min(2,0.0144/max(0.002,abs(dx.x*dy.y-dx.y*dy.x)));
    float3 clear=float3(0.023,0.081,0.103)*(0.86+0.27*caustic)*sky.sun_illuminance.rgb/PI;
    float gas=0;
    [unroll] for(int layer=0;layer<4;layer++) {
        float3 uv=airUv(b,p-float3(0,(layer+0.5)*b.grid.z,0));
        if(all(uv>0) && all(uv<1)) gas+=0.25*air.SampleLevel(linearClamp,uv,0).w;
    }
    float foam=1-exp(-max(0,flow.w+flow.z*0.4+gas*0.32-0.09)*(1.3+a.x+m.y+n.z));
    foam*=smoothstep(-9,-2,d);
    float2 crossing=delta+b.sun.xz*(b.rim.w-b.pool.x)/max(0.03,b.sun.y);
    float visibility=1-smoothstep(b.rim.z-22,b.rim.z+1,length(crossing));
    float shade=0.25+0.75*visibility;
    float3 glitter=rayLight(normal,ray,0.16,0.03*visibility);
    float3 reflection;
    float confidence;
    float3 r=reflect(ray,normal);
    if(trace(view,scene,depth,p,r,0.5,reflection,confidence)) {
        float fresnel=0.0204+0.9796*pow(1-saturate(-dot(normal,ray)),5);
        glitter+=confidence*fresnel*(reflection-skyDiffuse(r));
    }
    return lerp(clear*shade+glitter,0.16*(shade*sky.sun_illuminance.rgb+skyIrradiance(normal)),foam);
}

float3 clouds(float3 ray,float3 skyColour) {
    float2 q=ray.xz/max(ray.y,0.03)*float2(1.51,1.36);
    q+=0.25*rough(noise,wrap,q*1.8).zw;
    float4 a=rough(noise,wrap,q);
    float4 m=rough(noise,wrap,3*q+1.5*a.xy);
    float4 n=rough(noise,wrap,8*q+m.zw);
    float4 f=rough(noise,wrap,19*q+1.5*n.yz);
    float body=a.z+0.57*m.x+0.34*n.x+0.18*f.x+0.12*rough(noise,wrap,41*q+2*f.xy).x;
    float cloud=smoothstep(0.10,0.61,body)*smoothstep(0,0.16,ray.y);
    float forward=saturate(dot(ray,b.sun.xyz));
    float3 lit=sky.sun_illuminance.rgb*(0.23+0.09*n.y+0.065*f.z+0.2*pow(forward,5));
    return lerp(skyColour*float3(0.42,1.15,1.63),lit,cloud*0.54)+sky.sun_illuminance.rgb*(0.12*pow(forward,85)+3*pow(forward,650));
}

/// How much of a place the liquid's cells fill with falling water, 0 to 1. It thins as it speeds up, and spreads.
float filled(float3 q) {
    float3 uv=jetUv(b,q);
    if(any(uv<0.004) || any(uv>0.996)) return 0;
    float speed=sqrt(b.pool.y*b.pool.y+19.62*max(q.y,0));
    return liquid.SampleLevel(linearClamp,uv,0).w/(0.35+5*b.pool.y/speed);
}

/// Rounded lumps that fall with the water, `size` metres to the largest three. What left the lip together stays together,
/// so a lump is drawn out as it speeds up; twice as fast, and two have taken its place.
float lumps(float3 q,float size) {
    float age=sqrt(max(q.y,0)/4.905);
    float k=log2(length(float2(b.pool.y,9.81*age)));
    float octave=floor(k), f=smoothstep(0,1,k-octave);
    float3 p=float3(q.x/size+0.37*octave,(b.pool.z-age)*exp2(octave)/(2.3*size),(q.z-b.pool.y*age)/size);
    float a=billow(p), c=billow(float3(p.x+0.37,2*p.y,p.z));
    // Two that do not agree average out: their contrast given back.
    return saturate(0.5+(lerp(a,c,f)-0.5)/sqrt(f*f+(1-f)*(1-f)));
}

/// The falling water along a ray up to `end` metres: light and what is seen through it, and where it is.
float4 falling(float3 ray,float end,out float seen) {
    float3 origin=view.eye.xyz;
    seen=0;
    float3 total=0;
    float tr=1;
    float t=0;
    float3 sunlight=sky.sun_illuminance.rgb/PI, skylight=skyIrradiance(float3(0,1,0))/PI;
    if(ray.y>0) end=min(end,(b.rim.w+1.4-origin.y)/ray.y);
    [loop] for(int i=0;i<110 && t<end && tr>0.02;i++) {
        float3 p=origin+t*ray;
        float3 q=toJet(b,p);
        float age=sqrt(max(q.y,0)/4.905);
        // Clear of what falls: on to where it could begin.
        float clear=q.z-(1.5*b.pool.y*age+2.2);
        if(clear>0.5) { t+=0.7*clear; continue; }
        if(q.z<-1.7) { if(t>2) break; t+=0.5; continue; }
        float body=filled(q);
        float step=max(0.13,0.0055*t)*lerp(2.6,1,saturate(3*body));
        if(body>0.02) {
            float lump=0.62*lumps(q,4.5)+0.38*lumps(q,1.35);
            float wear=lerp(0.12,0.85,smoothstep(0.05,1.1,age));
            float dense=saturate((body-wear*(1-lump))/0.55);
            if(dense>0.004) {
                float2 n=normalize(p.xz-b.rim.xy);
                float3 light=float3(dot(b.sun.xz,float2(n.y,-n.x)),-b.sun.y,-dot(b.sun.xz,n));
                float depth=0;
                float before=0;
                [unroll] for(int k=0;k<4;k++) {
                    float s=0.4*exp2(float(k));
                    depth+=saturate(filled(q+light*s))*(s-before);
                    before=s;
                }
                float beside=0.62*lumps(q+0.45*light,4.5)+0.38*lumps(q+0.2*light,1.35);
                depth=1.5*depth+3.2*max(0,wear*(beside-lump)+0.10);
                float open=exp(-1.3*saturate(filled(q+float3(0,-0.4,0.9))));
                float direct=0.62*exp(-depth)+0.26*exp(-0.35*depth)+0.12*exp(-0.1*depth);
                float3 tint=pow(float3(0.72,0.95,0.93),1+2.2*(1-direct)*(1-0.5*open));
                float3 lit=tint*(sunlight*direct+skylight*open*lerp(0.45,1,lump));
                float alpha=1-exp(-9*dense*step);
                total+=tr*alpha*lit;
                seen+=tr*alpha*t;
                tr*=1-alpha;
            }
        }
        t+=step;
    }
    seen=tr<0.995 ? seen/(1-tr) : 0;
    return float4(total,tr);
}

struct Out { float4 colour:SV_Target; float depth:SV_Depth; };

[shader("vertex")]
float4 vs_main(uint vid:SV_VertexID):SV_Position { return fullScreen(vid); }

[shader("fragment")]
Out fs_main(float4 screen:SV_Position) {
    float2 uv=screen.xy/view.size;
    float4 drop=river.SampleLevel(linearClamp,(float2(0,224)+uv*float2(128,64))/float2(1024,288),0);
    float2 pixel=clamp(screen.xy+drop.yz*min(drop.x,1)*22,0.5,view.size-0.5);
    int3 px=int3(int2(pixel),0);
    float3 ray=viewRay(view,pixel);
    float3 origin=view.eye.xyz;
    Out o;
    o.depth=depth.Load(px);
    o.colour=scene.Load(px);
    float z=grid.Load(px);
    float distance=(b.pool.x-origin.y)/min(-0.00001,ray.y);
    float along=dot(ray,view.ray_z.xyz);
    float poolZ=ray.y<0 && distance>0 ? view.near/max(0.001,distance*along) : 0;
    float4 film=front.SampleLevel(linearClamp,pixel/view.size,0);
    // Undo optical-depth weighting after interpolation across isolated droplets.
    film.xzw/=max(film.y,0.0001);
    float cover=smoothstep(0.028,0.39,film.y)*smoothstep(0.35,1.25,film.x);
    float distanceToGrid=view.near/max(1e-7,z*along);
    float3 world=origin+ray*film.x;
    float3 uvJet=jetUv(b,toJet(b,world));
    cover*=smoothstep(0,0.06,min(uvJet.x,1-uvJet.x));
    if(z>max(o.depth,poolZ)) {
        float d=lerp(distanceToGrid,min(film.x,distanceToGrid),cover);
        o.depth=view.near/max(view.near,d*along);
        o.colour=float4(sheet(moved.Load(px),ray,d,film,cover),2);
    } else if(cover>0.02 && film.x*along*max(o.depth,poolZ)<view.near) {
        float3 base=poolZ>o.depth ? pool(origin+ray*distance,ray) : o.colour.rgb;
        float3 separated=sheet(float2(0,0),ray,film.x,film,cover);
        o.colour=float4(lerp(base,separated,cover),2);
        if(cover>0.45) o.depth=view.near/max(view.near,film.x*along);
    } else if(poolZ>o.depth) {
        o.depth=poolZ;
        o.colour=float4(pool(origin+ray*distance,ray),2);
    } else if(o.depth==0) o.colour.rgb=clouds(ray,o.colour.rgb);
#ifdef BODY
    float at;
    float4 body=falling(ray,view.near/max(1e-6,max(depth.Load(px),poolZ)*along),at);
    o.colour=scene.Load(px);
    o.depth=depth.Load(px);
    if(poolZ>o.depth) { o.depth=poolZ; o.colour.rgb=pool(origin+ray*distance,ray); }
    else if(o.depth==0) o.colour.rgb=clouds(ray,o.colour.rgb);
    o.colour=float4(o.colour.rgb*body.a+body.rgb,2);
    if(body.a<0.5) o.depth=view.near/max(view.near,at*along);
#endif
    float4 fog=mist.SampleLevel(linearClamp,pixel/view.size,0);
#ifdef NOFOG
    fog=float4(0,0,0,1);
#endif
    float3 incident=sky.sun_illuminance.rgb*0.118+skyIrradiance(float3(0,1,0))*0.31;
    float farMist=smoothstep(102,191,view.near/max(o.depth*along,0.00001))*smoothstep(-0.08,0.02,ray.y);
    o.colour.rgb=lerp(o.colour.rgb,incident*1.12,farMist*(1-smoothstep(0.04,0.22,ray.y))*0.65);
    o.colour.rgb=o.colour.rgb*fog.a+incident*fog.rgb;
    return o;
}
