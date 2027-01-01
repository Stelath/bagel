import shared;
import sky;
import cascade;
import parcels;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture3D<float4> liquid;
SamplerState linearClamp;
Texture2D<float4> noise;
SamplerState wrap;
Texture2D<float4> river;
Texture2D<float> depth;
Texture2D<float> grid;
Texture3D<float4> light;
[format("rgba16f")] WTexture2D<float4> body;
[format("rgba16f")] WTexture2D<float4> far;
#ifdef PARCELS
Texture3D<float> cloth;
Texture3D<float4> veer;
Texture3D<float> torn;
#endif

#ifdef PARCELS
static const float THICK=14;
#else
static const float THICK=6;
#endif

static float covers=0;
float shown(float across) { return saturate(across/(3*max(covers,1e-4))-0.33); }

float lumps(float3 q,float size,float tall,float up=0) {
    float age=fallen(q);
    float2 at=float2(q.x,(b.pool.z-age)*8/tall+up);
    return billow(float3(0.83*at.x+0.56*at.y,0.83*at.y-0.56*at.x,0.35*(q.z-b.pool.y*age))/size);
}

#ifdef PARCELS
float wet(float3 q,out float about) {
    float3 uv=weaveAt(b,b.weft,q)/WEAVE;
    about=0;
    if(any(uv<0) || any(uv>1)) return 0;
    about=veer.SampleLevel(linearClamp,uv,0).w;
    return cloth.SampleLevel(linearClamp,uv,0);
}
float3 pushedBy(float3 q) {
    float out_=0.33*shown(0.4)*(lumps(q,1.3,2.6)-0.5);
    if(covers<0.1) out_+=0.16*shown(0.15)*(lumps(q,0.5,3)-0.5);
    float beaten=0.15+1.4*smoothstep(0.35,0.75,lumps(q,17,3));
    return q-float3(0,0,beaten*smoothstep(0.1,1,fallen(q))*out_);
}
float dense(float3 q,out float lump) {
    float about, here=wet(pushedBy(q),about);
    lump=saturate(0.5+0.3*log2((here+0.004)/(about+0.004)));
    return saturate(10*(here-0.008));
}
float veil(float3 q) {
    float3 uv=weaveAt(b,b.weft,q)/WEAVE;
    return any(uv<0) || any(uv>1) ? 0 : 900*(0.4+fallen(q))*torn.SampleLevel(linearClamp,uv,0);
}
float before(float3 q,float3 way,float reach) {
    float sum=0, from=0, lump;
    [unroll] for(int k=0;k<6;k++) {
        float to=reach*float(1<<k)/32, mid=0.5*(from+to);
        sum+=(to-from)*(THICK*dense(q+mid*way,lump)+veil(q+mid*way));
        from=to;
    }
    return sum;
}
float stream(float3 q) {
    float about;
    wet(q,about);
    return clamp(0.25*log2((about+0.002)/(1.2/length(float2(b.pool.y,9.81*fallen(q)))/(1+fallen(q)))),-0.5,0.5);
}
float pushed(float3 q) { return 0.6; }
#else
float filled(float3 q) {
    float age=fallen(q);
    float3 uv=jetUv(b,q);
    float inside=smoothstep(0.004,0.06,min(uv.x,1-uv.x));
    float cells=0, strip=0;
    float3 beside=float3(0.6/384,1.1/112,0);
    if(inside>0 && all(uv>0.004) && all(uv<0.996)) cells=0.5*(liquid.SampleLevel(linearClamp,uv+beside,0).w+liquid.SampleLevel(linearClamp,uv-beside,0).w)/(0.35+5*b.pool.y/length(float2(b.pool.y,9.81*age)));
    if(inside<1) {
        float u=alongJet(b,q.x);
        if(u<1) {
            float4 field=river.SampleLevel(linearClamp,stripUv(u,clamp(32+127*age/b.grid.y,32,159)),0);
            float reach=0.5*field.x+0.35+0.55*age;
            strip=saturate(1.6-1.6*abs(q.z-age*field.y-field.z)/reach)*saturate(0.6+0.6*field.x)*step(-0.6,q.y);
        }
    }
    return saturate(lerp(strip,cells,inside));
}

float stream(float3 q) {
    float left=0.12*(b.pool.z-fallen(q));
    float4 wide=rough(noise,wrap,float2(q.x/8.3,left));
    float strands=0.4*wide.x+0.45*rough(noise,wrap,float2(q.x/3.3+2*wide.y,1.7*left+40)).y+0.3*shown(0.9)*rough(noise,wrap,float2(q.x/1.3+wide.z,2.3*left+80)).x;
    return clamp(2*strands,-0.5,0.5);
}

