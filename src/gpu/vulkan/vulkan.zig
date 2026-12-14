//! Vulkan backend. Implements the interface in src/gpu.zig. The loader is opened by SDL at run
//! time, so nothing links against it.

const std = @import("std");
const sdl = @import("sdl");
const vk = @import("vk");
const gpu = @import("../../gpu.zig");

const max_images = 8;
const max_bindings = 8;
const forever = std.math.maxInt(u64);
const gpa = std.heap.page_allocator;

fn Pfn(comptime name: []const u8) type {
    return @typeInfo(@field(vk, "PFN_" ++ name)).optional.child;
}

/// Every Vulkan function the backend calls, resolved through `vkGetInstanceProcAddr`.
const Fns = struct {
    vkCreateInstance: Pfn("vkCreateInstance"),
    vkEnumerateInstanceExtensionProperties: Pfn("vkEnumerateInstanceExtensionProperties"),
    vkDestroyInstance: Pfn("vkDestroyInstance"),
    vkDestroySurfaceKHR: Pfn("vkDestroySurfaceKHR"),
    vkEnumeratePhysicalDevices: Pfn("vkEnumeratePhysicalDevices"),
    vkGetPhysicalDeviceQueueFamilyProperties: Pfn("vkGetPhysicalDeviceQueueFamilyProperties"),
    vkGetPhysicalDeviceSurfaceSupportKHR: Pfn("vkGetPhysicalDeviceSurfaceSupportKHR"),
    vkGetPhysicalDeviceSurfaceCapabilitiesKHR: Pfn("vkGetPhysicalDeviceSurfaceCapabilitiesKHR"),
    vkGetPhysicalDeviceSurfaceFormatsKHR: Pfn("vkGetPhysicalDeviceSurfaceFormatsKHR"),
    vkGetPhysicalDeviceMemoryProperties: Pfn("vkGetPhysicalDeviceMemoryProperties"),
    vkGetPhysicalDeviceProperties: Pfn("vkGetPhysicalDeviceProperties"),
    vkEnumerateDeviceExtensionProperties: Pfn("vkEnumerateDeviceExtensionProperties"),
    vkCreateDevice: Pfn("vkCreateDevice"),
    vkDestroyDevice: Pfn("vkDestroyDevice"),
    vkDeviceWaitIdle: Pfn("vkDeviceWaitIdle"),
    vkGetDeviceQueue: Pfn("vkGetDeviceQueue"),
    vkCreateSwapchainKHR: Pfn("vkCreateSwapchainKHR"),
    vkDestroySwapchainKHR: Pfn("vkDestroySwapchainKHR"),
    vkGetSwapchainImagesKHR: Pfn("vkGetSwapchainImagesKHR"),
    vkAcquireNextImageKHR: Pfn("vkAcquireNextImageKHR"),
    vkQueuePresentKHR: Pfn("vkQueuePresentKHR"),
    vkCreateImage: Pfn("vkCreateImage"),
    vkDestroyImage: Pfn("vkDestroyImage"),
    vkGetImageMemoryRequirements: Pfn("vkGetImageMemoryRequirements"),
    vkBindImageMemory: Pfn("vkBindImageMemory"),
    vkCreateImageView: Pfn("vkCreateImageView"),
    vkDestroyImageView: Pfn("vkDestroyImageView"),
    vkCreateShaderModule: Pfn("vkCreateShaderModule"),
    vkDestroyShaderModule: Pfn("vkDestroyShaderModule"),
    vkCreateDescriptorSetLayout: Pfn("vkCreateDescriptorSetLayout"),
    vkDestroyDescriptorSetLayout: Pfn("vkDestroyDescriptorSetLayout"),
    vkCreateDescriptorPool: Pfn("vkCreateDescriptorPool"),
    vkDestroyDescriptorPool: Pfn("vkDestroyDescriptorPool"),
    vkAllocateDescriptorSets: Pfn("vkAllocateDescriptorSets"),
    vkUpdateDescriptorSets: Pfn("vkUpdateDescriptorSets"),
    vkCreatePipelineLayout: Pfn("vkCreatePipelineLayout"),
    vkDestroyPipelineLayout: Pfn("vkDestroyPipelineLayout"),
    vkCreateGraphicsPipelines: Pfn("vkCreateGraphicsPipelines"),
    vkCreateComputePipelines: Pfn("vkCreateComputePipelines"),
    vkDestroyPipeline: Pfn("vkDestroyPipeline"),
    vkCreateCommandPool: Pfn("vkCreateCommandPool"),
    vkDestroyCommandPool: Pfn("vkDestroyCommandPool"),
    vkAllocateCommandBuffers: Pfn("vkAllocateCommandBuffers"),
    vkCreateSemaphore: Pfn("vkCreateSemaphore"),
    vkDestroySemaphore: Pfn("vkDestroySemaphore"),
    vkCreateFence: Pfn("vkCreateFence"),
    vkCreateQueryPool: Pfn("vkCreateQueryPool"),
    vkDestroyQueryPool: Pfn("vkDestroyQueryPool"),
    vkGetQueryPoolResults: Pfn("vkGetQueryPoolResults"),
    vkCmdResetQueryPool: Pfn("vkCmdResetQueryPool"),
    vkCmdWriteTimestamp: Pfn("vkCmdWriteTimestamp"),
    vkDestroyFence: Pfn("vkDestroyFence"),
    vkWaitForFences: Pfn("vkWaitForFences"),
    vkResetFences: Pfn("vkResetFences"),
    vkGetFenceStatus: Pfn("vkGetFenceStatus"),
    vkCreateBuffer: Pfn("vkCreateBuffer"),
    vkDestroyBuffer: Pfn("vkDestroyBuffer"),
    vkGetBufferMemoryRequirements: Pfn("vkGetBufferMemoryRequirements"),
    vkAllocateMemory: Pfn("vkAllocateMemory"),
    vkFreeMemory: Pfn("vkFreeMemory"),
    vkBindBufferMemory: Pfn("vkBindBufferMemory"),
    vkMapMemory: Pfn("vkMapMemory"),
    vkBeginCommandBuffer: Pfn("vkBeginCommandBuffer"),
    vkEndCommandBuffer: Pfn("vkEndCommandBuffer"),
    vkCmdPipelineBarrier: Pfn("vkCmdPipelineBarrier"),
    vkCmdBeginRendering: Pfn("vkCmdBeginRendering"),
    vkCmdEndRendering: Pfn("vkCmdEndRendering"),
    vkCmdBindPipeline: Pfn("vkCmdBindPipeline"),
    vkCmdBindDescriptorSets: Pfn("vkCmdBindDescriptorSets"),
    vkCmdBindVertexBuffers: Pfn("vkCmdBindVertexBuffers"),
    vkCmdBindIndexBuffer: Pfn("vkCmdBindIndexBuffer"),
    vkCmdDrawIndexedIndirect: Pfn("vkCmdDrawIndexedIndirect"),
    vkCmdDispatch: Pfn("vkCmdDispatch"),
    vkCmdCopyBuffer: Pfn("vkCmdCopyBuffer"),
    vkCmdCopyImageToBuffer: Pfn("vkCmdCopyImageToBuffer"),
    vkQueueSubmit: Pfn("vkQueueSubmit"),
};
var fns: Fns = undefined;

