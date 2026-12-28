// The falls' last pass: the pool, the river above the lip, and before them the falling water and the spray as their own
// passes marched them (shaders/cascadevolume.slang, shaders/cascademist.slang).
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
Texture2D<float4> body; // shaders/cascadesettle.slang's
Texture2D<float4> far;
Texture2D<float4> away; // shaders/cascademist.slang's
Texture2D<float4> waves;
Texture3D<float4> air;
Texture3D<float4> light;

/// What the pool at `p` mirrors towards `r`: the falling water and its spray all round it, as high as they stand, and the sky over them.
float3 roundIt(float3 p,float3 r) {
    float2 off=p.xz-b.rim.xy, way=r.xz/max(length(r.xz),0.001);
    float across=dot(off,way), rim=lipAt(b,alongRim(b,off)), to=sqrt(max(across*across-dot(off,off)+rim*rim,1))-across;
    float high=to*r.y/max(length(r.xz),0.001)/(b.rim.w-b.pool.x);
    float stands=alongRim(b,off+to*way)<1 ? 1-smoothstep(0.35,1.05,high) : 0;
    return lerp(skyDiffuse(r),b.foam.rgb*(0.3*sky.sun_illuminance.rgb+0.6*skyIrradiance(float3(0,1,0)))/PI,stands);
}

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

/// The river above the lip at `distance` metres, `upstream` of it.
float3 above(float3 ray,float distance,float upstream) {
    float2 q=view.eye.xz+ray.xz*distance+float2(b.pool.z*b.pool.y,0);
    float4 a=rough(noise,wrap,q*0.54), m=rough(noise,wrap,q*1.8+a.xy);
    float2 slope=waves.SampleLevel(wrap,q/5,0).xy;
    float3 normal=normalize(float3(0.39*a.y+0.2*m.x+0.09*slope.x,1,0.26*a.z+0.2*m.y+0.09*slope.y));
    normal=normalize(normal-ray*max(0,dot(normal,ray)+0.04));
    float3 sun=sky.sun_illuminance.rgb;
    float foam=smoothstep(0.2,0.5,a.x+0.6*m.z)*exp(-0.05*upstream);
    float3 water=float3(0.022,0.078,0.082)*(skyIrradiance(float3(0,1,0))+sun*saturate(b.sun.y))/PI;
    water=lerp(water,0.6*(skyIrradiance(normal)+sun*saturate(dot(normal,b.sun.xyz)))/PI,0.6*foam);
    return lerp(water+rayLight(normal,ray,0.26,1),skyDiffuse(ray),1-exp(-0.0025*max(0,distance-120)));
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
    float u=saturate((b.arc.x-atan2(delta.y,delta.x))/b.arc.y);
    float4 jet=river.SampleLevel(linearClamp,stripUv(u,159),0);
    float d=lipAt(b,u)-b.grid.y*jet.y-length(delta);
    float row=clamp(160+d/0.9,160,222);
    float4 flow=river.SampleLevel(linearClamp,stripUv(u,row),0);
    float slope=(river.SampleLevel(linearClamp,stripUv(u,row+1),0).x-flow.x)/0.9;
    float2 q=p.xz+radial(b,u)*b.pool.z*0.65;
    float4 a=rough(noise,wrap,q*0.64);
    float4 m=rough(noise,wrap,q*1.8+a.xy-b.pool.z*0.52);
    float4 n=rough(noise,wrap,q*5.3+m.zw);
    float4 fft=waves.SampleLevel(wrap,q/5,0);
    float4 swell=rough(noise,wrap,q*float2(0.11,0.17)+0.3*a.xy);
    // Long swells lie along the current that leaves through the gap in the rim, dark and smooth, with foam drawn out between them.
    float gap=b.arc.x+0.5*(6.283185-b.arc.y);
    float2 way=float2(cos(gap),sin(gap)), run=float2(dot(p.xz,way)-1.6*b.pool.z,dot(p.xz,float2(way.y,-way.x)));
    float4 long_=rough(noise,wrap,float2(run.x/23,run.y/5.5)+0.35*a.xy), streaks=rough(noise,wrap,float2(run.x/14,run.y/2.1)+long_.zw+0.2*m.xy);
    // What is narrower than a pixel is not drawn: it would sparkle.
    float covers=length(p-view.eye.xyz)/(view.proj_px*max(0.15,-ray.y));
    a*=saturate(1.5/(3*covers)-0.33);
    m*=saturate(0.55/(3*covers)-0.33);
    n*=saturate(0.19/(3*covers)-0.33);
    fft*=saturate(0.4/(3*covers)-0.33);
    streaks*=saturate(2.1/(3*covers)-0.33);
    long_*=saturate(5.5/(3*covers)-0.33);
    float2 grad=float2(way.y,-way.x)*(0.25*long_.x+0.2*streaks.y)+0.12*fft.xy+0.2*swell.xy+0.75*a.xy+0.45*m.zw+0.08*n.yz+radial(b,u)*slope;
    float3 normal=normalize(float3(grad.x,1,grad.y));
    float2 origin=bentSun(q);
    float2 dx=bentSun(q+float2(0.12,0))-origin;
    float2 dy=bentSun(q+float2(0,0.12))-origin;
    float caustic=min(2,0.0144/max(0.002,abs(dx.x*dy.y-dx.y*dy.x)));
    float3 clear=float3(0.013,0.045,0.06)*(0.86+0.27*caustic)*sky.sun_illuminance.rgb/PI;
    float gas=0;
    [unroll] for(int layer=0;layer<4;layer++) {
        float3 uv=airUv(b,p-float3(0,(layer+0.5)*b.grid.z,0));
        if(all(uv>0) && all(uv<1)) gas+=0.25*air.SampleLevel(linearClamp,uv,0).w;
    }
    float foam=1-exp(-max(0,flow.w+flow.z*0.4+gas*0.32-0.09)*(1.3+a.x+m.y+n.z));
    // The strip ends there, and its last row would run on to the middle in streaks.
    foam*=smoothstep(-9,-2,d)*(1-smoothstep(14,34,d));
    foam=max(foam,0.15*smoothstep(0.02,0.5,streaks.x+0.6*long_.z)*(0.6+m.x));
    float2 crossing=delta+b.sun.xz*(b.rim.w-b.pool.x)/max(0.03,b.sun.y);
    // Behind the crest, and under the bank of spray, which lets through what it only turned a little.
    float visibility=1-smoothstep(-22,1,length(crossing)-lipAt(b,alongRim(b,crossing)));
    float3 over=airUv(b,p+float3(0,b.grid.z,0));
    if(all(over>0) && all(over<1)) visibility*=exp(-0.06*light.SampleLevel(linearClamp,over,0).y);
    float shade=0.25+0.75*visibility;
    float3 glitter=rayLight(normal,ray,0.16,0.03*visibility);
    float3 r=reflect(ray,normal);
    float3 around=roundIt(p,r), reflection;
    float confidence;
    if(trace(view,scene,depth,p,r,0.5,reflection,confidence)) around=lerp(around,reflection,confidence);
    glitter+=(0.0204+0.9796*pow(1-saturate(-dot(normal,ray)),5))*(around-skyDiffuse(r));
    float3 seen=lerp(clear*shade+glitter,0.16*float3(0.78,1,1.03)*(shade*sky.sun_illuminance.rgb+skyIrradiance(normal)),foam);
    // Fine spray hangs over the water.
    return lerp(seen,0.045*float3(0.6,1,1.25)*sky.sun_illuminance.g,0.3);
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
    return lerp(skyColour*lerp(float3(0.5,1.14,1.36),float3(0.72,1.2,1.52),exp(-6*max(ray.y,0))),lit,cloud*0.54)+sky.sun_illuminance.rgb*(0.006*pow(forward,4)+0.1*pow(forward,14)+0.3*pow(forward,85)+3*pow(forward,650));
}

