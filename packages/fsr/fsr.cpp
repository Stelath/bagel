// The calls of AMD's FFX API that take more than Zig sees of its headers. What the images hold belongs to the engine.
#include <vulkan/vulkan.h>
#include <cfloat>
#include <cstdio>
#include <cstdlib>
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <api/include/vk/ffx_api_vk.h>
#include <upscalers/include/ffx_upscale.h>

struct Fsr {
    uint32_t size[2], out[2];
    HMODULE library;
    ffxContext context;
    PfnFfxDestroyContext destroy;
    PfnFfxDispatch dispatch;
};

extern "C" void fsr_close(Fsr *s) {
    if (s->context) s->destroy(&s->context, nullptr);
    if (s->library) FreeLibrary(s->library);
    std::free(s);
}

extern "C" Fsr *fsr_open(VkInstance instance, VkPhysicalDevice physical, VkDevice device, PFN_vkGetInstanceProcAddr get,
                         const uint32_t size[2], const uint32_t out[2]) {
    auto s = static_cast<Fsr *>(std::calloc(1, sizeof(Fsr)));
    if (!s) return nullptr;
    for (int k = 0; k < 2; k++) s->size[k] = size[k], s->out[k] = out[k];
    // Only from beside the game: a library of this name elsewhere may be anybody's.
    s->library = LoadLibraryExW(L"amd_fidelityfx_loader_vk.dll", nullptr, LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (s->library) {
        auto create = reinterpret_cast<PfnFfxCreateContext>(GetProcAddress(s->library, "ffxCreateContext"));
        s->dispatch = reinterpret_cast<PfnFfxDispatch>(GetProcAddress(s->library, "ffxDispatch"));
        s->destroy = reinterpret_cast<PfnFfxDestroyContext>(GetProcAddress(s->library, "ffxDestroyContext"));
        ffxCreateBackendVKDesc backend{};
        backend.header.type = FFX_API_CREATE_CONTEXT_DESC_TYPE_BACKEND_VK;
        backend.deviceContext = {device, physical, reinterpret_cast<PFN_vkGetDeviceProcAddr>(get(instance, "vkGetDeviceProcAddr"))};
        ffxCreateContextDescUpscaleVersion version{};
        version.header = {FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE_VERSION, &backend.header};
        version.version = FFX_UPSCALER_VERSION;
        ffxCreateContextDescUpscale p{};
        p.header = {FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE, &version.header};
        p.maxRenderSize = {size[0], size[1]};
        p.maxUpscaleSize = {out[0], out[1]};
        p.flags = FFX_UPSCALE_ENABLE_HIGH_DYNAMIC_RANGE | FFX_UPSCALE_ENABLE_DEPTH_INVERTED |
                  FFX_UPSCALE_ENABLE_DEPTH_INFINITE | FFX_UPSCALE_ENABLE_AUTO_EXPOSURE;
        if (create && s->dispatch && s->destroy) {
            auto result = create(&s->context, &p.header, nullptr);
            if (result == 0) return s;
            std::fprintf(stderr, "fsr: create: %u\n", unsigned(result));
        }
    }
    fsr_close(s);
    return nullptr;
}

// Colour, depth, motion and what is written, in this order.
extern "C" bool fsr_draw(Fsr *s, VkCommandBuffer commands, const VkImage images[4], const float jitter[2], bool reset,
                         float near_plane, float fov_y, float milliseconds) {
    const VkFormat formats[] = {VK_FORMAT_R16G16B16A16_SFLOAT, VK_FORMAT_D32_SFLOAT, VK_FORMAT_R16G16_SFLOAT, VK_FORMAT_R16G16B16A16_SFLOAT};
    FfxApiResource r[4];
    for (int k = 0; k < 4; k++) {
        const uint32_t *size = k == 3 ? s->out : s->size;
        VkImageCreateInfo info{};
        info.imageType = VK_IMAGE_TYPE_2D;
        info.extent = {size[0], size[1], 1};
        info.format = formats[k];
        info.arrayLayers = info.mipLevels = 1;
        info.usage = VK_IMAGE_USAGE_SAMPLED_BIT | (k == 1 ? VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT : k == 3 ? VK_IMAGE_USAGE_STORAGE_BIT : VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT);
        r[k] = ffxApiGetResourceVK(images[k], ffxApiGetImageResourceDescriptionVK(images[k], info, 0),
                                   k == 3 ? FFX_API_RESOURCE_STATE_UNORDERED_ACCESS : FFX_API_RESOURCE_STATE_COMPUTE_READ);
    }
    ffxDispatchDescUpscale e{};
    e.header.type = FFX_API_DISPATCH_DESC_TYPE_UPSCALE;
    e.commandList = commands;
    e.color = r[0];
    e.depth = r[1];
    e.motionVectors = r[2];
    e.output = r[3];
    e.renderSize = {s->size[0], s->size[1]};
    e.upscaleSize = {s->out[0], s->out[1]};
    e.jitterOffset = {jitter[0], jitter[1]};
    e.motionVectorScale = {1, 1};
    e.frameTimeDelta = milliseconds;
    e.preExposure = 1;
    e.reset = reset;
    // Depth is reversed and has no end: the two change places.
    e.cameraNear = FLT_MAX;
    e.cameraFar = near_plane;
    e.cameraFovAngleVertical = fov_y;
    e.viewSpaceToMetersFactor = 1;
    return s->dispatch(&s->context, &e.header) == 0;
}