/// Fills every entry `instance` resolves; global functions resolve only with a null instance.
fn load(gipa: Pfn("vkGetInstanceProcAddr"), instance: vk.VkInstance) void {
    inline for (@typeInfo(Fns).@"struct".field_names) |name| {
        if (gipa(instance, name)) |f| @field(fns, name) = @ptrCast(f);
    }
}

pub const Buffer = struct { handle: vk.VkBuffer, mapped: [*]u8 };
pub const Texture = struct { image: vk.VkImage, view: vk.VkImageView };
pub const ShaderModule = vk.VkShaderModule;
pub const RenderPipeline = struct { handle: vk.VkPipeline, layout: Layout };
pub const ComputePipeline = struct { handle: vk.VkPipeline, layout: Layout };
pub const BindGroup = struct { set: vk.VkDescriptorSet, layout: vk.VkPipelineLayout };

/// A pipeline's one descriptor set (set 0) and what each binding holds.
const Layout = struct {
    set: vk.VkDescriptorSetLayout,
    pipeline: vk.VkPipelineLayout,
    bindings: [max_bindings]gpu.Binding,
    len: usize,
};

/// Everything created through the interface, destroyed in reverse order by `Device.deinit`.
const Owned = union(enum) {
    memory: vk.VkDeviceMemory,
    buffer: vk.VkBuffer,
    image: vk.VkImage,
    view: vk.VkImageView,
    module: vk.VkShaderModule,
    set_layout: vk.VkDescriptorSetLayout,
    pipeline_layout: vk.VkPipelineLayout,
    pipeline: vk.VkPipeline,
    pool: vk.VkDescriptorPool,
};

const Staging = struct { buffer: vk.VkBuffer = null, memory: vk.VkDeviceMemory = null, mapped: [*]u8 = undefined, size: u64 = 0 };

