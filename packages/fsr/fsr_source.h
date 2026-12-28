// Put before each of AMD's own files by build.zig, where they are built from source: what they take from Microsoft's compiler
// and from a linked Vulkan loader, of which there is neither here.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <locale>
#include <mutex>
#include <string>
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include <FidelityFX/host/ffx_types.h>
#include <FidelityFX/host/ffx_util.h>

// AMD's size holds names of 2-byte characters; here they take 4.
#undef FFX_SDK_DEFAULT_CONTEXT_SIZE
#define FFX_SDK_DEFAULT_CONTEXT_SIZE (1024 * 256)
// How many draws of an effect its views and descriptors outlive. The interpolation counts two for each of the engine's frames, of
// which the card may still be at the last.
#undef FFX_MAX_QUEUED_FRAMES
#define FFX_MAX_QUEUED_FRAMES 6

#define _countof(array) (sizeof(array) / sizeof((array)[0]))
#define sprintf_s snprintf

inline void wcscpy_s(wchar_t *to, size_t size, const wchar_t *from) {
    std::wcsncpy(to, from, size - 1);
    to[size - 1] = 0;
}
template <size_t size> void wcscpy_s(wchar_t (&to)[size], const wchar_t *from) { wcscpy_s(to, size, from); }
inline void strcpy_s(char *to, size_t size, const char *from) {
    std::strncpy(to, from, size - 1);
    to[size - 1] = 0;
}

// Those that AMD calls by name; fsr_source.cpp finds them.
#define FSR_VULKAN(X) \
    X(vkGetDeviceProcAddr) X(vkCreateBuffer) X(vkGetPhysicalDeviceMemoryProperties) X(vkGetPhysicalDeviceProperties) \
    X(vkGetPhysicalDeviceProperties2) X(vkGetPhysicalDeviceFeatures) X(vkGetPhysicalDeviceFeatures2)
#define X(name) extern __attribute__((visibility("hidden"))) PFN_##name name;
FSR_VULKAN(X)
#undef X

// AMD takes what the card can do for what the device was made with, and would call functions that are not there. With no
// extensions it keeps to what every device has.
inline VkResult vkEnumerateDeviceExtensionProperties(VkPhysicalDevice, const char *, uint32_t *count, VkExtensionProperties *) {
    *count = 0;
    return VK_SUCCESS;
}
