// FSR built from AMD's sources, which its prebuilt libraries are not there for: the calls that take more than Zig sees of its
// headers, and the shaders that AMD's Vulkan code asks for. What the images hold belongs to the engine.
#include "fsr_source.h"
#include <cfloat>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <FidelityFX/host/backends/vk/ffx_vk.h>
#include <FidelityFX/host/ffx_fsr3upscaler.h>
#include <FidelityFX/host/ffx_frameinterpolation.h>
#include <FidelityFX/host/ffx_opticalflow.h>
#include <ffx_shader_blobs.h>
#include "fsr_shaders.h"

#define X(name) PFN_##name name;
FSR_VULKAN(X)
#undef X

// One kind of a shader's resources, as AMD's blob has them.
struct Bound {
    std::vector<const char *> names;
    std::vector<uint32_t> bindings, counts, spaces;
};

// AMD's own build writes these lists beside each shader; here they are read from the SPIR-V when a pipeline is made. The
// backend copies what it needs before it asks for the next.
extern "C" FfxErrorCode ffxGetPermutationBlobByIndex(FfxEffect effect, FfxPass pass, FfxBindStage, uint32_t, FfxShaderBlob *out) {
    const uint32_t *words = nullptr;
    uint32_t size = 0;
    for (const auto &s : shaders)
        if (s.effect == effect && s.pass == pass) words = s.words, size = s.size;
    if (!words) return FFX_ERROR_INVALID_ENUM;
    struct Id {
        const char *name = "";
        uint32_t op = 0, args[7] = {}, binding = 0, set = 0;
        bool read_only = false;
    };
    std::vector<Id> ids(words[3]);
    static Bound uniforms, sampled, stored, read, written;
    for (Bound *b : {&uniforms, &sampled, &stored, &read, &written}) *b = {};
    for (const uint32_t *w = words + 5, *end = words + size / 4; w < end; w += w[0] >> 16) {
        const uint32_t op = w[0] & 0xffff, count = w[0] >> 16;
        const auto keep = [&](uint32_t id) {
            ids[id].op = op;
            for (uint32_t k = 1; k < count && k <= 7; k++) ids[id].args[k - 1] = w[k];
        };
        switch (op) {
        case 5: ids[w[1]].name = reinterpret_cast<const char *>(w + 2); break;  // OpName
        case 71:                                                               // OpDecorate
            if (w[2] == 33) ids[w[1]].binding = w[3];
            if (w[2] == 34) ids[w[1]].set = w[3];
            if (w[2] == 24) ids[w[1]].read_only = true;
            break;
        case 72: if (w[3] == 24) ids[w[1]].read_only = true; break;  // OpMemberDecorate, of a block's struct
        case 25: case 26: case 28: case 30: case 32: keep(w[1]); break;  // the types: image, sampler, array, struct, pointer
        case 43: keep(w[2]); break;                                      // OpConstant
        case 59: {                                                       // OpVariable
            const Id &variable = ids[w[2]];
            const uint32_t storage = w[3];
            if (storage != 0 && storage != 2 && storage != 12) break;  // constants, uniforms and buffers
            Id type = ids[ids[w[1]].args[2]];
            uint32_t many = 1;
            if (type.op == 28) many = ids[type.args[2]].args[2], type = ids[type.args[1]];
            Bound *to = type.op == 25 ? (type.args[6] == 1 ? &sampled : &stored)
                      : type.op != 30 ? nullptr  // the backend makes the samplers itself
                      : storage == 2  ? &uniforms
                      : type.read_only || variable.read_only ? &read : &written;
            if (!to) break;
            to->names.push_back(variable.name);
            to->bindings.push_back(variable.binding);
            to->counts.push_back(many);
            to->spaces.push_back(variable.set);
            break;
        }
        }
    }
#define FSR_COUNT(b) uint32_t(b.names.size())
#define FSR_LISTS(b) b.names.data(), b.bindings.data(), b.counts.data(), b.spaces.data()
    const FfxShaderBlob blob = {reinterpret_cast<const uint8_t *>(words), size, FSR_COUNT(uniforms), FSR_COUNT(sampled), FSR_COUNT(stored), FSR_COUNT(read), FSR_COUNT(written), 0, 0,
                                FSR_LISTS(uniforms), FSR_LISTS(sampled), FSR_LISTS(stored), FSR_LISTS(read), FSR_LISTS(written)};
    std::memcpy(static_cast<void *>(out), &blob, sizeof blob);  // its counts are const
    return FFX_OK;
}

extern "C" FfxErrorCode ffxIsWave64(FfxEffect, uint32_t, bool &is) {
    is = false;
    return FFX_OK;
}

