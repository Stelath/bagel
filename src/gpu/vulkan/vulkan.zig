//! Vulkan backend. Implements the interface in src/gpu.zig. The loader is opened by SDL at run
//! time, so nothing links against it.

const std = @import("std");
const sdl = @import("sdl");
const vk = @import("vk");
const gpu = @import("../../gpu.zig");

const max_images = 8;
const max_bindings = 32;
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
    vkGetPhysicalDeviceFeatures: Pfn("vkGetPhysicalDeviceFeatures"),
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
    vkCreateSampler: Pfn("vkCreateSampler"),
    vkDestroySampler: Pfn("vkDestroySampler"),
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
    vkCmdDraw: Pfn("vkCmdDraw"),
    vkCmdDrawIndexedIndirect: Pfn("vkCmdDrawIndexedIndirect"),
    vkCmdDispatch: Pfn("vkCmdDispatch"),
    vkCmdCopyBuffer: Pfn("vkCmdCopyBuffer"),
    vkCmdCopyImageToBuffer: Pfn("vkCmdCopyImageToBuffer"),
    vkCmdCopyBufferToImage: Pfn("vkCmdCopyBufferToImage"),
    vkCmdBlitImage: Pfn("vkCmdBlitImage"),
    vkCmdSetViewport: Pfn("vkCmdSetViewport"),
    vkCmdSetScissor: Pfn("vkCmdSetScissor"),
    vkQueueSubmit: Pfn("vkQueueSubmit"),
    vkQueueWaitIdle: Pfn("vkQueueWaitIdle"),
};
var fns: Fns = undefined;

/// Fills every entry `instance` resolves; global functions resolve only with a null instance.
fn load(gipa: Pfn("vkGetInstanceProcAddr"), instance: vk.VkInstance) void {
    inline for (@typeInfo(Fns).@"struct".field_names) |name| {
        if (gipa(instance, name)) |f| @field(fns, name) = @ptrCast(f);
    }
}

pub const Buffer = struct { handle: vk.VkBuffer, mapped: [*]u8 };
pub const Texture = struct {
    image: vk.VkImage,
    /// All levels and layers, for sampling.
    view: vk.VkImageView,
    /// For render targets, one view per level and layer, at `level * layers + layer`; else empty.
    attachments: []vk.VkImageView,
    memory: vk.VkDeviceMemory,
    width: u32,
    height: u32,
    layers: u32,
    format: gpu.TextureFormat,
    usage: gpu.TextureUsage,
};
pub const Sampler = vk.VkSampler;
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
    texture: Texture,
    sampler: vk.VkSampler,
    module: vk.VkShaderModule,
    set_layout: vk.VkDescriptorSetLayout,
    pipeline_layout: vk.VkPipelineLayout,
    pipeline: vk.VkPipeline,
    pool: vk.VkDescriptorPool,
};

const Staging = struct { buffer: vk.VkBuffer = null, memory: vk.VkDeviceMemory = null, mapped: [*]u8 = undefined, size: u64 = 0 };

