// The calls of NVIDIA's NGX that take more than Zig sees of its headers. What the images hold belongs to the engine.
#include <vulkan/vulkan.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <nvsdk_ngx_helpers_vk.h>
#include <nvsdk_ngx_helpers_dlssg_vk.h>

// A game that ships gives itself another: any GUID.
static const char project[] = "9f3df7c0-f2b1-4cd7-8945-faab2fd78f48";
static const char engine[] = "1";

// Super Resolution or Frame Generation.
struct Dlss {
    VkDevice device;
    NVSDK_NGX_Handle *handle;
    NVSDK_NGX_Parameter *parameters;
    uint32_t size[2], out[2];
    VkFormat shown;
};
// NGX is begun once for a device, however many of its features are at work.
static int users;

static bool did(const char *what, NVSDK_NGX_Result result) {
    if (NVSDK_NGX_SUCCEED(result)) return true;
    std::fprintf(stderr, "dlss: %s: 0x%08x\n", what, unsigned(result));
    return false;
}

extern "C" const VkExtensionProperties *dlss_extensions(VkInstance instance, VkPhysicalDevice physical, bool frames, uint32_t *count) {
    NVSDK_NGX_FeatureCommonInfo common{};
    NVSDK_NGX_FeatureDiscoveryInfo info{};
    info.SDKVersion = NVSDK_NGX_Version_API;
    info.FeatureID = frames ? NVSDK_NGX_Feature_FrameGeneration : NVSDK_NGX_Feature_SuperSampling;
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
    if (s->device && --users == 0) NVSDK_NGX_VULKAN_Shutdown1(s->device);
    std::free(s);
}

