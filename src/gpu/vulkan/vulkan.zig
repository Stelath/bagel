//! Vulkan backend. The loader is opened by SDL at run time, so nothing links against it.

const std = @import("std");
const sdl = @import("sdl");
const vk = @import("vk");

// vkCreateShaderModule reads SPIR-V as u32 words.
const triangle_spv align(4) = @embedFile("shaders/triangle").*;

const max_images = 8;
const forever = std.math.maxInt(u64);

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
    vkCreateImageView: Pfn("vkCreateImageView"),
    vkDestroyImageView: Pfn("vkDestroyImageView"),
    vkCreateShaderModule: Pfn("vkCreateShaderModule"),
    vkDestroyShaderModule: Pfn("vkDestroyShaderModule"),
    vkCreatePipelineLayout: Pfn("vkCreatePipelineLayout"),
    vkDestroyPipelineLayout: Pfn("vkDestroyPipelineLayout"),
    vkCreateGraphicsPipelines: Pfn("vkCreateGraphicsPipelines"),
    vkDestroyPipeline: Pfn("vkDestroyPipeline"),
    vkCreateCommandPool: Pfn("vkCreateCommandPool"),
    vkDestroyCommandPool: Pfn("vkDestroyCommandPool"),
    vkAllocateCommandBuffers: Pfn("vkAllocateCommandBuffers"),
    vkCreateSemaphore: Pfn("vkCreateSemaphore"),
    vkDestroySemaphore: Pfn("vkDestroySemaphore"),
    vkCreateFence: Pfn("vkCreateFence"),
    vkDestroyFence: Pfn("vkDestroyFence"),
    vkWaitForFences: Pfn("vkWaitForFences"),
    vkResetFences: Pfn("vkResetFences"),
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
    vkCmdDraw: Pfn("vkCmdDraw"),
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