pub const Device = struct {
    instance: vk.VkInstance,
    /// Null on an offscreen device, which draws every frame into `offscreen` and has no swapchain.
    surface: vk.VkSurfaceKHR,
    physical: vk.VkPhysicalDevice,
    memory: vk.VkPhysicalDeviceMemoryProperties,
    device: vk.VkDevice,
    queue: vk.VkQueue,
    swapchain: vk.VkSwapchainKHR = null,
    format: vk.VkFormat,
    /// The surface size frames are drawn at, from `resize`.
    extent: vk.VkExtent2D,
    /// The swapchain images' size: `extent` unless the surface cannot take it.
    swap_extent: vk.VkExtent2D = .{},
    /// The surface's own size when the swapchain was built.
    surface_extent: vk.VkExtent2D = .{},
    /// When `swap_extent` differs from `extent`, frames are drawn here at `extent` and scaled into the swapchain image.
    offscreen: ?Texture = null,
    /// `beginFrame` rebuilds the swapchain: `extent` changed, or the surface reported it out of date or suboptimal.
    stale: bool = true,
    image_count: u32 = 0,
    images: [max_images]vk.VkImage = undefined,
    views: [max_images]vk.VkImageView = undefined,
    /// One per image: the presentation engine may still wait on an image's semaphore. Made for every possible
    /// image so a rebuilt swapchain with more images needs no new ones.
    rendered: [max_images]vk.VkSemaphore = undefined,
    acquired: vk.VkSemaphore = null,
    // shortcut: one frame in flight, so writeBuffer and readbacks need no ring of copies; allow more when CPU time matters.
    /// Reset only just before a submit, so waiting on it never deadlocks.
    frame_done: vk.VkFence = null,
    pool: vk.VkCommandPool = null,
    cmd: vk.VkCommandBuffer = null,
    /// For copies that run outside frames, such as `writeTexture`.
    upload_cmd: vk.VkCommandBuffer = null,
    /// 1 when the device cannot filter anisotropically.
    max_anisotropy: f32 = 1,
    /// Whether the device samples BC textures.
    bc: bool = false,
    owned: std.ArrayList(Owned) = .empty,
    /// Host-visible copy target for readbacks.
    staging: Staging = .{},
    /// Host-visible copy source for `writeTexture`.
    upload: Staging = .{},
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
    pub fn init(window: ?*sdl.SDL_Window) !Device {
        // A window's VULKAN flag already made SDL load the library.
        if (window == null and !sdl.SDL_Vulkan_LoadLibrary(null)) return fail("SDL_Vulkan_LoadLibrary");
        const gipa: Pfn("vkGetInstanceProcAddr") = @ptrCast(sdl.SDL_Vulkan_GetVkGetInstanceProcAddr() orelse return fail("SDL_Vulkan_GetVkGetInstanceProcAddr"));
        load(gipa, null);

        var ext_names: [32][*:0]const u8 = undefined;
        var ext_count: u32 = 0;
        if (window != null) {
            const sdl_exts = sdl.SDL_Vulkan_GetInstanceExtensions(&ext_count) orelse return fail("SDL_Vulkan_GetInstanceExtensions");
            for (sdl_exts[0..ext_count], 0..) |name, i| ext_names[i] = name;
        }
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
        if (window) |w| if (!sdl.SDL_Vulkan_CreateSurface(w, @ptrCast(instance), null, @ptrCast(&surface))) return fail("SDL_Vulkan_CreateSurface");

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
                var present: vk.VkBool32 = vk.VK_TRUE;
                if (surface != null) try check(fns.vkGetPhysicalDeviceSurfaceSupportKHR(physical, @intCast(i), surface, &present));
                if (props.queueFlags & queue_flags == queue_flags and present == vk.VK_TRUE) break :pick .{ physical, @as(u32, @intCast(i)), props.timestampValidBits };
            }
        } else return error.NoVulkanDevice;

        var dev_exts: [2][*:0]const u8 = .{ vk.VK_KHR_SWAPCHAIN_EXTENSION_NAME, undefined };
        var dev_ext_count: u32 = @intFromBool(surface != null);
        available_count = available.len;
        try check(fns.vkEnumerateDeviceExtensionProperties(physical, null, &available_count, &available));
        // Required whenever the driver (MoltenVK) offers it; spelled out because vulkan.h files it under beta.
        if (has(available[0..available_count], "VK_KHR_portability_subset")) {
            dev_exts[dev_ext_count] = "VK_KHR_portability_subset";
            dev_ext_count += 1;
        }
        var features: vk.VkPhysicalDeviceFeatures = undefined;
        fns.vkGetPhysicalDeviceFeatures(physical, &features);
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
            .pEnabledFeatures = &.{ .samplerAnisotropy = features.samplerAnisotropy, .textureCompressionBC = features.textureCompressionBC },
        }, null, &device));
        var queue: vk.VkQueue = null;
        fns.vkGetDeviceQueue(device, family, 0, &queue);

        // UNORM, not sRGB, so read-back pixels match the other backends. Offscreen, B8G8R8A8 as on Metal;
        // every device can draw to it and copy from it.
        var format: vk.VkFormat = vk.VK_FORMAT_B8G8R8A8_UNORM;
        var w: c_int = @intCast(gpu.offscreen_size[0]);
        var h: c_int = @intCast(gpu.offscreen_size[1]);
        if (window) |win| {
            var formats: [64]vk.VkSurfaceFormatKHR = undefined;
            var format_count: u32 = formats.len;
            try check(fns.vkGetPhysicalDeviceSurfaceFormatsKHR(physical, surface, &format_count, &formats));
            format = for (formats[0..format_count]) |f| {
                if (f.colorSpace == vk.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR and
                    (f.format == vk.VK_FORMAT_B8G8R8A8_UNORM or f.format == vk.VK_FORMAT_R8G8B8A8_UNORM)) break f.format;
            } else return error.NoUnormSurfaceFormat;
            if (!sdl.SDL_GetWindowSizeInPixels(win, &w, &h)) return fail("SDL_GetWindowSizeInPixels");
        }

        var self: Device = .{
            .instance = instance,
            .surface = surface,
            .physical = physical,
            .memory = undefined,
            .device = device,
            .queue = queue,
            .format = format,
            .extent = .{ .width = @intCast(@max(w, 1)), .height = @intCast(@max(h, 1)) },
        };
        fns.vkGetPhysicalDeviceMemoryProperties(physical, &self.memory);
        var props: vk.VkPhysicalDeviceProperties = undefined;
        fns.vkGetPhysicalDeviceProperties(physical, &props);
        if (features.samplerAnisotropy == vk.VK_TRUE) self.max_anisotropy = props.limits.maxSamplerAnisotropy;
        self.bc = features.textureCompressionBC == vk.VK_TRUE;
        if (timestamp_bits > 0) {
            self.tick_ns = props.limits.timestampPeriod;
            self.tick_mask = std.math.shr(u64, std.math.maxInt(u64), 64 - timestamp_bits);
            try check(fns.vkCreateQueryPool(device, &.{ .sType = vk.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, .queryType = vk.VK_QUERY_TYPE_TIMESTAMP, .queryCount = 2 }, null, &self.timestamps));
        }
        const semaphore_info: vk.VkSemaphoreCreateInfo = .{ .sType = vk.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
        for (&self.rendered) |*sem| try check(fns.vkCreateSemaphore(device, &semaphore_info, null, sem));
        try check(fns.vkCreateSemaphore(device, &semaphore_info, null, &self.acquired));
        try check(fns.vkCreateFence(device, &.{ .sType = vk.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = vk.VK_FENCE_CREATE_SIGNALED_BIT }, null, &self.frame_done));
        try check(fns.vkCreateCommandPool(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .flags = vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
            .queueFamilyIndex = family,
        }, null, &self.pool));
        var cmds: [2]vk.VkCommandBuffer = undefined;
        try check(fns.vkAllocateCommandBuffers(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = self.pool,
            .level = vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = cmds.len,
        }, &cmds));
        self.cmd, self.upload_cmd = cmds;
        return self;
    }

    pub fn deinit(self: *Device) void {
        const dev = self.device;
        _ = fns.vkDeviceWaitIdle(dev);
        while (self.owned.pop()) |obj| destroy(dev, obj);
        self.owned.deinit(gpa);
        for ([_]Staging{ self.staging, self.upload }) |s| {
            fns.vkDestroyBuffer(dev, s.buffer, null);
            fns.vkFreeMemory(dev, s.memory, null);
        }
        fns.vkDestroyCommandPool(dev, self.pool, null);
        fns.vkDestroyFence(dev, self.frame_done, null);
        fns.vkDestroyQueryPool(dev, self.timestamps, null);
        fns.vkDestroySemaphore(dev, self.acquired, null);
        for (self.rendered) |sem| fns.vkDestroySemaphore(dev, sem, null);
        self.destroySwapchainImages();
        // The swapchain and surface functions exist only with their extensions, so only with a surface.
        if (self.surface != null) fns.vkDestroySwapchainKHR(dev, self.swapchain, null);
        fns.vkDestroyDevice(dev, null);
        if (self.surface != null) fns.vkDestroySurfaceKHR(self.instance, self.surface, null);
        fns.vkDestroyInstance(self.instance, null);
        if (self.surface == null) sdl.SDL_Vulkan_UnloadLibrary();
    }

    pub fn size(self: *const Device) [2]u32 {
        return .{ self.extent.width, self.extent.height };
    }

    pub fn resize(self: *Device, width: u32, height: u32) void {
        if (width == self.extent.width and height == self.extent.height) return;
        self.extent = .{ .width = width, .height = height };
        self.stale = true;
    }

    pub fn colorFormat(self: *const Device) gpu.TextureFormat {
        return if (self.format == vk.VK_FORMAT_B8G8R8A8_UNORM) .bgra8_unorm else .rgba8_unorm;
    }

    pub fn supports(self: *const Device, format: gpu.TextureFormat) bool {
        return !gpu.compressed(format) or self.bc;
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

    pub fn createTexture(self: *Device, desc: gpu.TextureDesc) !Texture {
        if (desc.dimension == .@"2d" and desc.layers != 1) return error.InvalidTexture;
        const texture = try self.createImage(desc);
        try self.own(.{ .texture = texture });
        const cmd = try self.beginUpload();
        transition(cmd, texture.image, all(aspectOf(desc.format)), .{ .layout = vk.VK_IMAGE_LAYOUT_UNDEFINED, .stages = vk.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, .access = 0 }, resting(texture));
        try self.endUpload();
        return texture;
    }

    pub fn writeTexture(self: *Device, texture: Texture, level: u32, layer: u32, data: []const u8) void {
        const w = @max(1, texture.width >> @intCast(level));
        const h = @max(1, texture.height >> @intCast(level));
        std.debug.assert(data.len == gpu.dataSize(texture.format, w, h));
        const staging = self.grow(&self.upload, data.len) catch |err| return std.log.err("vulkan: writeTexture staging: {t}", .{err});
        @memcpy(self.upload.mapped[0..data.len], data);
        const cmd = self.beginUpload() catch return;
        const range: vk.VkImageSubresourceRange = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = level, .levelCount = 1, .baseArrayLayer = layer, .layerCount = 1 };
        // From UNDEFINED, since the copy replaces all of it; earlier frames' uses must finish first.
        var before = resting(texture);
        before.layout = vk.VK_IMAGE_LAYOUT_UNDEFINED;
        transition(cmd, texture.image, range, before, copy_dst);
        fns.vkCmdCopyBufferToImage(cmd, staging, texture.image, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &.{
            .imageSubresource = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = level, .baseArrayLayer = layer, .layerCount = 1 },
            .imageExtent = .{ .width = w, .height = h, .depth = 1 },
        });
        transition(cmd, texture.image, range, copy_dst, resting(texture));
        self.endUpload() catch {};
    }

    pub fn destroyTexture(self: *Device, texture: Texture) void {
        // The submitted frame may still use it.
        check(fns.vkWaitForFences(self.device, 1, &self.frame_done, vk.VK_TRUE, forever)) catch {};
        for (self.owned.items, 0..) |obj, i| if (obj == .texture and obj.texture.image == texture.image) {
            destroy(self.device, self.owned.orderedRemove(i));
            return;
        };
    }

    pub fn createSampler(self: *Device, desc: gpu.SamplerDesc) !Sampler {
        const address: vk.VkSamplerAddressMode = switch (desc.address_mode) {
            .repeat => vk.VK_SAMPLER_ADDRESS_MODE_REPEAT,
            .mirror_repeat => vk.VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT,
            .clamp_to_edge => vk.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
        };
        const anisotropy = @min(@as(f32, @floatFromInt(desc.max_anisotropy)), self.max_anisotropy);
        var sampler: vk.VkSampler = null;
        try check(fns.vkCreateSampler(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
            .magFilter = filter(desc.mag_filter),
            .minFilter = filter(desc.min_filter),
            .mipmapMode = if (desc.mip_filter == .linear) vk.VK_SAMPLER_MIPMAP_MODE_LINEAR else vk.VK_SAMPLER_MIPMAP_MODE_NEAREST,
            .addressModeU = address,
            .addressModeV = address,
            .addressModeW = address,
            .anisotropyEnable = @intFromBool(anisotropy > 1),
            .maxAnisotropy = anisotropy,
            .compareEnable = @intFromBool(desc.compare != null),
            .compareOp = compareOp(desc.compare orelse .always),
            // A max of 0 would keep every lookup on level 0.
            .maxLod = vk.VK_LOD_CLAMP_NONE,
        }, null, &sampler));
        try self.own(.{ .sampler = sampler });
        return sampler;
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
        const vertex = desc.vertex orelse gpu.VertexLayout{ .stride = 0, .attributes = &.{} };
        if (vertex.attributes.len > attributes.len) return error.TooManyVertexAttributes;
        for (vertex.attributes, attributes[0..vertex.attributes.len]) |a, *out| out.* = .{
            .location = a.location,
            .binding = 0,
            .format = switch (a.format) {
                .float32x3 => vk.VK_FORMAT_R32G32B32_SFLOAT,
            },
            .offset = a.offset,
        };
        const depth = desc.depth orelse gpu.DepthState{ .compare = .always, .write = false };
        const depth_state: vk.VkPipelineDepthStencilStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
            .depthTestEnable = vk.VK_TRUE,
            .depthWriteEnable = @intFromBool(depth.write),
            .depthCompareOp = compareOp(depth.compare),
        };
        const color_format = if (desc.color_format) |f| vkFormat(f) else vk.VK_FORMAT_UNDEFINED;
        const color_count: u32 = @intFromBool(desc.color_format != null);
        const dynamic = [_]vk.VkDynamicState{ vk.VK_DYNAMIC_STATE_VIEWPORT, vk.VK_DYNAMIC_STATE_SCISSOR };
        var pipeline: vk.VkPipeline = null;
        try check(fns.vkCreateGraphicsPipelines(self.device, null, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &vk.VkPipelineRenderingCreateInfo{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                .colorAttachmentCount = color_count,
                .pColorAttachmentFormats = &color_format,
                .depthAttachmentFormat = if (desc.depth) |d| vkFormat(d.format) else vk.VK_FORMAT_UNDEFINED,
            },
            .stageCount = stages.len,
            .pStages = &stages,
            .pVertexInputState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
                .vertexBindingDescriptionCount = @intFromBool(desc.vertex != null),
                .pVertexBindingDescriptions = &.{ .binding = 0, .stride = vertex.stride, .inputRate = vk.VK_VERTEX_INPUT_RATE_VERTEX },
                .vertexAttributeDescriptionCount = @intCast(vertex.attributes.len),
                .pVertexAttributeDescriptions = &attributes,
            },
            .pInputAssemblyState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST },
            // Set in beginRenderPass, so pipelines outlive a change of surface size.
            .pViewportState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .scissorCount = 1 },
            .pDynamicState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, .dynamicStateCount = dynamic.len, .pDynamicStates = &dynamic },
            .pRasterizationState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
                .polygonMode = vk.VK_POLYGON_MODE_FILL,
                .cullMode = switch (desc.cull_mode) {
                    .none => vk.VK_CULL_MODE_NONE,
                    .front => vk.VK_CULL_MODE_FRONT_BIT,
                    .back => vk.VK_CULL_MODE_BACK_BIT,
                },
                .frontFace = vk.VK_FRONT_FACE_COUNTER_CLOCKWISE,
                .depthBiasEnable = @intFromBool(depth.bias != 0 or depth.slope_bias != 0),
                .depthBiasConstantFactor = @floatFromInt(depth.bias),
                .depthBiasSlopeFactor = depth.slope_bias,
                .lineWidth = 1,
            },
            .pMultisampleState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = vk.VK_SAMPLE_COUNT_1_BIT },
            .pDepthStencilState = if (desc.depth != null) &depth_state else null,
            .pColorBlendState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
                .attachmentCount = color_count,
                .pAttachments = &.{
                    .colorWriteMask = vk.VK_COLOR_COMPONENT_R_BIT | vk.VK_COLOR_COMPONENT_G_BIT | vk.VK_COLOR_COMPONENT_B_BIT | vk.VK_COLOR_COMPONENT_A_BIT,
                    .blendEnable = @intFromBool(desc.blend),
                    .srcColorBlendFactor = vk.VK_BLEND_FACTOR_SRC_ALPHA,
                    .dstColorBlendFactor = vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
                    .colorBlendOp = vk.VK_BLEND_OP_ADD,
                    .srcAlphaBlendFactor = vk.VK_BLEND_FACTOR_ZERO,
                    .dstAlphaBlendFactor = vk.VK_BLEND_FACTOR_ONE,
                    .alphaBlendOp = vk.VK_BLEND_OP_ADD,
                },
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
    pub fn createBindGroup(self: *Device, pipeline: anytype, resources: []const gpu.Resource) !BindGroup {
        const layout: Layout = pipeline.layout;
        if (resources.len != layout.len) return error.BindingCountMismatch;
        // One entry per binding: the pool adds up entries of the same type.
        var sizes: [max_bindings]vk.VkDescriptorPoolSize = undefined;
        for (layout.bindings[0..layout.len], sizes[0..layout.len]) |kind, *s| s.* = .{ .type = descriptorType(kind), .descriptorCount = 1 };
        var pool: vk.VkDescriptorPool = null;
        try check(fns.vkCreateDescriptorPool(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
            .maxSets = 1,
            .poolSizeCount = @intCast(layout.len),
            .pPoolSizes = &sizes,
        }, null, &pool));
        try self.own(.{ .pool = pool });
        var set: vk.VkDescriptorSet = null;
        try check(fns.vkAllocateDescriptorSets(self.device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
            .descriptorPool = pool,
            .descriptorSetCount = 1,
            .pSetLayouts = &layout.set,
        }, &set));
        var buffers: [max_bindings]vk.VkDescriptorBufferInfo = undefined;
        var images: [max_bindings]vk.VkDescriptorImageInfo = undefined;
        var writes: [max_bindings]vk.VkWriteDescriptorSet = undefined;
        for (resources, layout.bindings[0..layout.len], 0..) |resource, kind, i| {
            const wanted: std.meta.Tag(gpu.Resource) = switch (kind) {
                .uniform, .storage => .buffer,
                .texture => .texture,
                .sampler => .sampler,
            };
            if (resource != wanted) return error.BindingKindMismatch;
            writes[i] = .{
                .sType = vk.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
                .dstSet = set,
                .dstBinding = @intCast(i),
                .descriptorCount = 1,
                .descriptorType = descriptorType(kind),
            };
            switch (resource) {
                .buffer => |b| {
                    buffers[i] = .{ .buffer = b.handle, .offset = 0, .range = vk.VK_WHOLE_SIZE };
                    writes[i].pBufferInfo = &buffers[i];
                },
                .texture => |t| {
                    images[i] = .{ .imageView = t.view, .imageLayout = vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
                    writes[i].pImageInfo = &images[i];
                },
                .sampler => |x| {
                    images[i] = .{ .sampler = x };
                    writes[i].pImageInfo = &images[i];
                },
            }
        }
        fns.vkUpdateDescriptorSets(self.device, @intCast(resources.len), &writes, 0, null);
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
        if (self.stale and !try self.buildSwapchain()) return null; // window minimised
        var index: u32 = 0;
        if (self.surface != null) {
            const acquired = fns.vkAcquireNextImageKHR(dev, self.swapchain, forever, self.acquired, null, &index);
            if (acquired == vk.VK_ERROR_OUT_OF_DATE_KHR) {
                self.stale = true;
                return null;
            }
            if (acquired == vk.VK_SUBOPTIMAL_KHR) self.suboptimal();
            try check(acquired);
        }
        const cmd = self.cmd;
        try check(fns.vkBeginCommandBuffer(cmd, &.{ .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT }));
        if (self.timestamps != null) {
            fns.vkCmdResetQueryPool(cmd, self.timestamps, 0, 2);
            fns.vkCmdWriteTimestamp(cmd, vk.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, self.timestamps, 0);
        }
        const image, const view = if (self.offscreen) |o| .{ o.image, o.view } else .{ self.images[index], self.views[index] };
        // Waits only on the acquire semaphore's stage, so compute passes before the render pass run freely.
        transition(cmd, image, all(vk.VK_IMAGE_ASPECT_COLOR_BIT), .{ .layout = vk.VK_IMAGE_LAYOUT_UNDEFINED, .stages = vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, .access = 0 }, color_target);
        return .{ .device = self, .index = index, .image = image, .view = view };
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

    /// shortcut: passes are not timed one by one; write a timestamp query at each pass boundary when a Vulkan
    /// breakdown is wanted.
    pub fn timePasses(self: *Device, on: bool) void {
        _ = .{ self, on };
    }

    pub fn passTimes(self: *Device) ?[]const f64 {
        _ = self;
        return null;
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

    /// Returns `staging`'s buffer, grown to at least `len` bytes. Only called once the GPU is done with it:
    /// readbacks after `beginFrame` waited, uploads after the last upload waited.
    fn grow(self: *Device, staging: *Staging, len: u64) !vk.VkBuffer {
        if (staging.size < len) {
            const grown = try self.hostBuffer(len, vk.VK_BUFFER_USAGE_TRANSFER_SRC_BIT | vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT);
            fns.vkDestroyBuffer(self.device, staging.buffer, null);
            fns.vkFreeMemory(self.device, staging.memory, null);
            staging.* = grown;
        }
        return staging.buffer;
    }

    /// A device-local image with its views, not yet owned and in no layout yet.
    fn createImage(self: *Device, desc: gpu.TextureDesc) !Texture {
        const dev = self.device;
        const format = vkFormat(desc.format);
        const aspect = aspectOf(desc.format);
        var usage: vk.VkImageUsageFlags = 0;
        if (desc.usage.sampled) usage |= vk.VK_IMAGE_USAGE_SAMPLED_BIT;
        if (desc.usage.render_target) usage |= if (desc.format == .depth32_float) vk.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT else vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
        if (desc.usage.copy_dst) usage |= vk.VK_IMAGE_USAGE_TRANSFER_DST_BIT;
        if (desc.usage.copy_src) usage |= vk.VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
        var image: vk.VkImage = null;
        try check(fns.vkCreateImage(dev, &.{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = vk.VK_IMAGE_TYPE_2D,
            .format = format,
            .extent = .{ .width = desc.width, .height = desc.height, .depth = 1 },
            .mipLevels = desc.mip_levels,
            .arrayLayers = desc.layers,
            .samples = vk.VK_SAMPLE_COUNT_1_BIT,
            .tiling = vk.VK_IMAGE_TILING_OPTIMAL,
            .usage = usage,
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .initialLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED,
        }, null, &image));
        errdefer fns.vkDestroyImage(dev, image, null);
        var needs: vk.VkMemoryRequirements = undefined;
        fns.vkGetImageMemoryRequirements(dev, image, &needs);
        const memory = try self.allocate(needs, vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        errdefer fns.vkFreeMemory(dev, memory, null);
        try check(fns.vkBindImageMemory(dev, image, memory, 0));
        const view_type: vk.VkImageViewType = switch (desc.dimension) {
            .@"2d" => vk.VK_IMAGE_VIEW_TYPE_2D,
            .@"2d_array" => vk.VK_IMAGE_VIEW_TYPE_2D_ARRAY,
        };
        const view = try imageView(dev, image, view_type, format, all(aspect));
        errdefer fns.vkDestroyImageView(dev, view, null);
        const attachments = try gpa.alloc(vk.VkImageView, if (desc.usage.render_target) desc.mip_levels * desc.layers else 0);
        var made: usize = 0;
        errdefer {
            for (attachments[0..made]) |v| fns.vkDestroyImageView(dev, v, null);
            gpa.free(attachments);
        }
        // Attachment views must name a single level.
        for (attachments, 0..) |*v, i| {
            v.* = try imageView(dev, image, vk.VK_IMAGE_VIEW_TYPE_2D, format, .{ .aspectMask = aspect, .baseMipLevel = @intCast(i / desc.layers), .levelCount = 1, .baseArrayLayer = @intCast(i % desc.layers), .layerCount = 1 });
            made += 1;
        }
        return .{ .image = image, .view = view, .attachments = attachments, .memory = memory, .width = desc.width, .height = desc.height, .layers = desc.layers, .format = desc.format, .usage = desc.usage };
    }

    /// Starts commands that `endUpload` runs to completion at once, so they may be recorded mid-frame.
    fn beginUpload(self: *Device) !vk.VkCommandBuffer {
        try check(fns.vkBeginCommandBuffer(self.upload_cmd, &.{ .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT }));
        return self.upload_cmd;
    }

    // shortcut: every upload waits for the queue to go idle, frames in flight included; batch uploads when loading many textures is slow.
    fn endUpload(self: *Device) !void {
        try check(fns.vkEndCommandBuffer(self.upload_cmd));
        try check(fns.vkQueueSubmit(self.queue, 1, &.{ .sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &self.upload_cmd }, null));
        try check(fns.vkQueueWaitIdle(self.queue));
    }

    /// Rebuilds the swapchain, or offscreen only `offscreen`, for `extent`. False when the surface has no pixels (window minimised).
    fn buildSwapchain(self: *Device) !bool {
        const dev = self.device;
        if (self.surface == null) {
            try check(fns.vkDeviceWaitIdle(dev));
            self.destroySwapchainImages();
            try self.createOffscreen();
            self.stale = false;
            return true;
        }
        var caps: vk.VkSurfaceCapabilitiesKHR = undefined;
        try check(fns.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(self.physical, self.surface, &caps));
        // Surfaces that scale any image size to the window (MoltenVK, Wayland) take `extent` as it is; surfaces
        // fixed to the window's size (Windows, X11) get frames drawn at `extent` offscreen and scaled in at present.
        const extent: vk.VkExtent2D = .{
            .width = std.math.clamp(self.extent.width, caps.minImageExtent.width, caps.maxImageExtent.width),
            .height = std.math.clamp(self.extent.height, caps.minImageExtent.height, caps.maxImageExtent.height),
        };
        if (extent.width == 0 or extent.height == 0) return false;
        // The last frame's present may still use the old images.
        try check(fns.vkDeviceWaitIdle(dev));
        self.destroySwapchainImages();
        const old = self.swapchain;
        try check(fns.vkCreateSwapchainKHR(dev, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = self.surface,
            .minImageCount = caps.minImageCount,
            .imageFormat = self.format,
            .imageColorSpace = vk.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR,
            .imageExtent = extent,
            .imageArrayLayers = 1,
            // TRANSFER_SRC so readPixels can copy from it, TRANSFER_DST so an offscreen frame can be scaled into it.
            .imageUsage = vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vk.VK_IMAGE_USAGE_TRANSFER_SRC_BIT | vk.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .imageSharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .preTransform = caps.currentTransform,
            // The lowest supported bit, which is OPAQUE whenever that is offered.
            .compositeAlpha = caps.supportedCompositeAlpha & (~caps.supportedCompositeAlpha +% 1),
            .presentMode = vk.VK_PRESENT_MODE_FIFO_KHR,
            .clipped = vk.VK_TRUE,
            .oldSwapchain = old,
        }, null, &self.swapchain));
        fns.vkDestroySwapchainKHR(dev, old, null);
        self.swap_extent = extent;
        self.surface_extent = caps.currentExtent;
        self.image_count = max_images;
        if (try result(fns.vkGetSwapchainImagesKHR(dev, self.swapchain, &self.image_count, &self.images)) == vk.VK_INCOMPLETE) return error.TooManySwapchainImages;
        for (self.images[0..self.image_count], self.views[0..self.image_count]) |image, *view| view.* = try imageView(dev, image, vk.VK_IMAGE_VIEW_TYPE_2D, self.format, all(vk.VK_IMAGE_ASPECT_COLOR_BIT));
        if (!std.meta.eql(extent, self.extent)) try self.createOffscreen();
        self.stale = false;
        return true;
    }

    fn createOffscreen(self: *Device) !void {
        self.offscreen = try self.createImage(.{ .width = self.extent.width, .height = self.extent.height, .format = self.colorFormat(), .usage = .{ .render_target = true, .copy_src = true } });
    }

    /// Suboptimal images still present correctly. MoltenVK reports every image whose size differs from the
    /// window's as suboptimal, as `resize` may ask for, so that alone is no reason to rebuild.
    fn suboptimal(self: *Device) void {
        var caps: vk.VkSurfaceCapabilitiesKHR = undefined;
        if (fns.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(self.physical, self.surface, &caps) != vk.VK_SUCCESS or
            !std.meta.eql(caps.currentExtent, self.surface_extent)) self.stale = true;
    }

    fn destroySwapchainImages(self: *Device) void {
        for (self.views[0..self.image_count]) |view| fns.vkDestroyImageView(self.device, view, null);
        self.image_count = 0;
        if (self.offscreen) |o| destroy(self.device, .{ .texture = o });
        self.offscreen = null;
    }
};

pub const Frame = struct {
    device: *Device,
    /// The swapchain image this frame presents; unused offscreen.
    index: u32,
    /// The image this frame draws to: the swapchain image, or `Device.offscreen`.
    image: vk.VkImage,
    view: vk.VkImageView,
    read: union(enum) { none, pixels, texture: Texture, buffer: struct { buffer: vk.VkBuffer, offset: u64, size: u64 } } = .none,

    pub fn beginComputePass(self: *Frame) ComputePass {
        return .{ .cmd = self.device.cmd };
    }

    pub fn beginRenderPass(self: *Frame, desc: gpu.RenderPassDesc) RenderPass {
        const d = self.device;
        const cmd = d.cmd;
        var extent = d.extent;
        var pass: RenderPass = .{ .cmd = cmd, .targets = undefined, .count = 0 };
        var color_attachment: vk.VkRenderingAttachmentInfo = undefined;
        if (desc.color) |target| {
            const c = target.clear;
            var clear: vk.VkClearColorValue = .{ .float32 = .{ @floatCast(c[0]), @floatCast(c[1]), @floatCast(c[2]), @floatCast(c[3]) } };
            var view = self.view;
            // The surface stays a colour target from `beginFrame` to `present`.
            pass.targets[0] = .{ .image = self.image, .range = all(vk.VK_IMAGE_ASPECT_COLOR_BIT), .resting = color_target, .use = color_target };
            if (target.texture) |t| {
                extent = .{ .width = @max(1, t.width >> @intCast(target.level)), .height = @max(1, t.height >> @intCast(target.level)) };
                view = t.attachments[target.level * t.layers + target.layer];
                if (t.format == .r32_uint) clear = .{ .uint32 = .{ @intFromFloat(c[0]), @intFromFloat(c[1]), @intFromFloat(c[2]), @intFromFloat(c[3]) } };
                const range: vk.VkImageSubresourceRange = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = target.level, .levelCount = 1, .baseArrayLayer = target.layer, .layerCount = 1 };
                pass.targets[0] = .{ .image = t.image, .range = range, .resting = resting(t), .use = color_target };
            }
            pass.count = 1;
            color_attachment = .{
                .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
                .imageView = view,
                .imageLayout = color_target.layout,
                .loadOp = loadOp(target.load),
                .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
                .clearValue = .{ .color = clear },
            };
        }
        if (desc.depth) |depth| {
            const t = depth.texture;
            if (desc.color == null) extent = .{ .width = t.width, .height = t.height };
            const range: vk.VkImageSubresourceRange = .{ .aspectMask = vk.VK_IMAGE_ASPECT_DEPTH_BIT, .levelCount = 1, .baseArrayLayer = depth.layer, .layerCount = 1 };
            pass.targets[pass.count] = .{ .image = t.image, .range = range, .resting = resting(t), .use = depth_target };
            pass.count += 1;
        }
        // Also orders this pass after earlier passes' writes to the same targets.
        for (pass.targets[0..pass.count]) |u| transition(cmd, u.image, u.range, u.resting, u.use);
        const depth_attachment: vk.VkRenderingAttachmentInfo = if (desc.depth) |depth| .{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageView = depth.texture.attachments[depth.layer],
            .imageLayout = depth_target.layout,
            .loadOp = loadOp(depth.load),
            .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
            .clearValue = .{ .depthStencil = .{ .depth = depth.clear, .stencil = 0 } },
        } else undefined;
        fns.vkCmdBeginRendering(cmd, &.{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_INFO,
            .renderArea = .{ .offset = .{ .x = 0, .y = 0 }, .extent = extent },
            .layerCount = 1,
            .colorAttachmentCount = @intFromBool(desc.color != null),
            .pColorAttachments = &color_attachment,
            .pDepthAttachment = if (desc.depth != null) &depth_attachment else null,
        });
        const w: f32 = @floatFromInt(extent.width);
        const h: f32 = @floatFromInt(extent.height);
        // Negative height flips Vulkan's downward clip-space Y to match Metal and WebGPU. It also
        // mirrors the framebuffer, so counter-clockwise in clip space stays counter-clockwise below.
        fns.vkCmdSetViewport(cmd, 0, 1, &.{ .x = 0, .y = h, .width = w, .height = -h, .minDepth = 0, .maxDepth = 1 });
        fns.vkCmdSetScissor(cmd, 0, 1, &.{ .offset = .{ .x = 0, .y = 0 }, .extent = extent });
        return pass;
    }

    pub fn readBuffer(self: *Frame, buffer: Buffer, offset: u64, size: u64) void {
        self.read = .{ .buffer = .{ .buffer = buffer.handle, .offset = offset, .size = size } };
    }

    pub fn readPixels(self: *Frame) void {
        self.read = .pixels;
    }

    pub fn readTexture(self: *Frame, texture: Texture) void {
        self.read = .{ .texture = texture };
    }

    pub fn present(self: *Frame) void {
        const d = self.device;
        const cmd = d.cmd;
        const color = all(vk.VK_IMAGE_ASPECT_COLOR_BIT);
        const w = d.extent.width;
        const h = d.extent.height;
        const len: u64 = switch (self.read) {
            .none => 0,
            .buffer => |r| r.size,
            .pixels => @as(u64, w) * h * 4,
            .texture => |t| @as(u64, t.width) * t.height * @as(u64, if (t.format == .rgba16_float) 8 else 4),
        };
        const staging: vk.VkBuffer = if (len == 0) null else d.grow(&d.staging, len) catch |err| blk: {
            std.log.err("vulkan: readback staging: {t}", .{err});
            break :blk null;
        };
        const read_image = staging != null and self.read == .pixels;
        if (staging != null) {
            switch (self.read) {
                .none => unreachable,
                .buffer => |r| fns.vkCmdCopyBuffer(cmd, r.buffer, staging, 1, &.{ .srcOffset = r.offset, .dstOffset = 0, .size = r.size }),
                .pixels => {
                    transition(cmd, self.image, color, color_target, copy_src);
                    copyImage(cmd, self.image, staging, w, h);
                },
                .texture => |t| {
                    const first: vk.VkImageSubresourceRange = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1 };
                    transition(cmd, t.image, first, resting(t), copy_src);
                    copyImage(cmd, t.image, staging, t.width, t.height);
                    transition(cmd, t.image, first, copy_src, resting(t));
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
        const presenting = d.surface != null;
        const swap_image = if (presenting) d.images[self.index] else null;
        if (!presenting) {
            // Nothing to present: the next frame's barrier takes the image from whatever layout it is in.
        } else if (d.offscreen != null) {
            if (!read_image)
                barrier(cmd, self.image, color, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_READ_BIT);
            // From the acquire semaphore's stage, which the blit's transfer stage follows.
            barrier(cmd, swap_image, color, vk.VK_IMAGE_LAYOUT_UNDEFINED, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_WRITE_BIT);
            const layers: vk.VkImageSubresourceLayers = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 };
            const s = d.swap_extent;
            fns.vkCmdBlitImage(cmd, self.image, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, swap_image, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &.{
                .srcSubresource = layers,
                .srcOffsets = .{ .{}, .{ .x = @intCast(w), .y = @intCast(h), .z = 1 } },
                .dstSubresource = layers,
                .dstOffsets = .{ .{}, .{ .x = @intCast(s.width), .y = @intCast(s.height), .z = 1 } },
            }, vk.VK_FILTER_LINEAR);
            barrier(cmd, swap_image, color, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_WRITE_BIT, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0);
        } else if (read_image)
            barrier(cmd, swap_image, color, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, 0, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0)
        else
            barrier(cmd, swap_image, color, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0);
        if (d.timestamps != null) fns.vkCmdWriteTimestamp(cmd, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, d.timestamps, 1);
        check(fns.vkEndCommandBuffer(cmd)) catch return;
        check(fns.vkResetFences(d.device, 1, &d.frame_done)) catch return;
        check(fns.vkQueueSubmit(d.queue, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .waitSemaphoreCount = @intFromBool(presenting),
            .pWaitSemaphores = &d.acquired,
            .pWaitDstStageMask = &@as(vk.VkPipelineStageFlags, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT),
            .commandBufferCount = 1,
            .pCommandBuffers = &cmd,
            .signalSemaphoreCount = @intFromBool(presenting),
            .pSignalSemaphores = &d.rendered[self.index],
        }, d.frame_done)) catch return;
        d.timed = d.timestamps != null;
        if (!presenting) return;
        const presented = fns.vkQueuePresentKHR(d.queue, &.{
            .sType = vk.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &d.rendered[self.index],
            .swapchainCount = 1,
            .pSwapchains = &d.swapchain,
            .pImageIndices = &self.index,
        });
        switch (presented) {
            vk.VK_ERROR_OUT_OF_DATE_KHR => d.stale = true,
            vk.VK_SUBOPTIMAL_KHR => d.suboptimal(),
            else => check(presented) catch {},
        }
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
    /// The colour target if any, then the depth target if any, to return to their resting layouts at `end`.
    targets: [2]Target,
    count: usize,

    const Target = struct { image: vk.VkImage, range: vk.VkImageSubresourceRange, resting: Use, use: Use };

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

    pub fn draw(self: *RenderPass, vertex_count: u32, instance_count: u32) void {
        fns.vkCmdDraw(self.cmd, vertex_count, instance_count, 0, 0);
    }

    pub fn drawIndexedIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        fns.vkCmdDrawIndexedIndirect(self.cmd, args.handle, offset, 1, 20);
    }

    pub fn end(self: *RenderPass) void {
        fns.vkCmdEndRendering(self.cmd);
        for (self.targets[0..self.count]) |t| if (t.resting.layout != t.use.layout) {
            // shortcut: later passes see the target from their fragment and compute shaders, not vertex shaders, since a
            // fragment-to-vertex barrier makes MoltenVK run passes one after the other (0.9 ms a frame at 1920x1080); add
            // the vertex stage when a vertex shader reads a render target, or when bindings say which stages read them.
            var to = t.resting;
            to.stages &= ~@as(vk.VkPipelineStageFlags, vk.VK_PIPELINE_STAGE_VERTEX_SHADER_BIT);
            transition(self.cmd, t.image, t.range, t.use, to);
        };
    }
};