// `shown` is the finished picture's format for Frame Generation, and undefined for Super Resolution.
extern "C" Dlss *dlss_open(VkInstance instance, VkPhysicalDevice physical, VkDevice device, PFN_vkGetInstanceProcAddr get,
                           VkCommandBuffer commands, const uint32_t size[2], const uint32_t out[2], VkFormat shown) {
    auto s = static_cast<Dlss *>(std::calloc(1, sizeof(Dlss)));
    if (!s) return nullptr;
    for (int k = 0; k < 2; k++) s->size[k] = size[k], s->out[k] = out[k];
    auto get_device = reinterpret_cast<PFN_vkGetDeviceProcAddr>(get(instance, "vkGetDeviceProcAddr"));
    s->shown = shown;
    if (users > 0 || did("init", NVSDK_NGX_VULKAN_Init_with_ProjectID(project, NVSDK_NGX_ENGINE_TYPE_CUSTOM, engine, L".", instance, physical, device, get, get_device))) {
        s->device = device;
        users++;
        int runs = 0;
        if (did("parameters", NVSDK_NGX_VULKAN_GetCapabilityParameters(&s->parameters)) &&
            did("available", NVSDK_NGX_Parameter_GetI(s->parameters, shown ? NVSDK_NGX_Parameter_FrameGeneration_Available : NVSDK_NGX_Parameter_SuperSampling_Available, &runs)) && runs) {
            if (shown) {
                NVSDK_NGX_DLSSG_Create_Params p{};
                p.Width = out[0], p.Height = out[1], p.RenderWidth = size[0], p.RenderHeight = size[1];
                p.NativeBackbufferFormat = shown;
                // The helper for Vulkan leaves these two out.
                NVSDK_NGX_Parameter_SetUI(s->parameters, NVSDK_NGX_DLSSG_Parameter_InternalWidth, size[0]);
                NVSDK_NGX_Parameter_SetUI(s->parameters, NVSDK_NGX_DLSSG_Parameter_InternalHeight, size[1]);
                if (did("create", NGX_VK_CREATE_DLSSG(commands, 1, 1, &s->handle, s->parameters, &p))) return s;
                dlss_close(s);
                return nullptr;
            }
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

static void images_of(const Dlss *s, int count, const VkImage images[], const VkImageView views[], VkFormat color, VkFormat output, const uint32_t color_size[2], NVSDK_NGX_Resource_VK r[]) {
    const VkFormat formats[] = {color, VK_FORMAT_D32_SFLOAT, VK_FORMAT_R16G16_SFLOAT, output, VK_FORMAT_R32_SFLOAT};
    const uint32_t one[2] = {1, 1};
    const uint32_t *sizes[] = {color_size, s->size, s->size, s->out, one};
    for (int k = 0; k < count; k++) {
        VkImageSubresourceRange all{VkImageAspectFlags(k == 1 ? VK_IMAGE_ASPECT_DEPTH_BIT : VK_IMAGE_ASPECT_COLOR_BIT), 0, 1, 0, 1};
        r[k] = NVSDK_NGX_Create_ImageView_Resource_VK(views[k], images[k], all, formats[k], sizes[k][0], sizes[k][1], k == 3);
    }
}

// Colour, depth, motion, what is written and the exposure, in this order.
extern "C" bool dlss_draw(Dlss *s, VkCommandBuffer commands, const VkImage images[5], const VkImageView views[5],
                          const float jitter[2], bool reset, float milliseconds) {
    NVSDK_NGX_Resource_VK r[5];
    images_of(s, 5, images, views, VK_FORMAT_R16G16B16A16_SFLOAT, VK_FORMAT_R16G16B16A16_SFLOAT, s->size, r);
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

struct Camera {
    float eye[3], axes[3][3], to_last[4][4], from_last[4][4];
    float near, fov_y;
};

// The finished picture, depth, motion, the picture half way from the last one to it and, if there is one, the glass's bend.
extern "C" bool dlss_frames_draw(Dlss *s, VkCommandBuffer commands, const VkImage images[5], const VkImageView views[5],
                                 const Camera *camera, bool reset) {
    NVSDK_NGX_Resource_VK r[4];
    images_of(s, 4, images, views, s->shown, s->shown, s->out, r);
    NVSDK_NGX_VK_DLSSG_Eval_Params e{};
    e.pBackbuffer = &r[0];
    e.pDepth = &r[1];
    e.pMVecs = &r[2];
    e.pOutputInterpFrame = &r[3];
    NVSDK_NGX_Resource_VK bent;
    if (images[4]) {
        bent = NVSDK_NGX_Create_ImageView_Resource_VK(views[4], images[4], {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}, VK_FORMAT_R16G16B16A16_SFLOAT, (s->out[0] + 1) / 2, (s->out[1] + 1) / 2, false);
        e.pBidirectionalDistortionField = &bent;
    }
    // NGX multiplies rows by matrices whose rows lie together in memory: Bagel's columns, which do.
    const float y = std::tan(camera->fov_y / 2), x = y * s->out[0] / s->out[1], n = camera->near;
    float to_clip[4][4] = {{1 / x}, {0, 1 / y}, {0, 0, 0, -1}, {0, 0, n, 0}};
    float from_clip[4][4] = {{x}, {0, y}, {0, 0, 0, 1 / n}, {0, 0, -1, 0}};
    float same[4][4] = {{1}, {0, 1}, {0, 0, 1}, {0, 0, 0, 1}};
    NVSDK_NGX_DLSSG_Opt_Eval_Params o{};
    o.multiFrameCount = o.multiFrameIndex = 1;
    std::memcpy(o.cameraViewToClip, to_clip, sizeof to_clip);
    std::memcpy(o.clipToCameraView, from_clip, sizeof from_clip);
    std::memcpy(o.clipToLensClip, same, sizeof same);
    std::memcpy(o.clipToPrevClip, camera->to_last, sizeof same);
    std::memcpy(o.prevClipToClip, camera->from_last, sizeof same);
    o.mvecScale[0] = o.mvecScale[1] = 1;
    std::memcpy(o.cameraPos, camera->eye, sizeof camera->eye);
    std::memcpy(o.cameraRight, camera->axes[0], sizeof camera->eye);
    std::memcpy(o.cameraUp, camera->axes[1], sizeof camera->eye);
    std::memcpy(o.cameraFwd, camera->axes[2], sizeof camera->eye);
    o.motionVectorsInvalidValue = 1e9f; // All are valid, 0 too.
    o.cameraNear = n;
    o.cameraFar = 1e6f; // There is none.
    o.cameraFOV = camera->fov_y;
    o.cameraAspectRatio = x / y;
    o.depthInverted = true;
    o.cameraMotionIncluded = true;
    o.reset = reset;
    return did("evaluate", NGX_VK_EVALUATE_DLSSG(commands, s->handle, s->parameters, &e, &o));
}