pub const Device = struct {
    instance: vk.VkInstance,
    surface: vk.VkSurfaceKHR,
    memory: vk.VkPhysicalDeviceMemoryProperties,
    device: vk.VkDevice,
    queue: vk.VkQueue,
    // shortcut: fixed-size swapchain, no recreation on resize or when out of date; add it with window resizing.
    swapchain: vk.VkSwapchainKHR,
    format: vk.VkFormat,
    extent: vk.VkExtent2D,
    image_count: u32,
    images: [max_images]vk.VkImage,
    views: [max_images]vk.VkImageView,
    /// One per image: the presentation engine may still wait on an image's semaphore.
    rendered: [max_images]vk.VkSemaphore,
    acquired: vk.VkSemaphore,
    // shortcut: one frame in flight, so writeBuffer and readbacks need no ring of copies; allow more when CPU time matters.
    /// Reset only just before a submit, so waiting on it never deadlocks.
    frame_done: vk.VkFence,
    pool: vk.VkCommandPool,
    cmd: vk.VkCommandBuffer,
    owned: std.ArrayList(Owned) = .empty,
    /// Host-visible copy target for readbacks.
    staging: Staging = .{},
    read: enum { none, in_flight, ready } = .none,
    read_len: usize = 0,
    /// Two timestamps around each frame's commands; null when the queue cannot write timestamps.
    timestamps: vk.VkQueryPool = null,
    tick_ns: f64 = 0,
    tick_mask: u64 = 0,
    /// The submitted frame wrote timestamps that are not yet read.
    timed: bool = false,
    /// GPU seconds of a finished frame not yet returned by `gpuTime`.
    time: ?f64 = null,

    // No errdefer cleanup: a failed init ends the program.
    pub fn init(window: *sdl.SDL_Window) !Device {
        // The window's VULKAN flag already made SDL load the library.
        const gipa: Pfn("vkGetInstanceProcAddr") = @ptrCast(sdl.SDL_Vulkan_GetVkGetInstanceProcAddr() orelse return fail("SDL_Vulkan_GetVkGetInstanceProcAddr"));
        load(gipa, null);

        var ext_names: [32][*:0]const u8 = undefined;
        var ext_count: u32 = 0;
        const sdl_exts = sdl.SDL_Vulkan_GetInstanceExtensions(&ext_count) orelse return fail("SDL_Vulkan_GetInstanceExtensions");
        for (sdl_exts[0..ext_count], 0..) |name, i| ext_names[i] = name;
        var available: [256]vk.VkExtensionProperties = undefined;
        var available_count: u32 = available.len;
        try check(fns.vkEnumerateInstanceExtensionProperties(null, &available_count, &available));
        // MoltenVK is only listed when the app opts in to portability drivers.
        var instance_flags: vk.VkInstanceCreateFlags = 0;
        if (has(available[0..available_count], vk.VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME)) {
            ext_names[ext_count] = vk.VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME;
            ext_count += 1;
            instance_flags |= vk.VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR;
        }

        var instance: vk.VkInstance = null;
        try check(fns.vkCreateInstance(&.{
            .sType = vk.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
            .flags = instance_flags,
            .pApplicationInfo = &.{ .sType = vk.VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = api_1_3 },
            .enabledExtensionCount = ext_count,
            .ppEnabledExtensionNames = &ext_names,
        }, null, &instance));
        load(gipa, instance);

        var surface: vk.VkSurfaceKHR = null;
        if (!sdl.SDL_Vulkan_CreateSurface(window, @ptrCast(instance), null, @ptrCast(&surface))) return fail("SDL_Vulkan_CreateSurface");

        // shortcut: takes the first GPU that can draw to the window, prefer discrete ones when multi-GPU machines matter.
        var gpus: [16]vk.VkPhysicalDevice = undefined;
        var gpu_count: u32 = gpus.len;
        try check(fns.vkEnumeratePhysicalDevices(instance, &gpu_count, &gpus));
        const queue_flags = vk.VK_QUEUE_GRAPHICS_BIT | vk.VK_QUEUE_COMPUTE_BIT;
        const physical, const family, const timestamp_bits = pick: for (gpus[0..gpu_count]) |physical| {
            var families: [16]vk.VkQueueFamilyProperties = undefined;
            var family_count: u32 = families.len;
            fns.vkGetPhysicalDeviceQueueFamilyProperties(physical, &family_count, &families);
            for (families[0..family_count], 0..) |props, i| {
                var present: vk.VkBool32 = vk.VK_FALSE;
                try check(fns.vkGetPhysicalDeviceSurfaceSupportKHR(physical, @intCast(i), surface, &present));
                if (props.queueFlags & queue_flags == queue_flags and present == vk.VK_TRUE) break :pick .{ physical, @as(u32, @intCast(i)), props.timestampValidBits };
            }
        } else return error.NoVulkanDevice;

        var dev_exts: [2][*:0]const u8 = .{ vk.VK_KHR_SWAPCHAIN_EXTENSION_NAME, undefined };
        var dev_ext_count: u32 = 1;
        available_count = available.len;
        try check(fns.vkEnumerateDeviceExtensionProperties(physical, null, &available_count, &available));
        // Required whenever the driver (MoltenVK) offers it; spelled out because vulkan.h files it under beta.
        if (has(available[0..available_count], "VK_KHR_portability_subset")) {
            dev_exts[1] = "VK_KHR_portability_subset";
            dev_ext_count = 2;
        }
        var device: vk.VkDevice = null;
        try check(fns.vkCreateDevice(physical, &.{
            .sType = vk.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
            .pNext = &vk.VkPhysicalDeviceVulkan13Features{
                .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
                // Slang's SPIR-V for SV_InstanceID declares the DrawParameters capability.
                .pNext = @constCast(&vk.VkPhysicalDeviceVulkan11Features{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, .shaderDrawParameters = vk.VK_TRUE }),
                .dynamicRendering = vk.VK_TRUE,
            },
            .queueCreateInfoCount = 1,
            .pQueueCreateInfos = &.{ .sType = vk.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = family, .queueCount = 1, .pQueuePriorities = &@as(f32, 1) },
            .enabledExtensionCount = dev_ext_count,
            .ppEnabledExtensionNames = &dev_exts,
        }, null, &device));
        var queue: vk.VkQueue = null;
        fns.vkGetDeviceQueue(device, family, 0, &queue);

        // UNORM, not sRGB, so read-back pixels match the other backends.
        var formats: [64]vk.VkSurfaceFormatKHR = undefined;
        var format_count: u32 = formats.len;
        try check(fns.vkGetPhysicalDeviceSurfaceFormatsKHR(physical, surface, &format_count, &formats));
        const format = for (formats[0..format_count]) |f| {
            if (f.colorSpace == vk.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR and
                (f.format == vk.VK_FORMAT_B8G8R8A8_UNORM or f.format == vk.VK_FORMAT_R8G8B8A8_UNORM)) break f.format;
        } else return error.NoUnormSurfaceFormat;
        var caps: vk.VkSurfaceCapabilitiesKHR = undefined;
        try check(fns.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(physical, surface, &caps));
        var extent = caps.currentExtent;
        if (extent.width == std.math.maxInt(u32)) {
            var w: c_int = 0;
            var h: c_int = 0;
            _ = sdl.SDL_GetWindowSizeInPixels(window, &w, &h);
            extent = .{ .width = @intCast(w), .height = @intCast(h) };
        }
        var swapchain: vk.VkSwapchainKHR = null;
        try check(fns.vkCreateSwapchainKHR(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = surface,
            .minImageCount = caps.minImageCount,
            .imageFormat = format,
            .imageColorSpace = vk.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR,
            .imageExtent = extent,
            .imageArrayLayers = 1,
            // TRANSFER_SRC so readPixels can copy from it.
            .imageUsage = vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vk.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
            .imageSharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .preTransform = caps.currentTransform,
            // The lowest supported bit, which is OPAQUE whenever that is offered.
            .compositeAlpha = caps.supportedCompositeAlpha & (~caps.supportedCompositeAlpha +% 1),
            .presentMode = vk.VK_PRESENT_MODE_FIFO_KHR,
            .clipped = vk.VK_TRUE,
        }, null, &swapchain));

        var self: Device = .{
            .instance = instance,
            .surface = surface,
            .memory = undefined,
            .device = device,
            .queue = queue,
            .swapchain = swapchain,
            .format = format,
            .extent = extent,
            .image_count = max_images,
            .images = undefined,
            .views = undefined,
            .rendered = undefined,
            .acquired = null,
            .frame_done = null,
            .pool = null,
            .cmd = null,
        };
        fns.vkGetPhysicalDeviceMemoryProperties(physical, &self.memory);
        if (timestamp_bits > 0) {
            var props: vk.VkPhysicalDeviceProperties = undefined;
            fns.vkGetPhysicalDeviceProperties(physical, &props);
            self.tick_ns = props.limits.timestampPeriod;
            self.tick_mask = std.math.shr(u64, std.math.maxInt(u64), 64 - timestamp_bits);
            try check(fns.vkCreateQueryPool(device, &.{ .sType = vk.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, .queryType = vk.VK_QUERY_TYPE_TIMESTAMP, .queryCount = 2 }, null, &self.timestamps));
        }
        if (try result(fns.vkGetSwapchainImagesKHR(device, swapchain, &self.image_count, &self.images)) == vk.VK_INCOMPLETE) return error.TooManySwapchainImages;
        const semaphore_info: vk.VkSemaphoreCreateInfo = .{ .sType = vk.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
        for (self.images[0..self.image_count], 0..) |image, i| {
            self.views[i] = try imageView(device, image, format, vk.VK_IMAGE_ASPECT_COLOR_BIT);
            try check(fns.vkCreateSemaphore(device, &semaphore_info, null, &self.rendered[i]));
        }
        try check(fns.vkCreateSemaphore(device, &semaphore_info, null, &self.acquired));
        try check(fns.vkCreateFence(device, &.{ .sType = vk.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = vk.VK_FENCE_CREATE_SIGNALED_BIT }, null, &self.frame_done));
        try check(fns.vkCreateCommandPool(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .flags = vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
            .queueFamilyIndex = family,
        }, null, &self.pool));
        try check(fns.vkAllocateCommandBuffers(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = self.pool,
            .level = vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = 1,
        }, &self.cmd));
        return self;
    }

    pub fn deinit(self: *Device) void {
        const dev = self.device;
        _ = fns.vkDeviceWaitIdle(dev);
        while (self.owned.pop()) |obj| destroy(dev, obj);
        self.owned.deinit(gpa);
        fns.vkDestroyBuffer(dev, self.staging.buffer, null);
        fns.vkFreeMemory(dev, self.staging.memory, null);
        fns.vkDestroyCommandPool(dev, self.pool, null);
        fns.vkDestroyFence(dev, self.frame_done, null);
        fns.vkDestroyQueryPool(dev, self.timestamps, null);
        fns.vkDestroySemaphore(dev, self.acquired, null);
        for (self.views[0..self.image_count], self.rendered[0..self.image_count]) |view, sem| {
            fns.vkDestroyImageView(dev, view, null);
            fns.vkDestroySemaphore(dev, sem, null);
        }
        fns.vkDestroySwapchainKHR(dev, self.swapchain, null);
        fns.vkDestroyDevice(dev, null);
        fns.vkDestroySurfaceKHR(self.instance, self.surface, null);
        fns.vkDestroyInstance(self.instance, null);
    }

    pub fn size(self: *const Device) [2]u32 {
        return .{ self.extent.width, self.extent.height };
    }

    pub fn colorFormat(self: *const Device) gpu.TextureFormat {
        return if (self.format == vk.VK_FORMAT_B8G8R8A8_UNORM) .bgra8_unorm else .rgba8_unorm;
    }

    pub fn createBuffer(self: *Device, desc: gpu.BufferDesc) !Buffer {
        const u = desc.usage;
        var usage: vk.VkBufferUsageFlags = 0;
        if (u.vertex) usage |= vk.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT;
        if (u.index) usage |= vk.VK_BUFFER_USAGE_INDEX_BUFFER_BIT;
        if (u.uniform) usage |= vk.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT;
        if (u.storage) usage |= vk.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT;
        if (u.indirect) usage |= vk.VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT;
        if (u.copy_src) usage |= vk.VK_BUFFER_USAGE_TRANSFER_SRC_BIT;
        if (u.copy_dst) usage |= vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT;
        const b = try self.hostBuffer(desc.size, usage);
        try self.own(.{ .memory = b.memory });
        try self.own(.{ .buffer = b.buffer });
        return .{ .handle = b.buffer, .mapped = b.mapped };
    }

    pub fn writeBuffer(self: *Device, buffer: Buffer, offset: u64, data: []const u8) void {
        // shortcut: waits for the GPU instead of staging the copy, so CPU and GPU never overlap; stage writes when frame time matters.
        check(fns.vkWaitForFences(self.device, 1, &self.frame_done, vk.VK_TRUE, forever)) catch {};
        // Coherent memory, and the next submit makes host writes visible to the GPU.
        @memcpy(buffer.mapped[@intCast(offset)..][0..data.len], data);
    }

    pub fn createDepthTexture(self: *Device, width: u32, height: u32) !Texture {
        const dev = self.device;
        var image: vk.VkImage = null;
        try check(fns.vkCreateImage(dev, &.{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = vk.VK_IMAGE_TYPE_2D,
            .format = vk.VK_FORMAT_D32_SFLOAT,
            .extent = .{ .width = width, .height = height, .depth = 1 },
            .mipLevels = 1,
            .arrayLayers = 1,
            .samples = vk.VK_SAMPLE_COUNT_1_BIT,
            .tiling = vk.VK_IMAGE_TILING_OPTIMAL,
            .usage = vk.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT,
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .initialLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED,
        }, null, &image));
        try self.own(.{ .image = image });
        var needs: vk.VkMemoryRequirements = undefined;
        fns.vkGetImageMemoryRequirements(dev, image, &needs);
        const memory = try self.allocate(needs, vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        try self.own(.{ .memory = memory });
        try check(fns.vkBindImageMemory(dev, image, memory, 0));
        const view = try imageView(dev, image, vk.VK_FORMAT_D32_SFLOAT, vk.VK_IMAGE_ASPECT_DEPTH_BIT);
        try self.own(.{ .view = view });
        return .{ .image = image, .view = view };
    }

    /// `code` is SPIR-V, copied because @embedFile bytes need not be 4-byte aligned.
    pub fn createShaderModule(self: *Device, code: []const u8) !ShaderModule {
        const words = try gpa.alloc(u32, std.math.divCeil(usize, code.len, 4) catch unreachable);
        defer gpa.free(words);
        @memcpy(std.mem.sliceAsBytes(words)[0..code.len], code);
        var module: vk.VkShaderModule = null;
        try check(fns.vkCreateShaderModule(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
            .codeSize = code.len,
            .pCode = words.ptr,
        }, null, &module));
        try self.own(.{ .module = module });
        return module;
    }

    pub fn createRenderPipeline(self: *Device, desc: gpu.RenderPipelineDesc) !RenderPipeline {
        const layout = try self.createLayout(desc.bindings, vk.VK_SHADER_STAGE_VERTEX_BIT | vk.VK_SHADER_STAGE_FRAGMENT_BIT);
        const stages = [_]vk.VkPipelineShaderStageCreateInfo{
            .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_VERTEX_BIT, .module = desc.module, .pName = desc.vertex_entry },
            .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_FRAGMENT_BIT, .module = desc.module, .pName = desc.fragment_entry },
        };
        var attributes: [max_bindings]vk.VkVertexInputAttributeDescription = undefined;
        if (desc.vertex.attributes.len > attributes.len) return error.TooManyVertexAttributes;
        for (desc.vertex.attributes, attributes[0..desc.vertex.attributes.len]) |a, *out| out.* = .{
            .location = a.location,
            .binding = 0,
            .format = switch (a.format) {
                .float32x3 => vk.VK_FORMAT_R32G32B32_SFLOAT,
            },
            .offset = a.offset,
        };
        const color_format = vkFormat(desc.color_format);
        const w: f32 = @floatFromInt(self.extent.width);
        const h: f32 = @floatFromInt(self.extent.height);
        var pipeline: vk.VkPipeline = null;
        try check(fns.vkCreateGraphicsPipelines(self.device, null, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &vk.VkPipelineRenderingCreateInfo{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                .colorAttachmentCount = 1,
                .pColorAttachmentFormats = &color_format,
                .depthAttachmentFormat = vkFormat(desc.depth.format),
            },
            .stageCount = stages.len,
            .pStages = &stages,
            .pVertexInputState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
                .vertexBindingDescriptionCount = 1,
                .pVertexBindingDescriptions = &.{ .binding = 0, .stride = desc.vertex.stride, .inputRate = vk.VK_VERTEX_INPUT_RATE_VERTEX },
                .vertexAttributeDescriptionCount = @intCast(desc.vertex.attributes.len),
                .pVertexAttributeDescriptions = &attributes,
            },
            .pInputAssemblyState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST },
            .pViewportState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
                .viewportCount = 1,
                // Negative height flips Vulkan's downward clip-space Y to match Metal and WebGPU. It also
                // mirrors the framebuffer, so counter-clockwise in clip space stays counter-clockwise below.
                .pViewports = &.{ .x = 0, .y = h, .width = w, .height = -h, .minDepth = 0, .maxDepth = 1 },
                .scissorCount = 1,
                .pScissors = &.{ .offset = .{ .x = 0, .y = 0 }, .extent = self.extent },
            },
            .pRasterizationState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
                .polygonMode = vk.VK_POLYGON_MODE_FILL,
                .cullMode = switch (desc.cull_mode) {
                    .none => vk.VK_CULL_MODE_NONE,
                    .front => vk.VK_CULL_MODE_FRONT_BIT,
                    .back => vk.VK_CULL_MODE_BACK_BIT,
                },
                .frontFace = vk.VK_FRONT_FACE_COUNTER_CLOCKWISE,
                .lineWidth = 1,
            },
            .pMultisampleState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = vk.VK_SAMPLE_COUNT_1_BIT },
            .pDepthStencilState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
                .depthTestEnable = vk.VK_TRUE,
                .depthWriteEnable = @intFromBool(desc.depth.write),
                .depthCompareOp = switch (desc.depth.compare) {
                    .greater => vk.VK_COMPARE_OP_GREATER,
                    .less => vk.VK_COMPARE_OP_LESS,
                    .always => vk.VK_COMPARE_OP_ALWAYS,
                },
            },
            .pColorBlendState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
                .attachmentCount = 1,
                .pAttachments = &.{ .colorWriteMask = vk.VK_COLOR_COMPONENT_R_BIT | vk.VK_COLOR_COMPONENT_G_BIT | vk.VK_COLOR_COMPONENT_B_BIT | vk.VK_COLOR_COMPONENT_A_BIT },
            },
            .layout = layout.pipeline,
        }, null, &pipeline));
        try self.own(.{ .pipeline = pipeline });
        return .{ .handle = pipeline, .layout = layout };
    }

    pub fn createComputePipeline(self: *Device, desc: gpu.ComputePipelineDesc) !ComputePipeline {
        const layout = try self.createLayout(desc.bindings, vk.VK_SHADER_STAGE_COMPUTE_BIT);
        var pipeline: vk.VkPipeline = null;
        try check(fns.vkCreateComputePipelines(self.device, null, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
            .stage = .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_COMPUTE_BIT, .module = desc.module, .pName = desc.entry },
            .layout = layout.pipeline,
        }, null, &pipeline));
        try self.own(.{ .pipeline = pipeline });
        return .{ .handle = pipeline, .layout = layout };
    }

    /// One descriptor pool per group, sized exactly, so there is no pool limit to run into.
    pub fn createBindGroup(self: *Device, pipeline: anytype, buffers: []const Buffer) !BindGroup {
        const layout: Layout = pipeline.layout;
        if (buffers.len != layout.len) return error.BindingCountMismatch;
        var sizes: [2]vk.VkDescriptorPoolSize = .{
            .{ .type = vk.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, .descriptorCount = 0 },
            .{ .type = vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 0 },
        };
        for (layout.bindings[0..layout.len]) |b| sizes[@backingInt(b)].descriptorCount += 1;
        // Pool sizes must not be zero, so an unused type is dropped.
        const used = if (sizes[0].descriptorCount == 0) sizes[1..] else if (sizes[1].descriptorCount == 0) sizes[0..1] else sizes[0..];
        var pool: vk.VkDescriptorPool = null;
        try check(fns.vkCreateDescriptorPool(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
            .maxSets = 1,
            .poolSizeCount = @intCast(used.len),
            .pPoolSizes = used.ptr,
        }, null, &pool));
        try self.own(.{ .pool = pool });
        var set: vk.VkDescriptorSet = null;
        try check(fns.vkAllocateDescriptorSets(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
            .descriptorPool = pool,
            .descriptorSetCount = 1,
            .pSetLayouts = &layout.set,
        }, &set));
        var infos: [max_bindings]vk.VkDescriptorBufferInfo = undefined;
        var writes: [max_bindings]vk.VkWriteDescriptorSet = undefined;
        for (buffers, layout.bindings[0..layout.len], 0..) |buffer, kind, i| {
            infos[i] = .{ .buffer = buffer.handle, .offset = 0, .range = vk.VK_WHOLE_SIZE };
            writes[i] = .{
                .sType = vk.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
                .dstSet = set,
                .dstBinding = @intCast(i),
                .descriptorCount = 1,
                .descriptorType = descriptorType(kind),
                .pBufferInfo = &infos[i],
            };
        }
        fns.vkUpdateDescriptorSets(self.device, @intCast(buffers.len), &writes, 0, null);
        return .{ .set = set, .layout = layout.pipeline };
    }

    pub fn beginFrame(self: *Device) !?Frame {
        const dev = self.device;
        try check(fns.vkWaitForFences(dev, 1, &self.frame_done, vk.VK_TRUE, forever));
        if (self.read == .in_flight) self.read = .ready;
        if (self.timed) {
            var ticks: [2]u64 = undefined;
            if (fns.vkGetQueryPoolResults(dev, self.timestamps, 0, 2, @sizeOf(@TypeOf(ticks)), &ticks, @sizeOf(u64), vk.VK_QUERY_RESULT_64_BIT) == vk.VK_SUCCESS)
                self.time = @as(f64, @floatFromInt((ticks[1] -% ticks[0]) & self.tick_mask)) * self.tick_ns / std.time.ns_per_s;
            self.timed = false;
        }
        var index: u32 = 0;
        const acquired = fns.vkAcquireNextImageKHR(dev, self.swapchain, forever, self.acquired, null, &index);
        if (acquired == vk.VK_ERROR_OUT_OF_DATE_KHR) return null; // window hidden or minimised
        try check(acquired);
        const cmd = self.cmd;
        try check(fns.vkBeginCommandBuffer(cmd, &.{ .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT }));
        if (self.timestamps != null) {
            fns.vkCmdResetQueryPool(cmd, self.timestamps, 0, 2);
            fns.vkCmdWriteTimestamp(cmd, vk.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, self.timestamps, 0);
        }
        // Waits only on the acquire semaphore's stage, so compute passes before the render pass run freely.
        barrier(cmd, self.images[index], vk.VK_IMAGE_ASPECT_COLOR_BIT, vk.VK_IMAGE_LAYOUT_UNDEFINED, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);
        return .{ .device = self, .index = index };
    }

    pub fn readback(self: *Device) ?[]const u8 {
        if (self.read == .in_flight and fns.vkGetFenceStatus(self.device, self.frame_done) == vk.VK_SUCCESS) self.read = .ready;
        if (self.read != .ready) return null;
        self.read = .none;
        return self.staging.mapped[0..self.read_len];
    }

    pub fn gpuTime(self: *Device) ?f64 {
        const time = self.time;
        self.time = null;
        return time;
    }

    fn own(self: *Device, obj: Owned) !void {
        self.owned.append(gpa, obj) catch |err| {
            destroy(self.device, obj);
            return err;
        };
    }

    // shortcut: every buffer is host-visible memory, fine on Apple Silicon and integrated GPUs; use device-local buffers and staging copies when discrete GPU frame time matters.
    fn hostBuffer(self: *Device, len: u64, usage: vk.VkBufferUsageFlags) !Staging {
        const dev = self.device;
        var buffer: vk.VkBuffer = null;
        try check(fns.vkCreateBuffer(dev, &.{
            .sType = vk.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
            .size = len,
            .usage = usage,
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
        }, null, &buffer));
        errdefer fns.vkDestroyBuffer(dev, buffer, null);
        var needs: vk.VkMemoryRequirements = undefined;
        fns.vkGetBufferMemoryRequirements(dev, buffer, &needs);
        const memory = try self.allocate(needs, vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        errdefer fns.vkFreeMemory(dev, memory, null);
        try check(fns.vkBindBufferMemory(dev, buffer, memory, 0));
        var mapped: ?*anyopaque = null;
        try check(fns.vkMapMemory(dev, memory, 0, vk.VK_WHOLE_SIZE, 0, &mapped));
        return .{ .buffer = buffer, .memory = memory, .mapped = @ptrCast(mapped), .size = len };
    }

    fn allocate(self: *Device, needs: vk.VkMemoryRequirements, flags: vk.VkMemoryPropertyFlags) !vk.VkDeviceMemory {
        const memory_type = for (self.memory.memoryTypes[0..self.memory.memoryTypeCount], 0..) |t, i| {
            if (needs.memoryTypeBits & (@as(u32, 1) << @intCast(i)) != 0 and t.propertyFlags & flags == flags) break i;
        } else return error.NoSuitableMemory;
        var memory: vk.VkDeviceMemory = null;
        try check(fns.vkAllocateMemory(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .allocationSize = needs.size,
            .memoryTypeIndex = @intCast(memory_type),
        }, null, &memory));
        return memory;
    }

    fn createLayout(self: *Device, bindings: []const gpu.Binding, stages: vk.VkShaderStageFlags) !Layout {
        if (bindings.len > max_bindings) return error.TooManyBindings;
        var layout: Layout = .{ .set = null, .pipeline = null, .bindings = undefined, .len = bindings.len };
        @memcpy(layout.bindings[0..bindings.len], bindings);
        var entries: [max_bindings]vk.VkDescriptorSetLayoutBinding = undefined;
        for (bindings, 0..) |kind, i| entries[i] = .{
            .binding = @intCast(i),
            .descriptorType = descriptorType(kind),
            .descriptorCount = 1,
            .stageFlags = stages,
        };
        try check(fns.vkCreateDescriptorSetLayout(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            .bindingCount = @intCast(bindings.len),
            .pBindings = &entries,
        }, null, &layout.set));
        try self.own(.{ .set_layout = layout.set });
        try check(fns.vkCreatePipelineLayout(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
            .setLayoutCount = 1,
            .pSetLayouts = &layout.set,
        }, null, &layout.pipeline));
        try self.own(.{ .pipeline_layout = layout.pipeline });
        return layout;
    }

    /// Returns the staging buffer, grown to at least `len` bytes. Only called after `beginFrame`
    /// waited, so the GPU no longer uses the old one.
    fn stagingFor(self: *Device, len: u64) !vk.VkBuffer {
        if (self.staging.size < len) {
            const grown = try self.hostBuffer(len, vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT);
            fns.vkDestroyBuffer(self.device, self.staging.buffer, null);
            fns.vkFreeMemory(self.device, self.staging.memory, null);
            self.staging = grown;
        }
        return self.staging.buffer;
    }
};