const api_1_3: u32 = (1 << 22) | (3 << 12);
const depth_stages = vk.VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | vk.VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;
const shader_stages = vk.VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | vk.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | vk.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;

/// A layout, and the stages and accesses that use an image in it.
const Use = struct { layout: vk.VkImageLayout, stages: vk.VkPipelineStageFlags, access: vk.VkAccessFlags };
const color_target: Use = .{ .layout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, .stages = vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, .access = vk.VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT };
const depth_target: Use = .{ .layout = vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL, .stages = depth_stages, .access = vk.VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | vk.VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT };
const copy_src: Use = .{ .layout = vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, .stages = vk.VK_PIPELINE_STAGE_TRANSFER_BIT, .access = vk.VK_ACCESS_TRANSFER_READ_BIT };
const copy_dst: Use = .{ .layout = vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, .stages = vk.VK_PIPELINE_STAGE_TRANSFER_BIT, .access = vk.VK_ACCESS_TRANSFER_WRITE_BIT };

/// The layout a texture rests in between the passes and copies that use it otherwise, so layouts need no
/// tracking: sampled textures are in the layout their bind groups name, render targets in their attachment layout.
fn resting(t: Texture) Use {
    if (t.usage.sampled) return .{ .layout = vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, .stages = shader_stages, .access = vk.VK_ACCESS_SHADER_READ_BIT };
    if (t.usage.render_target) return if (t.format == .depth32_float) depth_target else color_target;
    return .{ .layout = vk.VK_IMAGE_LAYOUT_GENERAL, .stages = vk.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, .access = vk.VK_ACCESS_MEMORY_READ_BIT | vk.VK_ACCESS_MEMORY_WRITE_BIT };
}