// AMD's swapchain is left out: the engine shows the pictures itself.
FFX_API FfxErrorCode ffxSetFrameGenerationConfigToSwapchainVK(FfxFrameGenerationConfig const *) { return FFX_ERROR_INVALID_ARGUMENT; }

namespace {

bool good(FfxErrorCode code, const char *what) {
    if (code != FFX_OK) std::fprintf(stderr, "fsr: %s: %x\n", what, unsigned(code));
    return code == FFX_OK;
}

// AMD marks its passes with a debugging extension wherever a driver names its functions; the device is made without it.
VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL find(VkDevice device, const char *name) {
    return std::strstr(name, "DebugUtils") ? nullptr : vkGetDeviceProcAddr(device, name);
}

// AMD's backend with room for `contexts` effects, and the textures that they share.
struct Backend {
    void *scratch;
    FfxInterface face;
    FfxResourceInternal shared[5];
    int count;

    bool open(VkInstance instance, VkPhysicalDevice physical, VkDevice device, PFN_vkGetInstanceProcAddr get, size_t contexts) {
#define X(name) if (!(name = reinterpret_cast<PFN_##name>(get(instance, #name)))) return false;
        FSR_VULKAN(X)
#undef X
        const size_t size = ffxGetScratchMemorySizeVK(physical, contexts);
        VkDeviceContext context = {device, physical, find};
        // Its last records want an address divisible by 32, and AMD does not see to it: so the end of the memory is, not the start.
        scratch = std::calloc(1, size + 32);
        if (!scratch) return false;
        const uintptr_t end = (reinterpret_cast<uintptr_t>(scratch) + size + 31) & ~uintptr_t(31);
        return good(ffxGetInterfaceVK(&face, ffxGetDeviceVK(&context), reinterpret_cast<void *>(end - size), size, contexts), "backend");
    }
    // In the first effect's keeping.
    bool share(const FfxCreateResourceDescription &d) {
        return good(face.fpCreateResource(&face, &d, 0, &shared[count]), "texture") && ++count;
    }
    FfxResource get(int k) { return face.fpGetResource(&face, shared[k]); }
    void unshare() {
        while (count) face.fpDestroyResource(&face, shared[--count], 0);
    }
};

FfxResource texture(VkImage image, const uint32_t size[2], FfxSurfaceFormat format, int usage) {
    const FfxResourceDescription d = {FFX_RESOURCE_TYPE_TEXTURE2D, format, {size[0]}, {size[1]}, {1}, 1, FFX_RESOURCE_FLAGS_NONE, FfxResourceUsage(usage)};
    return ffxGetResourceVK(image, d, nullptr, usage == FFX_RESOURCE_USAGE_UAV ? FFX_RESOURCE_STATE_UNORDERED_ACCESS : FFX_RESOURCE_STATE_COMPUTE_READ);
}

struct Fsr {
    uint32_t size[2], out[2];
    Backend backend;
    bool ready;
    FfxFsr3UpscalerContext context;
};

}  // namespace

extern "C" void fsr_close(Fsr *s) {
    s->backend.unshare();
    if (s->ready) ffxFsr3UpscalerContextDestroy(&s->context);
    std::free(s->backend.scratch);
    std::free(s);
}

extern "C" Fsr *fsr_open(VkInstance instance, VkPhysicalDevice physical, VkDevice device, PFN_vkGetInstanceProcAddr get,
                         const uint32_t size[2], const uint32_t out[2]) {
    auto s = static_cast<Fsr *>(std::calloc(1, sizeof(Fsr)));
    if (!s) return nullptr;
    for (int k = 0; k < 2; k++) s->size[k] = size[k], s->out[k] = out[k];
    if (s->backend.open(instance, physical, device, get, 1)) {
        FfxFsr3UpscalerContextDescription d = {};
        d.flags = FFX_FSR3UPSCALER_ENABLE_HIGH_DYNAMIC_RANGE | FFX_FSR3UPSCALER_ENABLE_DEPTH_INVERTED |
                  FFX_FSR3UPSCALER_ENABLE_DEPTH_INFINITE;
        d.maxRenderSize = {size[0], size[1]};
        d.maxUpscaleSize = {out[0], out[1]};
        d.backendInterface = s->backend.face;
        s->ready = good(ffxFsr3UpscalerContextCreate(&s->context, &d), "upscaler");
        FfxFsr3UpscalerSharedResourceDescriptions shared = {};
        if (s->ready && good(ffxFsr3UpscalerGetSharedResourceDescriptions(&s->context, &shared), "textures") &&
            s->backend.share(shared.dilatedDepth) && s->backend.share(shared.dilatedMotionVectors) && s->backend.share(shared.reconstructedPrevNearestDepth)) return s;
    }
    fsr_close(s);
    return nullptr;
}