pub const Frame = struct {
    device: *Device,
    /// The swapchain image this frame draws to.
    index: u32,
    read: union(enum) { none, pixels, buffer: struct { buffer: vk.VkBuffer, offset: u64, size: u64 } } = .none,

    pub fn beginComputePass(self: *Frame) ComputePass {
        return .{ .cmd = self.device.cmd };
    }

    pub fn beginRenderPass(self: *Frame, desc: gpu.RenderPassDesc) RenderPass {
        const d = self.device;
        const cmd = d.cmd;
        // The last frame's depth tests must finish before the clear overwrites the image.
        barrier(cmd, desc.depth.image, vk.VK_IMAGE_ASPECT_DEPTH_BIT, vk.VK_IMAGE_LAYOUT_UNDEFINED, vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL, depth_stages, vk.VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT, depth_stages, vk.VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | vk.VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT);
        const c = desc.clear_color;
        fns.vkCmdBeginRendering(cmd, &.{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_INFO,
            .renderArea = .{ .offset = .{ .x = 0, .y = 0 }, .extent = d.extent },
            .layerCount = 1,
            .colorAttachmentCount = 1,
            .pColorAttachments = &.{
                .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
                .imageView = d.views[self.index],
                .imageLayout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                .loadOp = vk.VK_ATTACHMENT_LOAD_OP_CLEAR,
                .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
                .clearValue = .{ .color = .{ .float32 = .{ @floatCast(c[0]), @floatCast(c[1]), @floatCast(c[2]), @floatCast(c[3]) } } },
            },
            .pDepthAttachment = &.{
                .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
                .imageView = desc.depth.view,
                .imageLayout = vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
                .loadOp = vk.VK_ATTACHMENT_LOAD_OP_CLEAR,
                .storeOp = vk.VK_ATTACHMENT_STORE_OP_DONT_CARE,
                .clearValue = .{ .depthStencil = .{ .depth = desc.clear_depth, .stencil = 0 } },
            },
        });
        return .{ .cmd = cmd };
    }

    pub fn readBuffer(self: *Frame, buffer: Buffer, offset: u64, size: u64) void {
        self.read = .{ .buffer = .{ .buffer = buffer.handle, .offset = offset, .size = size } };
    }

    pub fn readPixels(self: *Frame) void {
        self.read = .pixels;
    }

    pub fn present(self: *Frame) void {
        const d = self.device;
        const cmd = d.cmd;
        const image = d.images[self.index];
        const w = d.extent.width;
        const h = d.extent.height;
        const len: u64 = switch (self.read) {
            .none => 0,
            .buffer => |r| r.size,
            .pixels => @as(u64, w) * h * 4,
        };
        const staging: vk.VkBuffer = if (len == 0) null else d.stagingFor(len) catch |err| blk: {
            std.log.err("vulkan: readback staging: {t}", .{err});
            break :blk null;
        };
        const read_image = staging != null and self.read == .pixels;
        if (staging != null) {
            switch (self.read) {
                .none => unreachable,
                .buffer => |r| fns.vkCmdCopyBuffer(cmd, r.buffer, staging, 1, &.{ .srcOffset = r.offset, .dstOffset = 0, .size = r.size }),
                .pixels => {
                    barrier(cmd, image, vk.VK_IMAGE_ASPECT_COLOR_BIT, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_READ_BIT);
                    // Row length 0 packs rows tightly; the flipped viewport already put row 0 at the top.
                    fns.vkCmdCopyImageToBuffer(cmd, image, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, staging, 1, &.{
                        .imageSubresource = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
                        .imageExtent = .{ .width = w, .height = h, .depth = 1 },
                    });
                },
            }
            d.read_len = @intCast(len);
            // Makes the copy visible to the host once the fence signals.
            fns.vkCmdPipelineBarrier(cmd, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &.{
                .sType = vk.VK_STRUCTURE_TYPE_MEMORY_BARRIER,
                .srcAccessMask = vk.VK_ACCESS_TRANSFER_WRITE_BIT,
                .dstAccessMask = vk.VK_ACCESS_HOST_READ_BIT,
            }, 0, null, 0, null);
            d.read = .in_flight;
        }
        if (read_image)
            barrier(cmd, image, vk.VK_IMAGE_ASPECT_COLOR_BIT, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, 0, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0)
        else
            barrier(cmd, image, vk.VK_IMAGE_ASPECT_COLOR_BIT, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0);
        if (d.timestamps != null) fns.vkCmdWriteTimestamp(cmd, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, d.timestamps, 1);
        check(fns.vkEndCommandBuffer(cmd)) catch return;
        check(fns.vkResetFences(d.device, 1, &d.frame_done)) catch return;
        check(fns.vkQueueSubmit(d.queue, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &d.acquired,
            .pWaitDstStageMask = &@as(vk.VkPipelineStageFlags, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT),
            .commandBufferCount = 1,
            .pCommandBuffers = &cmd,
            .signalSemaphoreCount = 1,
            .pSignalSemaphores = &d.rendered[self.index],
        }, d.frame_done)) catch return;
        d.timed = d.timestamps != null;
        // Out of date or suboptimal is ignored: the swapchain is never recreated (see Device.swapchain).
        _ = fns.vkQueuePresentKHR(d.queue, &.{
            .sType = vk.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &d.rendered[self.index],
            .swapchainCount = 1,
            .pSwapchains = &d.swapchain,
            .pImageIndices = &self.index,
        });
    }
};