/// Moves `range` of `image` from one use to the next, after every earlier command's `from` use of it.
fn transition(cmd: vk.VkCommandBuffer, image: vk.VkImage, range: vk.VkImageSubresourceRange, from: Use, to: Use) void {
    barrier(cmd, image, range, from.layout, to.layout, from.stages, from.access, to.stages, to.access);
}

/// Copies level 0 of layer 0 into `buffer`, rows tightly packed; the flipped viewport already put row 0 at the top.
fn copyImage(cmd: vk.VkCommandBuffer, image: vk.VkImage, buffer: vk.VkBuffer, width: u32, height: u32) void {
    fns.vkCmdCopyImageToBuffer(cmd, image, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer, 1, &.{
        .imageSubresource = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
        .imageExtent = .{ .width = width, .height = height, .depth = 1 },
    });
}

fn aspectOf(format: gpu.TextureFormat) vk.VkImageAspectFlags {
    return if (format == .depth32_float) vk.VK_IMAGE_ASPECT_DEPTH_BIT else vk.VK_IMAGE_ASPECT_COLOR_BIT;
}

fn loadOp(op: gpu.LoadOp) vk.VkAttachmentLoadOp {
    return switch (op) {
        .clear => vk.VK_ATTACHMENT_LOAD_OP_CLEAR,
        .load => vk.VK_ATTACHMENT_LOAD_OP_LOAD,
    };
}