pub const Gpu = struct {
    instance: vk.VkInstance,
    surface: vk.VkSurfaceKHR,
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
    // shortcut: one frame in flight, add a second fence and command buffer when CPU time matters.
    frame_done: vk.VkFence,
    pool: vk.VkCommandPool,
    cmd: vk.VkCommandBuffer,
    layout: vk.VkPipelineLayout,
    pipeline: vk.VkPipeline,
    /// The centre pixel of each frame is copied here for `centerPixel`.
    readback: vk.VkBuffer,
    readback_memory: vk.VkDeviceMemory,
    readback_bytes: [*]const u8,
    drawn: bool = false,

    // No errdefer cleanup: a failed init ends the program.
    pub fn init(window: *sdl.SDL_Window) !Gpu {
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
        const physical, const family = pick: for (gpus[0..gpu_count]) |physical| {
            var families: [16]vk.VkQueueFamilyProperties = undefined;
            var family_count: u32 = families.len;
            fns.vkGetPhysicalDeviceQueueFamilyProperties(physical, &family_count, &families);
            for (families[0..family_count], 0..) |props, i| {
                var present: vk.VkBool32 = vk.VK_FALSE;
                try check(fns.vkGetPhysicalDeviceSurfaceSupportKHR(physical, @intCast(i), surface, &present));
                if (props.queueFlags & vk.VK_QUEUE_GRAPHICS_BIT != 0 and present == vk.VK_TRUE) break :pick .{ physical, @as(u32, @intCast(i)) };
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
                // Slang's SPIR-V for SV_VertexID declares the DrawParameters capability.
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

        // UNORM, not sRGB, so the read-back pixel matches the other backends.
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
            // TRANSFER_SRC so centerPixel can copy from it.
            .imageUsage = vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vk.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
            .imageSharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .preTransform = caps.currentTransform,
            // The lowest supported bit, which is OPAQUE whenever that is offered.
            .compositeAlpha = caps.supportedCompositeAlpha & (~caps.supportedCompositeAlpha +% 1),
            .presentMode = vk.VK_PRESENT_MODE_FIFO_KHR,
            .clipped = vk.VK_TRUE,
        }, null, &swapchain));

        var self: Gpu = .{
            .instance = instance,
            .surface = surface,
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
            .layout = null,
            .pipeline = null,
            .readback = null,
            .readback_memory = null,
            .readback_bytes = undefined,
        };
        if (try result(fns.vkGetSwapchainImagesKHR(device, swapchain, &self.image_count, &self.images)) == vk.VK_INCOMPLETE) return error.TooManySwapchainImages;
        const semaphore_info: vk.VkSemaphoreCreateInfo = .{ .sType = vk.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
        for (self.images[0..self.image_count], 0..) |image, i| {
            try check(fns.vkCreateImageView(device, &.{
                .sType = vk.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
                .image = image,
                .viewType = vk.VK_IMAGE_VIEW_TYPE_2D,
                .format = format,
                .subresourceRange = color_range,
            }, null, &self.views[i]));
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

        try check(fns.vkCreateBuffer(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
            .size = 4,
            .usage = vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT,
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
        }, null, &self.readback));
        var needs: vk.VkMemoryRequirements = undefined;
        fns.vkGetBufferMemoryRequirements(device, self.readback, &needs);
        var memory: vk.VkPhysicalDeviceMemoryProperties = undefined;
        fns.vkGetPhysicalDeviceMemoryProperties(physical, &memory);
        const host: u32 = vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        const memory_type = for (memory.memoryTypes[0..memory.memoryTypeCount], 0..) |t, i| {
            if (needs.memoryTypeBits & (@as(u32, 1) << @intCast(i)) != 0 and t.propertyFlags & host == host) break i;
        } else return error.NoHostVisibleMemory;
        try check(fns.vkAllocateMemory(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .allocationSize = needs.size,
            .memoryTypeIndex = @intCast(memory_type),
        }, null, &self.readback_memory));
        try check(fns.vkBindBufferMemory(device, self.readback, self.readback_memory, 0));
        var mapped: ?*anyopaque = null;
        try check(fns.vkMapMemory(device, self.readback_memory, 0, vk.VK_WHOLE_SIZE, 0, &mapped));
        self.readback_bytes = @ptrCast(mapped);

        try check(fns.vkCreatePipelineLayout(device, &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO }, null, &self.layout));
        const module = try shaderModule(device, &triangle_spv);
        defer fns.vkDestroyShaderModule(device, module, null);
        const stages = [_]vk.VkPipelineShaderStageCreateInfo{
            .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_VERTEX_BIT, .module = module, .pName = "vs_main" },
            .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_FRAGMENT_BIT, .module = module, .pName = "fs_main" },
        };
        const w: f32 = @floatFromInt(extent.width);
        const h: f32 = @floatFromInt(extent.height);
        try check(fns.vkCreateGraphicsPipelines(device, null, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &vk.VkPipelineRenderingCreateInfo{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                .colorAttachmentCount = 1,
                .pColorAttachmentFormats = &format,
            },
            .stageCount = stages.len,
            .pStages = &stages,
            .pVertexInputState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO },
            .pInputAssemblyState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST },
            .pViewportState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
                .viewportCount = 1,
                // Negative height flips Vulkan's downward clip-space Y to match Metal and WebGPU.
                .pViewports = &.{ .x = 0, .y = h, .width = w, .height = -h, .minDepth = 0, .maxDepth = 1 },
                .scissorCount = 1,
                .pScissors = &.{ .offset = .{ .x = 0, .y = 0 }, .extent = extent },
            },
            .pRasterizationState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
                .polygonMode = vk.VK_POLYGON_MODE_FILL,
                .cullMode = vk.VK_CULL_MODE_NONE,
                .lineWidth = 1,
            },
            .pMultisampleState = &.{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = vk.VK_SAMPLE_COUNT_1_BIT },
            .pColorBlendState = &.{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
                .attachmentCount = 1,
                .pAttachments = &.{ .colorWriteMask = vk.VK_COLOR_COMPONENT_R_BIT | vk.VK_COLOR_COMPONENT_G_BIT | vk.VK_COLOR_COMPONENT_B_BIT | vk.VK_COLOR_COMPONENT_A_BIT },
            },
            .layout = self.layout,
        }, null, &self.pipeline));
        return self;
    }

    pub fn draw(self: *Gpu) !void {
        const dev = self.device;
        try check(fns.vkWaitForFences(dev, 1, &self.frame_done, vk.VK_TRUE, forever));
        var index: u32 = 0;
        try check(fns.vkAcquireNextImageKHR(dev, self.swapchain, forever, self.acquired, null, &index));
        try check(fns.vkResetFences(dev, 1, &self.frame_done));
        const image = self.images[index];
        const cmd = self.cmd;

        try check(fns.vkBeginCommandBuffer(cmd, &.{ .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT }));
        barrier(cmd, image, vk.VK_IMAGE_LAYOUT_UNDEFINED, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);
        fns.vkCmdBeginRendering(cmd, &.{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_INFO,
            .renderArea = .{ .offset = .{ .x = 0, .y = 0 }, .extent = self.extent },
            .layerCount = 1,
            .colorAttachmentCount = 1,
            .pColorAttachments = &.{
                .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
                .imageView = self.views[index],
                .imageLayout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                .loadOp = vk.VK_ATTACHMENT_LOAD_OP_CLEAR,
                .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
                .clearValue = .{ .color = .{ .float32 = .{ 0.05, 0.05, 0.08, 1.0 } } },
            },
        });
        fns.vkCmdBindPipeline(cmd, vk.VK_PIPELINE_BIND_POINT_GRAPHICS, self.pipeline);
        fns.vkCmdDraw(cmd, 3, 1, 0, 0);
        fns.vkCmdEndRendering(cmd);

        barrier(cmd, image, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_READ_BIT);
        fns.vkCmdCopyImageToBuffer(cmd, image, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, self.readback, 1, &.{
            .imageSubresource = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
            .imageOffset = .{ .x = @intCast(self.extent.width / 2), .y = @intCast(self.extent.height / 2), .z = 0 },
            .imageExtent = .{ .width = 1, .height = 1, .depth = 1 },
        });
        // Makes the copied pixel visible to the host once the fence signals.
        fns.vkCmdPipelineBarrier(cmd, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_MEMORY_BARRIER,
            .srcAccessMask = vk.VK_ACCESS_TRANSFER_WRITE_BIT,
            .dstAccessMask = vk.VK_ACCESS_HOST_READ_BIT,
        }, 0, null, 0, null);
        barrier(cmd, image, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, 0, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0);
        try check(fns.vkEndCommandBuffer(cmd));

        try check(fns.vkQueueSubmit(self.queue, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &self.acquired,
            .pWaitDstStageMask = &@as(vk.VkPipelineStageFlags, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT),
            .commandBufferCount = 1,
            .pCommandBuffers = &cmd,
            .signalSemaphoreCount = 1,
            .pSignalSemaphores = &self.rendered[index],
        }, self.frame_done));
        self.drawn = true;
        try check(fns.vkQueuePresentKHR(self.queue, &.{
            .sType = vk.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &self.rendered[index],
            .swapchainCount = 1,
            .pSwapchains = &self.swapchain,
            .pImageIndices = &index,
        }));
    }

    pub fn centerPixel(self: *Gpu) ![4]u8 {
        if (!self.drawn) return error.NoFrameDrawn;
        try check(fns.vkWaitForFences(self.device, 1, &self.frame_done, vk.VK_TRUE, forever));
        const p = self.readback_bytes;
        return if (self.format == vk.VK_FORMAT_B8G8R8A8_UNORM) .{ p[2], p[1], p[0], p[3] } else p[0..4].*;
    }

    pub fn deinit(self: *Gpu) void {
        const dev = self.device;
        _ = fns.vkDeviceWaitIdle(dev);
        fns.vkDestroyPipeline(dev, self.pipeline, null);
        fns.vkDestroyPipelineLayout(dev, self.layout, null);
        fns.vkDestroyBuffer(dev, self.readback, null);
        fns.vkFreeMemory(dev, self.readback_memory, null);
        fns.vkDestroyCommandPool(dev, self.pool, null);
        fns.vkDestroyFence(dev, self.frame_done, null);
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
};

const api_1_3: u32 = (1 << 22) | (3 << 12);
const color_range: vk.VkImageSubresourceRange = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1 };

fn barrier(
    cmd: vk.VkCommandBuffer,
    image: vk.VkImage,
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
        .subresourceRange = color_range,
    });
}

fn shaderModule(device: vk.VkDevice, spv: []align(4) const u8) !vk.VkShaderModule {
    var module: vk.VkShaderModule = null;
    try check(fns.vkCreateShaderModule(device, &.{
        .sType = vk.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = spv.len,
        .pCode = @ptrCast(spv.ptr),
    }, null, &module));
    return module;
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