float raised(float3 q) {
    float left=b.pool.z-fallen(q);
    float sum=0.12*(lumps(q,9.7,1.6)-0.5);
    float much=shown(1.3);
    if(much>0) sum+=0.15*much*(lumps(q,3.9,2)-0.5);
    much=shown(0.5);
    if(much>0) {
        float clumps=smoothstep(0.25,1,max(lumps(q,1.45,1.7),0.8*lumps(q,1.45,1.7,0.3)));
        float4 torn=rough(noise,wrap,float2(q.x/0.8,left*1.1));
        sum+=much*(0.28*(clumps-0.45)+0.05*(torn.z+0.4*torn.x));
    }
    much=shown(0.17);
    if(much>0) sum+=much*(0.09*(lumps(q,0.5,2.6)-0.5)+0.03*rough(noise,wrap,float2(q.x/0.21,left*2.3+7)).y);
    much=shown(0.06);
    if(much>0) sum+=much*(0.04*(lumps(q,0.18,3)-0.5)+0.02*rough(noise,wrap,float2(q.x/0.07,left*4.1+19)).x);
    return saturate(0.55+1.5*sum+0.8*stream(q));
}

float pushed(float3 q) { return lerp(0.25,1.9,smoothstep(0.1,1.5,fallen(q))); }

float dense(float3 q,out float lump) {
    float worn=smoothstep(0.1,1.5,fallen(q));
    lump=raised(q);
    float full=filled(q-float3(0,0,pushed(q)*(lump-0.7)));
    return saturate((full-lerp(0.1,0.4,worn)*(1-lump))/lerp(0.2,0.5,worn));
}

#endif
float3 toSheet(float3 v,float2 n) { return float3(dot(v.xz,float2(n.y,-n.x)),-v.y,-dot(v.xz,n)); }
float3 fromSheet(float3 v,float2 n) { float2 xz=v.x*float2(n.y,-n.x)-v.z*n; return float3(xz.x,-v.y,xz.y); }

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint each=uint(b.weft.w);
    uint2 size=(uint2(view.size)+each-1)/each;
    uint2 c=uint2(id.x%size.x,id.x/size.x);
    if(c.y>=size.y) return;
    float2 pixel=min(each*float2(c)+b.turn.xy+0.5,view.size-0.5);
    float3 ray=viewRay(view,pixel), origin=view.eye.xyz;
    float along=dot(ray,view.ray_z.xyz);
    int3 px=int3(int2(pixel),0);
    float z=grid.Load(px);
    float first=z>0 ? z : grid.Load(int3(px.x,min(px.y+int(view.size.y)/20,int(view.size.y)-1),0));
    float t=first>0 ? max(0,view.near/(first*along)-(z>0 ? 20 : 5)) : 0;
    float end=min(3*b.rim.z,view.near/max(1e-6,depth.Load(px)*along));
    if(z>0) end=min(end,view.near/(z*along)+14.5);
    if(ray.y!=0) end=min(end,((ray.y>0 ? b.rim.w+1.4 : b.pool.x)-origin.y)/ray.y);
    float seen=0, tr=1, lump, other, air=0;
    float3 total=0, lit=0;
    bool anew=true;
    float3 sunlight=sky.sun_illuminance.rgb/PI, skylight=0.65*skyIrradiance(float3(0,1,0))/PI+0.09*b.foam.rgb*sunlight;
    float3 pale=b.foam.rgb*(0.2*sunlight+skylight);
    t+=max(0.07,0.004*t)*frac(52.982*frac(dot(float2(c),float2(0.06711,0.00584)))+0.618*(view.frame&63));
#ifdef PARCELS
    t=max(0.07,0.004*max(t,20))*frac(52.982*frac(dot(float2(c),float2(0.06711,0.00584)))+0.618*(view.frame&63));
    end=min(3*b.rim.z,view.near/max(1e-6,depth.Load(px)*along));
    if(ray.y!=0) end=min(end,((ray.y>0 ? b.rim.w+1.4 : b.pool.x)-origin.y)/ray.y);
    const int most=400;
#else
    const int most=160;