fn vkFormat(format: gpu.TextureFormat) vk.VkFormat {
    return switch (format) {
        .bgra8_unorm => vk.VK_FORMAT_B8G8R8A8_UNORM,
        .rgba8_unorm => vk.VK_FORMAT_R8G8B8A8_UNORM,
        .rgba8_unorm_srgb => vk.VK_FORMAT_R8G8B8A8_SRGB,
        .rgba16_float => vk.VK_FORMAT_R16G16B16A16_SFLOAT,
        .r32_uint => vk.VK_FORMAT_R32_UINT,
        .r16_uint => vk.VK_FORMAT_R16_UINT,
        .depth32_float => vk.VK_FORMAT_D32_SFLOAT,
        .bc7_rgba_unorm => vk.VK_FORMAT_BC7_UNORM_BLOCK,
        .bc7_rgba_unorm_srgb => vk.VK_FORMAT_BC7_SRGB_BLOCK,
        .bc5_rg_unorm => vk.VK_FORMAT_BC5_UNORM_BLOCK,
    };
}

fn compareOp(c: gpu.CompareFunction) vk.VkCompareOp {
    return switch (c) {
        .greater => vk.VK_COMPARE_OP_GREATER,
        .greater_equal => vk.VK_COMPARE_OP_GREATER_OR_EQUAL,
        .less => vk.VK_COMPARE_OP_LESS,
        .less_equal => vk.VK_COMPARE_OP_LESS_OR_EQUAL,
        .always => vk.VK_COMPARE_OP_ALWAYS,
    };
}