struct Out { float4 colour:SV_Target; float depth:SV_Depth; };

[shader("vertex")]
float4 vs_main(uint vid:SV_VertexID):SV_Position { return fullScreen(vid); }

[shader("fragment")]
Out fs_main(float4 screen:SV_Position) {
    float4 drop=river.SampleLevel(linearClamp,(float2(0,224)+screen.xy/view.size*float2(128,64))/float2(1024,288),0);
    float2 pixel=clamp(screen.xy+drop.yz*min(drop.x,1)*22,0.5,view.size-0.5);
    int3 px=int3(int2(pixel),0);
    float3 ray=viewRay(view,pixel), origin=view.eye.xyz;
    float along=dot(ray,view.ray_z.xyz);
    float z=grid.Load(px);
    float distance=(b.pool.x-origin.y)/min(-0.00001,ray.y);
    float poolZ=ray.y<0 && distance>0 ? view.near/max(0.001,distance*along) : 0;
    float upstream=-moved.Load(px).y*b.pool.y;
    Out o;
    o.depth=depth.Load(px);
    o.colour=scene.Load(px);
    float moves=0; // how much of this frame the anti-aliasing takes at least: what is no water keeps its history
    if(z>max(o.depth,poolZ) && upstream>0) {
        o.depth=z;
        o.colour.rgb=above(ray,view.near/(z*along),upstream);
        moves=1;
    } else if(poolZ>o.depth) {
        o.depth=poolZ;
        o.colour.rgb=pool(origin+ray*distance,ray);
        moves=0.6;
    } else if(o.depth==0) o.colour.rgb=clouds(ray,o.colour.rgb);
    float4 fall=body.SampleLevel(linearClamp,pixel/view.size,0);
    o.colour.rgb=o.colour.rgb*fall.a+fall.rgb;
    moves=lerp(0.2,moves,fall.a); // it takes its history along (shaders/taa.slang)
    float at=far.Load(int3(px.xy/int(b.weft.w),0)).x;
    if(fall.a<0.5 && at>0) o.depth=max(o.depth,min(1,view.near/(at*along)));
    float4 fog=mist.SampleLevel(linearClamp,pixel/view.size,0);
    o.colour.rgb=o.colour.rgb*fog.a+fog.rgb;
    moves=lerp(0.3,moves,fog.a);
    // Where the spray hides what is behind it, the picture's memory goes by how the spray went by.
    float off=away.Load(int3(px.xy/2,0)).x;
    if(fog.a<0.5 && off>0) o.depth=max(o.depth,min(1,view.near/(off*along)));
    if(moves>0) o.colour.a=1+moves;
    return o;
}
