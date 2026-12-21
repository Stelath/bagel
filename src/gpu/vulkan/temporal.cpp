// Optional SDK boundary. Vulkan images are borrowed until the submitted work completes.
#include <vulkan/vulkan.h>
#include <cstdlib>
#ifdef BAGEL_FSR
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <api/include/vk/ffx_api_vk.h>
#include <upscalers/include/ffx_upscale.h>
#endif
#ifdef BAGEL_DLSS
#include <nvsdk_ngx_helpers_vk.h>
static const char project[] = "9f3df7c0-f2b1-4cd7-8945-faab2fd78f48";

extern "C" bool bagel_ngx_extensions(VkInstance instance, VkPhysicalDevice physical,
                                      uint32_t *count, VkExtensionProperties **extensions) {
    NVSDK_NGX_FeatureDiscoveryInfo info{};
    info.SDKVersion = NVSDK_NGX_Version_API;
    info.FeatureID = NVSDK_NGX_Feature_SuperSampling;
    info.Identifier.IdentifierType = NVSDK_NGX_Application_Identifier_Type_Project_Id;
    info.Identifier.v.ProjectDesc = {project, NVSDK_NGX_ENGINE_TYPE_CUSTOM, "Bagel 1"};
    info.ApplicationDataPath = L".";
    auto result = instance
        ? NVSDK_NGX_VULKAN_GetFeatureDeviceExtensionRequirements(instance, physical, &info, count, extensions)
        : NVSDK_NGX_VULKAN_GetFeatureInstanceExtensionRequirements(&info, count, extensions);
    return NVSDK_NGX_SUCCEED(result);
}
#endif

struct Temporal {
    uint32_t w,h,width,height;
#ifdef BAGEL_DLSS
    VkDevice ngx;
    NVSDK_NGX_Handle *handle;
    NVSDK_NGX_Parameter *parameters;
#endif
#ifdef BAGEL_FSR
    HMODULE library;
    ffxContext context;
    PfnFfxDestroyContext destroy;
    PfnFfxDispatch dispatch;
#endif
};

extern "C" void bagel_release(Temporal *s) {
    if (!s) return;
#ifdef BAGEL_DLSS
    if (s->handle) NVSDK_NGX_VULKAN_ReleaseFeature(s->handle);
    if (s->parameters) NVSDK_NGX_VULKAN_DestroyParameters(s->parameters);
    if (s->ngx) NVSDK_NGX_VULKAN_Shutdown1(s->ngx);
#endif
#ifdef BAGEL_FSR
    if (s->context && s->destroy) s->destroy(&s->context, nullptr);
    if (s->library) FreeLibrary(s->library);
#endif
    std::free(s);
}

