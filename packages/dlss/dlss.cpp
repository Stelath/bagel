// The calls of NVIDIA's NGX that take more than Zig sees of its headers. What the images hold belongs to the engine.
#include <vulkan/vulkan.h>
#include <cstdio>
#include <cstdlib>
#include <nvsdk_ngx_helpers_vk.h>

// A game that ships gives itself another: any GUID.
static const char project[] = "9f3df7c0-f2b1-4cd7-8945-faab2fd78f48";
static const char engine[] = "1";

struct Dlss {
    VkDevice device;
    NVSDK_NGX_Handle *handle;
    NVSDK_NGX_Parameter *parameters;
    uint32_t size[2], out[2];
};

static bool did(const char *what, NVSDK_NGX_Result result) {
    if (NVSDK_NGX_SUCCEED(result)) return true;
    std::fprintf(stderr, "dlss: %s: 0x%08x\n", what, unsigned(result));
    return false;
}

extern "C" const VkExtensionProperties *dlss_extensions(VkInstance instance, VkPhysicalDevice physical, uint32_t *count) {
    NVSDK_NGX_FeatureCommonInfo common{};
    NVSDK_NGX_FeatureDiscoveryInfo info{};
    info.SDKVersion = NVSDK_NGX_Version_API;
    info.FeatureID = NVSDK_NGX_Feature_SuperSampling;
    info.Identifier.IdentifierType = NVSDK_NGX_Application_Identifier_Type_Project_Id;
    info.Identifier.v.ProjectDesc = {project, NVSDK_NGX_ENGINE_TYPE_CUSTOM, engine};
    info.ApplicationDataPath = L".";
    info.FeatureInfo = &common;
    VkExtensionProperties *list = nullptr;
    auto result = instance ? NVSDK_NGX_VULKAN_GetFeatureDeviceExtensionRequirements(instance, physical, &info, count, &list)
                           : NVSDK_NGX_VULKAN_GetFeatureInstanceExtensionRequirements(&info, count, &list);
    static const VkExtensionProperties none{};
    return !did("extensions", result) ? nullptr : *count ? list : &none;
}

extern "C" void dlss_close(Dlss *s) {
    if (s->handle) NVSDK_NGX_VULKAN_ReleaseFeature(s->handle);
    if (s->parameters) NVSDK_NGX_VULKAN_DestroyParameters(s->parameters);
    if (s->device) NVSDK_NGX_VULKAN_Shutdown1(s->device);
    std::free(s);
}

extern "C" Dlss *dlss_open(VkInstance instance, VkPhysicalDevice physical, VkDevice device, PFN_vkGetInstanceProcAddr get,
                           VkCommandBuffer commands, const uint32_t size[2], const uint32_t out[2]) {
    auto s = static_cast<Dlss *>(std::calloc(1, sizeof(Dlss)));
    if (!s) return nullptr;
    for (int k = 0; k < 2; k++) s->size[k] = size[k], s->out[k] = out[k];
    auto get_device = reinterpret_cast<PFN_vkGetDeviceProcAddr>(get(instance, "vkGetDeviceProcAddr"));
    if (did("init", NVSDK_NGX_VULKAN_Init_with_ProjectID(project, NVSDK_NGX_ENGINE_TYPE_CUSTOM, engine, L".", instance, physical, device, get, get_device))) {
        s->device = device;
        int runs = 0;
        if (did("parameters", NVSDK_NGX_VULKAN_GetCapabilityParameters(&s->parameters)) &&
            did("available", NVSDK_NGX_Parameter_GetI(s->parameters, NVSDK_NGX_Parameter_SuperSampling_Available, &runs)) && runs) {
            float ratio = float(out[1]) / float(size[1]);
            NVSDK_NGX_DLSS_Create_Params p{};
            p.Feature = {size[0], size[1], out[0], out[1],
                         ratio <= 1 ? NVSDK_NGX_PerfQuality_Value_DLAA : ratio < 1.6f ? NVSDK_NGX_PerfQuality_Value_MaxQuality
                         : ratio < 1.9f ? NVSDK_NGX_PerfQuality_Value_Balanced : ratio < 2.5f ? NVSDK_NGX_PerfQuality_Value_MaxPerf
                         : NVSDK_NGX_PerfQuality_Value_UltraPerformance};
            p.InFeatureCreateFlags = NVSDK_NGX_DLSS_Feature_Flags_IsHDR | NVSDK_NGX_DLSS_Feature_Flags_MVLowRes |
                                     NVSDK_NGX_DLSS_Feature_Flags_DepthInverted;
            if (did("create", NGX_VULKAN_CREATE_DLSS_EXT1(device, commands, 1, 1, &s->handle, s->parameters, &p))) return s;
        }
    }
    dlss_close(s);
    return nullptr;
}

// Colour, depth, motion, what is written and the exposure, in this order.
extern "C" bool dlss_draw(Dlss *s, VkCommandBuffer commands, const VkImage images[5], const VkImageView views[5],
                          const float jitter[2], bool reset, float milliseconds) {
    const VkFormat formats[] = {VK_FORMAT_R16G16B16A16_SFLOAT, VK_FORMAT_D32_SFLOAT, VK_FORMAT_R16G16_SFLOAT, VK_FORMAT_R16G16B16A16_SFLOAT, VK_FORMAT_R32_SFLOAT};
    const uint32_t one[2] = {1, 1};
    NVSDK_NGX_Resource_VK r[5];
    for (int k = 0; k < 5; k++) {
        const uint32_t *size = k == 4 ? one : k == 3 ? s->out : s->size;
        VkImageSubresourceRange all{VkImageAspectFlags(k == 1 ? VK_IMAGE_ASPECT_DEPTH_BIT : VK_IMAGE_ASPECT_COLOR_BIT), 0, 1, 0, 1};
        r[k] = NVSDK_NGX_Create_ImageView_Resource_VK(views[k], images[k], all, formats[k], size[0], size[1], k == 3);
    }
    NVSDK_NGX_VK_DLSS_Eval_Params e{};
    e.Feature.pInColor = &r[0];
    e.pInDepth = &r[1];
    e.pInMotionVectors = &r[2];
    e.Feature.pInOutput = &r[3];
    e.pInExposureTexture = &r[4];
    e.InJitterOffsetX = jitter[0];
    e.InJitterOffsetY = jitter[1];
    e.InMVScaleX = e.InMVScaleY = 1;
    e.InRenderSubrectDimensions = {s->size[0], s->size[1]};
    e.InReset = reset;
    e.InFrameTimeDeltaInMsec = milliseconds;
    return did("evaluate", NGX_VULKAN_EVALUATE_DLSS_EXT(commands, s->handle, s->parameters, &e));
}