#endif
    [loop] for(int i=0;i<most && t<end && tr>0.02;i++) {
        float3 p=origin+t*ray;
        float3 q=toJet(b,p);
        #ifdef PARCELS
        float clear=max(q.z-b.pool.y*fallen(q)-47*weaveDeep(q),-q.y-1.5);
#else
        float clear=max(q.z-1.25*b.pool.y*fallen(q)-2.5,-q.y-1.6);
#endif
        if(clear>0.3) { anew=true; air=0.7*clear; t+=air; continue; }
#ifdef PARCELS
        if(q.z<-0.8 && q.y>0.8) { covers=t/view.proj_px; total+=tr*lerp(b.clear.rgb,b.foam.rgb,0.6*lumps(q,1.1,4))*pale; seen+=tr*t; tr=0; break; }
#endif
        if(q.z<-2.5) { if(t>3) break; t+=0.5; continue; }
        float step=max(0.07,0.004*t)*(tr>0.4 ? 1 : 2);
        covers=t/view.proj_px;
        float here=dense(q,lump);
#ifdef PARCELS
        float thin=veil(q);
#else
        const float thin=0;
#endif
        if(here<0.004 && thin<0.02) {
            anew=true;
            air=2*step;
#ifndef PARCELS
            if(q.z<b.pool.y*fallen(q)) {
                float between=1-exp(-0.25*air*saturate(2*fallen(q)-0.4));
                total+=tr*between*pale;
                seen+=tr*between*t;
                tr*=1-between;
            }
#endif
            t+=air;
            continue;
        }
        if(air>0 && here>=0.004) {
            float from=t-air;
            [unroll] for(int k=0;k<4;k++) { float mid=0.5*(from+t); if(dense(toJet(b,origin+mid*ray),other)<0.004) from=mid; else t=mid; }
            air=0;
            t+=0.35*step;
            p=origin+t*ray;
            q=toJet(b,p);
            here=dense(q,lump);
        }
        if(anew || tr>0.4) {
            anew=false;
            float2 n=normalize(p.xz-b.rim.xy);
            float3 sun=toSheet(b.sun.xyz,n);
            float u=alongJet(b,q.x), slant=(lipAt(b,u+0.01)-lipAt(b,u-0.01))/(0.02*b.arc.y*b.rim.z);
            float3 across=sun+float3(0,0,slant*sun.x);
            float3 beside=(1+0.011*t)*across;
            float low, high;
            float towards=dense(q+beside,low);
            float facing=0.42+0.35*(dense(q-beside,high)-towards)+0.7*(high-low);
            float3 down=normalize(float3(0,9.81*fallen(q),b.pool.y)), out_=float3(0,-down.z,down.y);
            float e=max(0.03,1.5*covers);
#ifdef PARCELS
            e=max(0.09,2*covers);
            float3 rise=float3(wet(pushedBy(q+float3(e,0,0)),other)-wet(pushedBy(q-float3(e,0,0)),other),wet(pushedBy(q+float3(0,2*e,0)),other)-wet(pushedBy(q-float3(0,2*e,0)),other),wet(pushedBy(q+float3(0,0,e)),other)-wet(pushedBy(q-float3(0,0,e)),other));
            float3 face=normalize(0.6*(out_+float3(slant,0,0))-rise/(length(rise)+0.02));
#else
            float2 fold=pushed(q)*(float2(raised(q+float3(e,0,0)),raised(q+e*down))-lump)/e;
            float3 face=normalize(out_-float3(fold.x-slant,0,0)-fold.y*down);
#endif
            facing=saturate(facing+0.5*dot(face-out_,sun));
#ifdef PARCELS
            facing=saturate(0.35+0.65*dot(face,sun));
#endif
            covers=max(covers,0.51);
            float shade=0.6*towards+1.3*dense(q+1.5*across,other)+2.5*dense(q+4*across,other);
            float2 crossing=p.xz-b.rim.xy+b.sun.xz*max(q.y,0)/max(b.sun.y,0.02);
            float reached=smoothstep(-0.03,0.03,(lipAt(b,alongRim(b,crossing))-length(crossing))/b.rim.z);
            float3 dims=airUv(b,p);
            if(all(dims>0) && all(dims<1)) shade+=0.06*light.SampleLevel(linearClamp,dims,0).y;
            float3 sunny=sunlight*reached*(0.22*facing*exp(-1.1*shade)+0.16*exp(-0.15*shade));
#ifdef PARCELS
            shade=before(q,across,6);
            if(all(dims>0) && all(dims<1)) shade+=0.06*light.SampleLevel(linearClamp,dims,0).y;
            float slanting=smoothstep(0.1,0.5,dot(normalize(out_+float3(slant,0,0)),sun));
            sunny=sunlight*reached*(lerp(0.4,1,slanting)*0.24*facing*exp(-shade)+slanting*thrownOn(shade,0));
#endif
            float open=exp(-1.1*dense(q+float3(0,-0.5,0.7),other)-1.3*dense(q+float3(0,-1,2),other)-dense(q+float3(0,-1.5,4.5),other));
#ifdef PARCELS
            open=0;
            [unroll] for(int k=0;k<5;k++) {
                float3 way=normalize(k==0 ? float3(0,-0.2,1) : k==1 ? float3(0,-1,0.5) : k==2 ? float3(1,-0.3,0.6) : k==3 ? float3(-1,-0.3,0.6) : float3(0,0.8,0.8));
                open+=0.2*exp(-0.3*before(q,way,3));
            }
#endif
            covers=t/view.proj_px;
            open*=lerp(0.3,1,smoothstep(0.2,0.65,lump))*saturate(1+0.7*dot(face-out_,float3(0,-0.82,0.57)));
            float full=stream(q), age=fallen(q);
#ifdef PARCELS
            float4 shelves, steps, rills;
            ledges(noise,wrap,q.x,shelves,steps,rills);
            float whole=calm(shelves,steps,rills)*lerp(0.6,1,reached*slanting)+0.6*(1-reached*slanting);
            float white=smoothstep(whole,whole+lerp(0.4,0.6,reached*slanting),lerp(0.6,1,reached*slanting)*age+1.4*(lump-0.5)+lerp(4,0.5,reached*slanting)*full);
#else
            float white=smoothstep(0.1,1.1,age+0.8*full)*smoothstep(-0.35,0.35,1.1*full+0.7*(lump-0.5)+0.14*(age-1.2)-0.12*(1-reached));
#endif
#ifdef PARCELS
            float3 keeps=lerp(lerp(b.clear.rgb,b.foam.rgb,lerp(0.1,0.8,reached*slanting)*smoothstep(0.3,1.6,age)),b.foam.rgb,white);
#else
            float3 keeps=lerp(lerp(b.clear.rgb,b.foam.rgb,0.8*smoothstep(0.3,1.6,age)),b.foam.rgb,white);
#endif
#ifndef PARCELS
            keeps=lerp(keeps,0.5+0.5*b.foam.rgb,0.8*smoothstep(-0.05,0.35,full+0.5*(lump-0.5))*smoothstep(0.3,1,age));
            keeps=lerp(keeps,1,0.7*(1-reached)*smoothstep(0.6,0.95,lump+0.3*full));
#endif
            float often=lerp(1.35,1+0.8*(1-open*facing),reached);
#ifdef PARCELS
            often=lerp(1.8,0.75,0.5*open+0.5*exp(-0.3*shade))+0.3*(1-white);
            reached*=slanting;
            float stands=max(smoothstep(0.45,0.85,open),0.6*white);
            often=lerp(lerp(2,0.7,stands)+0.3*(1-white),often,reached);
            open=lerp(lerp(0.45,1,stands),open,reached);
            float3 about_=lerp(0.4*skylight+0.13*b.foam.rgg*sunlight,0.45*skylight+0.09*b.foam.rgg*sunlight,reached);
            lit=pow(keeps,often)*(sunny+about_*open+lerp(0.012,0.1,reached)*(1-open)*b.foam.rgg*sunlight);
            lit*=lerp(lerp(1,2.1,white),1,reached);
#else
            lit=pow(keeps,often)*(sunny+(skylight+0.09*(1-reached)*b.foam.rgb*sunlight)*(0.3+0.7*open));
#endif
            float glass=1-white;
            if(glass>0.02) {
                float3 at=toSheet(ray,n);
                float3 back=reflect(at,face), half_=normalize(sun-at);
#ifdef PARCELS
                back.y=-abs(back.y);
#endif
                float grazing=0.02+0.98*pow(1-saturate(-dot(at,face)),5), nh=saturate(dot(half_,face)), den=1-0.96*nh*nh;
#ifdef PARCELS
                glass*=0.4;
#endif
                lit+=0.35*glass*(grazing*open*skyDiffuse(fromSheet(back,n))+reached*exp(-shade)*sky.sun_illuminance.rgb*saturate(dot(sun,face))
                    *(0.02+0.98*pow(1-saturate(-dot(at,half_)),5))*0.04/(PI*den*den)/(4*max(0.15,-dot(at,face))));
            }
        }
        float alpha=1-exp(-(THICK*here+thin)*step);
        total+=tr*alpha*lit;
        seen+=tr*alpha*t;
        tr*=1-alpha;
        t+=step;
    }
    body.Store(c,float4(total,tr));
    if(tr>=0.995) { far.Store(c,0); return; }
    float3 p=origin+seen/(1-tr)*ray;
    float2 n=normalize(p.xz-b.rim.xy);
    far.Store(c,float4(seen/(1-tr),tr<0.5 ? b.pool.w*float3(-n.x*b.pool.y,-9.81*fallen(toJet(b,p)),-n.y*b.pool.y) : 0));
}