extern "C" Temporal *bagel_create(bool dlss, VkInstance instance, VkPhysicalDevice physical,
                                   VkDevice device, VkCommandBuffer cmd, PFN_vkGetInstanceProcAddr get,
                                   uint32_t w, uint32_t h, uint32_t width, uint32_t height) {
    auto s = static_cast<Temporal*>(std::calloc(1,sizeof(Temporal)));
    if (!s) return nullptr;
    s->w=w; s->h=h; s->width=width; s->height=height;
    auto gdpa = reinterpret_cast<PFN_vkGetDeviceProcAddr>(get(instance,"vkGetDeviceProcAddr"));
#ifdef BAGEL_DLSS
    if (dlss && NVSDK_NGX_SUCCEED(NVSDK_NGX_VULKAN_Init_with_ProjectID(project,
            NVSDK_NGX_ENGINE_TYPE_CUSTOM,"Bagel 1",L".",instance,physical,device,get,gdpa))) {
        s->ngx = device;
        int available = 0;
        if (NVSDK_NGX_SUCCEED(NVSDK_NGX_VULKAN_GetCapabilityParameters(&s->parameters)) &&
            NVSDK_NGX_SUCCEED(NVSDK_NGX_Parameter_GetI(s->parameters,NVSDK_NGX_Parameter_SuperSampling_Available,&available)) && available) {
            NVSDK_NGX_DLSS_Create_Params p{};
            p.Feature = {w,h,width,height,w==width && h==height ? NVSDK_NGX_PerfQuality_Value_DLAA : NVSDK_NGX_PerfQuality_Value_MaxQuality};
            p.InFeatureCreateFlags = NVSDK_NGX_DLSS_Feature_Flags_IsHDR | NVSDK_NGX_DLSS_Feature_Flags_MVLowRes |
                NVSDK_NGX_DLSS_Feature_Flags_DepthInverted | NVSDK_NGX_DLSS_Feature_Flags_AutoExposure;
            if (NVSDK_NGX_SUCCEED(NGX_VULKAN_CREATE_DLSS_EXT1(device,cmd,1,1,&s->handle,s->parameters,&p))) return s;
        }
    }
#endif
#ifdef BAGEL_FSR
    if (!dlss) {
        s->library = LoadLibraryExW(L"amd_fidelityfx_loader_vk.dll",nullptr,LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (s->library) {
            auto create = reinterpret_cast<PfnFfxCreateContext>(GetProcAddress(s->library,"ffxCreateContext"));
            s->dispatch = reinterpret_cast<PfnFfxDispatch>(GetProcAddress(s->library,"ffxDispatch"));
            s->destroy = reinterpret_cast<PfnFfxDestroyContext>(GetProcAddress(s->library,"ffxDestroyContext"));
            ffxCreateBackendVKDesc backend{};
            backend.header.type = FFX_API_CREATE_CONTEXT_DESC_TYPE_BACKEND_VK;
            backend.deviceContext = {device,physical,gdpa};
            ffxCreateContextDescUpscaleVersion version{};
            version.header = {FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE_VERSION,&backend.header};
            version.version = FFX_UPSCALER_VERSION;
            ffxCreateContextDescUpscale p{};
            p.header = {FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE,&version.header};
            p.maxRenderSize = {w,h};
            p.maxUpscaleSize = {width,height};
            p.flags = FFX_UPSCALE_ENABLE_HIGH_DYNAMIC_RANGE | FFX_UPSCALE_ENABLE_DEPTH_INVERTED |
                      FFX_UPSCALE_ENABLE_DEPTH_INFINITE | FFX_UPSCALE_ENABLE_AUTO_EXPOSURE;
            if (create && s->dispatch && s->destroy && create(&s->context,&p.header,nullptr)==0) return s;
        }
    }
#endif
    bagel_release(s);
    return nullptr;
}

extern "C" bool bagel_temporal(Temporal *s, VkCommandBuffer cmd, const VkImage *images, const VkImageView *views,
                                float jx,float jy, bool reset, float nearPlane, float fov, float ms) {
    const VkFormat formats[] = {VK_FORMAT_R16G16B16A16_SFLOAT,VK_FORMAT_D32_SFLOAT,VK_FORMAT_R16G16_SFLOAT,VK_FORMAT_R16G16B16A16_SFLOAT};
#ifdef BAGEL_DLSS
    if (s->handle) {
        NVSDK_NGX_Resource_VK r[4];
        for (int k=0;k<4;k++) {
            VkImageSubresourceRange range{k==1?VK_IMAGE_ASPECT_DEPTH_BIT:VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
            r[k]=NVSDK_NGX_Create_ImageView_Resource_VK(views[k],images[k],range,formats[k],k==3?s->width:s->w,k==3?s->height:s->h,k==3);
        }
        NVSDK_NGX_VK_DLSS_Eval_Params e{};
        e.Feature.pInColor=&r[0]; e.Feature.pInOutput=&r[3];
        e.pInDepth=&r[1]; e.pInMotionVectors=&r[2];
        e.InJitterOffsetX=jx; e.InJitterOffsetY=jy;
        e.InMVScaleX=e.InMVScaleY=1;
        e.InPreExposure=e.InExposureScale=1;
        e.InRenderSubrectDimensions={s->w,s->h};
        e.InReset=reset;
        e.InFrameTimeDeltaInMsec=ms;
        return NVSDK_NGX_SUCCEED(NGX_VULKAN_EVALUATE_DLSS_EXT(cmd,s->handle,s->parameters,&e));
    }
#endif
#ifdef BAGEL_FSR
    if (s->context) {
        FfxApiResource r[4];
        for(int k=0;k<4;k++){
            VkImageCreateInfo info{};
            info.imageType=VK_IMAGE_TYPE_2D;
            info.extent={k==3?s->width:s->w,k==3?s->height:s->h,1};
            info.format=formats[k];
            info.arrayLayers=info.mipLevels=1;
            info.usage=VK_IMAGE_USAGE_SAMPLED_BIT | (k==1?VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT:VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT);
            if(k==3)info.usage|=VK_IMAGE_USAGE_STORAGE_BIT;
            auto desc=ffxApiGetImageResourceDescriptionVK(images[k],info,0);
            r[k]=ffxApiGetResourceVK(images[k],desc,k==3?FFX_API_RESOURCE_STATE_UNORDERED_ACCESS:FFX_API_RESOURCE_STATE_COMPUTE_READ);
        }
        ffxDispatchDescUpscale e{};
        e.header.type=FFX_API_DISPATCH_DESC_TYPE_UPSCALE;
        e.commandList=cmd;
        e.color=r[0]; e.depth=r[1]; e.motionVectors=r[2]; e.output=r[3];
        e.renderSize={s->w,s->h}; e.upscaleSize={s->width,s->height};
        e.jitterOffset={jx,jy}; e.motionVectorScale={1,1};
        e.frameTimeDelta=ms; e.preExposure=1; e.reset=reset;
        e.cameraNear=3.402823466e+38F; e.cameraFar=nearPlane;
        e.cameraFovAngleVertical=fov;
        e.viewSpaceToMetersFactor=1;
        return s->dispatch(&s->context,&e.header)==0;
    }
#endif
    return false;
}