pub const ComputePass = struct {
    cmd: vk.VkCommandBuffer,

    pub fn setPipeline(self: *ComputePass, pipeline: ComputePipeline) void {
        fns.vkCmdBindPipeline(self.cmd, vk.VK_PIPELINE_BIND_POINT_COMPUTE, pipeline.handle);
    }

    pub fn setBindGroup(self: *ComputePass, group: BindGroup) void {
        fns.vkCmdBindDescriptorSets(self.cmd, vk.VK_PIPELINE_BIND_POINT_COMPUTE, group.layout, 0, 1, &group.set, 0, null);
    }

    pub fn dispatch(self: *ComputePass, groups: u32) void {
        fns.vkCmdDispatch(self.cmd, groups, 1, 1);
    }

    /// Makes the pass's writes visible to everything the contract lets later commands read them as.
    pub fn end(self: *ComputePass) void {
        fns.vkCmdPipelineBarrier(
            self.cmd,
            vk.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
            vk.VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT | vk.VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | vk.VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | vk.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | vk.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | vk.VK_PIPELINE_STAGE_TRANSFER_BIT,
            0,
            1,
            &.{
                .sType = vk.VK_STRUCTURE_TYPE_MEMORY_BARRIER,
                .srcAccessMask = vk.VK_ACCESS_SHADER_WRITE_BIT,
                .dstAccessMask = vk.VK_ACCESS_INDIRECT_COMMAND_READ_BIT | vk.VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | vk.VK_ACCESS_INDEX_READ_BIT | vk.VK_ACCESS_UNIFORM_READ_BIT | vk.VK_ACCESS_SHADER_READ_BIT | vk.VK_ACCESS_SHADER_WRITE_BIT | vk.VK_ACCESS_TRANSFER_READ_BIT,
            },
            0,
            null,
            0,
            null,
        );
    }
};