// Colour, depth, motion, what is written and the exposure, in this order.
extern "C" bool fsr_draw(Fsr *s, VkCommandBuffer commands, const VkImage images[5], const float jitter[2], bool reset,
                         float near_plane, float fov_y, float milliseconds) {
    FfxFsr3UpscalerDispatchDescription e = {};
    e.commandList = ffxGetCommandListVK(commands);
    e.color = texture(images[0], s->size, FFX_SURFACE_FORMAT_R16G16B16A16_FLOAT, FFX_RESOURCE_USAGE_READ_ONLY);
    e.depth = texture(images[1], s->size, FFX_SURFACE_FORMAT_R32_FLOAT, FFX_RESOURCE_USAGE_DEPTHTARGET);
    e.motionVectors = texture(images[2], s->size, FFX_SURFACE_FORMAT_R16G16_FLOAT, FFX_RESOURCE_USAGE_READ_ONLY);
    e.output = texture(images[3], s->out, FFX_SURFACE_FORMAT_R16G16B16A16_FLOAT, FFX_RESOURCE_USAGE_UAV);
    const uint32_t one[2] = {1, 1};
    e.exposure = texture(images[4], one, FFX_SURFACE_FORMAT_R32_FLOAT, FFX_RESOURCE_USAGE_READ_ONLY);
    e.dilatedDepth = s->backend.get(0);
    e.dilatedMotionVectors = s->backend.get(1);
    e.reconstructedPrevNearestDepth = s->backend.get(2);
    e.jitterOffset = {jitter[0], jitter[1]};
    e.motionVectorScale = {1, 1};
    e.renderSize = {s->size[0], s->size[1]};
    e.upscaleSize = {s->out[0], s->out[1]};
    e.frameTimeDelta = milliseconds;
    e.preExposure = 1;
    e.reset = reset;
    // Depth is reversed and has no end: the two change places.
    e.cameraNear = FLT_MAX;
    e.cameraFar = near_plane;
    e.cameraFovAngleVertical = fov_y;
    e.viewSpaceToMetersFactor = 1;
    return good(ffxFsr3UpscalerContextDispatch(&s->context, &e), "draw");
}

struct Frames {
    uint32_t size[2], out[2];
    Backend backend;
    int ready;  // how many of the two contexts
    FfxSurfaceFormat shown;
    uint64_t frame;
    FfxOpticalflowContext flow;
    FfxFrameInterpolationContext context;
};

extern "C" void fsr_frames_close(Frames *s) {
    s->backend.unshare();
    if (s->ready > 1) ffxFrameInterpolationContextDestroy(&s->context);
    if (s->ready > 0) ffxOpticalflowContextDestroy(&s->flow);
    std::free(s->backend.scratch);
    std::free(s);
}

extern "C" Frames *fsr_frames_open(VkInstance instance, VkPhysicalDevice physical, VkDevice device, PFN_vkGetInstanceProcAddr get,
                                   const uint32_t size[2], const uint32_t out[2], VkFormat shown) {
    auto s = static_cast<Frames *>(std::calloc(1, sizeof(Frames)));
    if (!s) return nullptr;
    for (int k = 0; k < 2; k++) s->size[k] = size[k], s->out[k] = out[k];
    s->shown = shown == VK_FORMAT_B8G8R8A8_UNORM ? FFX_SURFACE_FORMAT_B8G8R8A8_UNORM : FFX_SURFACE_FORMAT_R8G8B8A8_UNORM;
    if (s->backend.open(instance, physical, device, get, 2)) {
        FfxOpticalflowContextDescription f = {};
        f.backendInterface = s->backend.face;
        f.resolution = {out[0], out[1]};
        FfxFrameInterpolationContextDescription d = {};
        d.flags = FFX_FRAMEINTERPOLATION_ENABLE_DEPTH_INVERTED | FFX_FRAMEINTERPOLATION_ENABLE_DEPTH_INFINITE;
        d.maxRenderSize = {size[0], size[1]};
        d.displaySize = {out[0], out[1]};
        d.backBufferFormat = d.previousInterpolationSourceFormat = s->shown;
        d.backendInterface = s->backend.face;
        s->ready += good(ffxOpticalflowContextCreate(&s->flow, &f), "optical flow");
        if (s->ready) s->ready += good(ffxFrameInterpolationContextCreate(&s->context, &d), "interpolation");
        FfxOpticalflowSharedResourceDescriptions flow = {};
        FfxFrameInterpolationSharedResourceDescriptions shared = {};
        if (s->ready == 2 && good(ffxOpticalflowGetSharedResourceDescriptions(&s->flow, &flow), "textures") &&
            good(ffxFrameInterpolationGetSharedResourceDescriptions(&s->context, &shared), "textures") &&
            s->backend.share(flow.opticalFlowVector) && s->backend.share(flow.opticalFlowSCD) && s->backend.share(shared.dilatedDepth) &&
            s->backend.share(shared.dilatedMotionVectors) && s->backend.share(shared.reconstructedPrevNearestDepth)) return s;
    }
    fsr_frames_close(s);
    return nullptr;
}