fn descriptorType(kind: gpu.Binding) vk.VkDescriptorType {
    return switch (kind) {
        .uniform => vk.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER,
        .storage => vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
        .texture => vk.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
        .sampler => vk.VK_DESCRIPTOR_TYPE_SAMPLER,
    };
}

fn filter(mode: gpu.FilterMode) vk.VkFilter {
    return switch (mode) {
        .nearest => vk.VK_FILTER_NEAREST,
        .linear => vk.VK_FILTER_LINEAR,
    };
}

fn all(aspect: vk.VkImageAspectFlags) vk.VkImageSubresourceRange {
    return .{ .aspectMask = aspect, .levelCount = vk.VK_REMAINING_MIP_LEVELS, .layerCount = vk.VK_REMAINING_ARRAY_LAYERS };
}

fn imageView(device: vk.VkDevice, image: vk.VkImage, view_type: vk.VkImageViewType, format: vk.VkFormat, range: vk.VkImageSubresourceRange) !vk.VkImageView {
    var view: vk.VkImageView = null;
    try check(fns.vkCreateImageView(device, &.{
        .sType = vk.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
        .image = image,
        .viewType = view_type,
        .format = format,
        .subresourceRange = range,
    }, null, &view));
    return view;
}

fn barrier(
    cmd: vk.VkCommandBuffer,
    image: vk.VkImage,
    range: vk.VkImageSubresourceRange,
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
        .subresourceRange = range,
    });
}

fn destroy(dev: vk.VkDevice, obj: Owned) void {
    switch (obj) {
        .memory => |o| fns.vkFreeMemory(dev, o, null),
        .buffer => |o| fns.vkDestroyBuffer(dev, o, null),
        .texture => |o| {
            for (o.attachments) |v| fns.vkDestroyImageView(dev, v, null);
            gpa.free(o.attachments);
            fns.vkDestroyImageView(dev, o.view, null);
            fns.vkDestroyImage(dev, o.image, null);
            fns.vkFreeMemory(dev, o.memory, null);
        },
        .sampler => |o| fns.vkDestroySampler(dev, o, null),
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