pub const RenderPass = struct {
    cmd: vk.VkCommandBuffer,

    pub fn setPipeline(self: *RenderPass, pipeline: RenderPipeline) void {
        fns.vkCmdBindPipeline(self.cmd, vk.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline.handle);
    }

    pub fn setBindGroup(self: *RenderPass, group: BindGroup) void {
        fns.vkCmdBindDescriptorSets(self.cmd, vk.VK_PIPELINE_BIND_POINT_GRAPHICS, group.layout, 0, 1, &group.set, 0, null);
    }

    pub fn setVertexBuffer(self: *RenderPass, buffer: Buffer) void {
        fns.vkCmdBindVertexBuffers(self.cmd, 0, 1, &buffer.handle, &@as(vk.VkDeviceSize, 0));
    }

    pub fn setIndexBuffer(self: *RenderPass, buffer: Buffer) void {
        fns.vkCmdBindIndexBuffer(self.cmd, buffer.handle, 0, vk.VK_INDEX_TYPE_UINT32);
    }

    pub fn drawIndexedIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        fns.vkCmdDrawIndexedIndirect(self.cmd, args.handle, offset, 1, 20);
    }

    pub fn end(self: *RenderPass) void {
        fns.vkCmdEndRendering(self.cmd);
    }
};

const api_1_3: u32 = (1 << 22) | (3 << 12);
const depth_stages = vk.VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | vk.VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;

