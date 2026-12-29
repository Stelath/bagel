// The falling water at the picture's own size, out of the quarter of its pixels that shaders/cascadevolume.slang marched
// this frame and what those before it left, which falls with the water. The anti-aliasing cannot do that: it clips what it
// keeps to a picture that would already be smooth.
// With HAZE the same for the spray's march at half the picture's size (shaders/cascademist.slang): what is marched stands as it is, and the rest is
// what the frames before left there, or lies between.
import shared;
import cascade;
ConstantBuffer<View> view;
ConstantBuffer<Basin> b;
Texture2D<float4> body;
Texture2D<float4> far;
Texture2D<float4> before;
SamplerState linearClamp;
[format("rgba16f")] WTexture2D<float4> kept;
#ifdef HAZE
[format("rgba16f")] WTexture2D<float4> away; // x how far off the spray is that is seen, in metres
#else
[format("rgba16f")] WTexture2D<float4> stood; // at half the picture's size: x how far off the falling water is, y what it lets through, for the next frame's spray
#endif

#ifdef HAZE
static const float HALF=2;
#else
static const float HALF=1;
#endif
/// What was kept at `px`, in pixels: Catmull-Rom from five taps, as shaders/taa.slang reads its history.
float4 sharp(float2 px) {
    float2 size=ceil(view.size/HALF);
    float2 t1=floor(px-0.5)+0.5, f=px-t1;
    float2 w0=f*(-0.5+f*(1-0.5*f)), w1=1+f*f*(-2.5+1.5*f), w2=f*(0.5+f*(2-1.5*f)), w3=f*f*(-0.5+0.5*f), w=w1+w2;
    float2 t0=(t1-1)/size, t=(t1+w2/w)/size, t3=(t1+2)/size;
    float4 sum=before.SampleLevel(linearClamp,float2(t.x,t0.y),0)*(w.x*w0.y)
        +before.SampleLevel(linearClamp,float2(t0.x,t.y),0)*(w0.x*w.y)
        +before.SampleLevel(linearClamp,t,0)*(w.x*w.y)
        +before.SampleLevel(linearClamp,float2(t3.x,t.y),0)*(w3.x*w.y)
        +before.SampleLevel(linearClamp,float2(t.x,t3.y),0)*(w.x*w3.y);
    return sum/(w.x*w0.y+w0.x*w.y+w.x*w.y+w3.x*w.y+w.x*w3.y);
}

[shader("compute")]
[numthreads(256,1,1)]
void cs_main(uint3 id:SV_DispatchThreadID) {
    uint2 size=uint2(ceil(view.size/HALF));
    uint2 p=uint2(id.x%size.x,id.x/size.x);
    if(p.y>=size.y) return;
#ifdef HAZE
    float each=b.take.x>1 ? 2 : 1;
#else
    float each=b.weft.w;
#endif
    int2 last=int2((size+uint(each)-1)/uint(each))-1;
    // Texel c of the march went through pixel each*c + turn.xy, which was drawn turn.zw off its place.
#ifdef HAZE
    float2 at=(float2(p)-(each>1 ? quarter(b) : float2(0)))/each;
#else
    float2 at=(float2(p)-b.turn.xy-b.turn.zw)/each;
#endif
    int2 c=int2(floor(at+0.5));
    float4 now=0, low=1e9, high=0;
    float nearest=1e9;
    float3 moved=0;
    [unroll] for(int y=-1;y<=1;y++) [unroll] for(int x=-1;x<=1;x++) {
        int3 k=int3(clamp(c+int2(x,y),0,last),0);
        float4 v=body.Load(k);
        float2 w=saturate(1-abs(float2(c+int2(x,y))-at));
        now+=w.x*w.y*v;
        low=min(low,v);
        high=max(high,v);
        // The edges of near water go with it; what is mostly air says nothing of how it moves.
        float4 there=far.Load(k);
        float away=v.a<0.5 ? there.x : 1e6+there.x;
        if(there.x>0 && away<nearest) { nearest=away; moved=there.yzw; }
    }
    if(nearest<1e8) {
        if(nearest>=1e6) nearest-=1e6;
        float3 was=view.eye.xyz+nearest*viewRay(view,HALF*(float2(p)+0.5)-b.turn.zw)-moved;
        float4 clip=mul(b.was,float4(was,1));
        float2 uv=clip.xy/max(clip.w,1e-6)*float2(0.5,-0.5)+0.5;
        if(clip.w>0 && all(uv>=0) && all(uv<=1)) {
            // A thread may lie between what was marched.
            float4 more=0.25*(high-low);
            float4 then=clamp(sharp(uv*size),low-more,high+more);
#ifndef HAZE
            // Right below the crest the water that came down has left sky behind, and above it there is none: its edge stands still.
            if(each>1 && now.a<0.5 && then.a>now.a+0.2) {
                clip=mul(b.was,float4(was+moved,1));
                uv=clip.xy/max(clip.w,1e-6)*float2(0.5,-0.5)+0.5;
                float4 still=clamp(sharp(uv*size),low-more,high+more);
                if(still.a<then.a) then=still;
            }
#endif
            // Marched through this very pixel it counts, and else it is a guess from its neighbours.
            float2 own=saturate(1-2*abs(float2(c)-at));
#ifdef HAZE
            now=lerp(then,now,each<2 ? 1 : lerp(0.1,1,own.x*own.y));
#else
            now=lerp(then,now,each<2 ? 0.4 : lerp(0.05,0.45,own.x*own.y));
#endif
        }
    }
    kept.Store(p,max(now,0));
#ifdef HAZE
    away.Store(p,each<2 ? far.Load(int3(p,0)).x : nearest<1e8 ? nearest : 0);
#else
    int3 there=int3(p/uint(each),0);
    if(all(p%2==0)) stood.Store(p/2,float4(far.Load(there).x,body.Load(there).a,0,0));
#endif
}