struct Camera {
    float eye[3], axes[3][3], near_plane, fov_y;
};

// The finished picture, depth, motion, what is written, and the lens's map or null, in this order.
extern "C" bool fsr_frames_draw(Frames *s, VkCommandBuffer commands, const VkImage images[5], const float jitter[2], const Camera *camera, bool reset, float milliseconds) {
    const FfxCommandList list = ffxGetCommandListVK(commands);
    FfxFrameInterpolationPrepareDescription p = {};
    p.commandList = list;
    p.renderSize = {s->size[0], s->size[1]};
    p.jitterOffset = {jitter[0], jitter[1]};
    p.motionVectorScale = {1, 1};
    p.frameTimeDelta = milliseconds;
    // As in fsr_draw.
    p.cameraNear = FLT_MAX;
    p.cameraFar = camera->near_plane;
    p.viewSpaceToMetersFactor = 1;
    p.cameraFovAngleVertical = camera->fov_y;
    p.depth = texture(images[1], s->size, FFX_SURFACE_FORMAT_R32_FLOAT, FFX_RESOURCE_USAGE_DEPTHTARGET);
    p.motionVectors = texture(images[2], s->size, FFX_SURFACE_FORMAT_R16G16_FLOAT, FFX_RESOURCE_USAGE_READ_ONLY);
    p.frameID = s->frame;
    p.dilatedDepth = s->backend.get(2);
    p.dilatedMotionVectors = s->backend.get(3);
    p.reconstructedPrevDepth = s->backend.get(4);
    std::memcpy(p.cameraPosition, camera->eye, sizeof camera->eye);
    std::memcpy(p.cameraRight, camera->axes[0], sizeof camera->axes[0]);
    std::memcpy(p.cameraUp, camera->axes[1], sizeof camera->axes[1]);
    std::memcpy(p.cameraForward, camera->axes[2], sizeof camera->axes[2]);
    if (!good(ffxFrameInterpolationPrepare(&s->context, &p), "prepare")) return false;

    FfxOpticalflowDispatchDescription f = {};
    f.commandList = list;
    f.color = texture(images[0], s->out, s->shown, FFX_RESOURCE_USAGE_READ_ONLY);
    f.opticalFlowVector = s->backend.get(0);
    f.opticalFlowSCD = s->backend.get(1);
    f.reset = reset;
    f.backbufferTransferFunction = FFX_BACKBUFFER_TRANSFER_FUNCTION_SRGB;
    f.minMaxLuminance = {0, 1};
    if (!good(ffxOpticalflowContextDispatch(&s->flow, &f), "optical flow")) return false;

    FfxFrameInterpolationDispatchDescription e = {};
    e.commandList = list;
    e.displaySize = {s->out[0], s->out[1]};
    e.renderSize = p.renderSize;
    e.currentBackBuffer = f.color;
    e.output = texture(images[3], s->out, s->shown, FFX_RESOURCE_USAGE_UAV);
    e.interpolationRect = {0, 0, int32_t(s->out[0]), int32_t(s->out[1])};
    e.opticalFlowVector = s->backend.get(0);
    e.opticalFlowSceneChangeDetection = s->backend.get(1);
    e.opticalFlowBlockSize = 8;
    e.opticalFlowScale = {1.f / s->out[0], 1.f / s->out[1]};
    e.cameraNear = p.cameraNear;
    e.cameraFar = p.cameraFar;
    e.cameraFovAngleVertical = p.cameraFovAngleVertical;
    e.viewSpaceToMetersFactor = 1;
    e.frameTimeDelta = milliseconds;
    e.reset = reset;
    e.backBufferTransferFunction = FFX_BACKBUFFER_TRANSFER_FUNCTION_SRGB;
    e.minMaxLuminance[1] = 1;
    e.frameID = s->frame++;
    e.dilatedDepth = s->backend.get(2);
    e.dilatedMotionVectors = s->backend.get(3);
    e.reconstructedPrevDepth = s->backend.get(4);
    const uint32_t half[2] = {(s->out[0] + 1) / 2, (s->out[1] + 1) / 2};
    if (images[4]) e.distortionField = texture(images[4], half, FFX_SURFACE_FORMAT_R16G16B16A16_FLOAT, FFX_RESOURCE_USAGE_READ_ONLY);
    return good(ffxFrameInterpolationDispatch(&s->context, &e), "interpolation");
}