fn vkFormat(format: gpu.TextureFormat) vk.VkFormat {
    return switch (format) {
        .bgra8_unorm => vk.VK_FORMAT_B8G8R8A8_UNORM,
        .rgba8_unorm => vk.VK_FORMAT_R8G8B8A8_UNORM,
        .depth32_float => vk.VK_FORMAT_D32_SFLOAT,
    };
}

fn descriptorType(kind: gpu.Binding) vk.VkDescriptorType {
    return switch (kind) {
        .uniform => vk.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER,
        .storage => vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
    };
}

fn imageView(device: vk.VkDevice, image: vk.VkImage, format: vk.VkFormat, aspect: vk.VkImageAspectFlags) !vk.VkImageView {
    var view: vk.VkImageView = null;
    try check(fns.vkCreateImageView(device, &.{
        .sType = vk.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
        .image = image,
        .viewType = vk.VK_IMAGE_VIEW_TYPE_2D,
        .format = format,
        .subresourceRange = .{ .aspectMask = aspect, .levelCount = 1, .layerCount = 1 },
    }, null, &view));
    return view;
}

fn barrier(
    cmd: vk.VkCommandBuffer,
    image: vk.VkImage,
    aspect: vk.VkImageAspectFlags,
    old: vk.VkImageLayout,
    new: vk.VkImageLayout,
    src_stage: vk.VkPipelineStageFlags,
    src_access: vk.VkAccessFlags,
    dst_stage: vk.VkPipelineStageFlags,
    dst_access: vk.VkAccessFlags,
) void {
    fns.vkCmdPipelineBarrier(cmd, src_stage, dst_stage, 0, 0, null, 0, null, 1, &.{
        .sType = vk.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
        .srcAccessMask = src_access,
        .dstAccessMask = dst_access,
        .oldLayout = old,
        .newLayout = new,
        .srcQueueFamilyIndex = vk.VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = vk.VK_QUEUE_FAMILY_IGNORED,
        .image = image,
        .subresourceRange = .{ .aspectMask = aspect, .levelCount = 1, .layerCount = 1 },
    });
}

fn destroy(dev: vk.VkDevice, obj: Owned) void {
    switch (obj) {
        .memory => |o| fns.vkFreeMemory(dev, o, null),
        .buffer => |o| fns.vkDestroyBuffer(dev, o, null),
        .image => |o| fns.vkDestroyImage(dev, o, null),
        .view => |o| fns.vkDestroyImageView(dev, o, null),
        .module => |o| fns.vkDestroyShaderModule(dev, o, null),
        .set_layout => |o| fns.vkDestroyDescriptorSetLayout(dev, o, null),
        .pipeline_layout => |o| fns.vkDestroyPipelineLayout(dev, o, null),
        .pipeline => |o| fns.vkDestroyPipeline(dev, o, null),
        .pool => |o| fns.vkDestroyDescriptorPool(dev, o, null),
    }
}

fn has(extensions: []const vk.VkExtensionProperties, name: [*:0]const u8) bool {
    for (extensions) |ext| {
        if (std.mem.orderZ(u8, @ptrCast(&ext.extensionName), name) == .eq) return true;
    }
    return false;
}

/// Passes through success codes such as VK_INCOMPLETE and VK_SUBOPTIMAL_KHR.
fn result(r: vk.VkResult) !vk.VkResult {
    if (r >= 0) return r;
    std.log.err("vulkan: VkResult {d}", .{r});
    return error.Vulkan;
}

fn check(r: vk.VkResult) !void {
    _ = try result(r);
}

fn fail(what: []const u8) error{Sdl} {
    std.log.err("{s}: {s}", .{ what, sdl.SDL_GetError() });
    return error.Sdl;
}
