//! Vulkan backend. Implements the interface in src/gpu.zig. The loader is opened by SDL at run
//! time, so nothing links against it.

const std = @import("std");
const sdl = @import("sdl");
const vk = @import("vk");
const gpu = @import("../../gpu.zig");

const steps = @import("../../steps.zig");

/// Adds the extensions `s` cannot do without to `names`, as `Step.extensions` has it: all of them or none.
fn grant(s: steps.Step, instance: vk.VkInstance, physical: vk.VkPhysicalDevice, available: []const vk.VkExtensionProperties, names: [][*:0]const u8, count: *u32) bool {
    const wanted = (s.extensions orelse return true)(@ptrCast(instance), @ptrCast(physical)) orelse return false;
    if (wanted.len > names.len - count.*) return false;
    for (wanted) |name| if (!has(available, name)) {
        std.log.info("{s}: the driver has no {s}", .{ s.name, name });
        return false;
    };
    for (wanted) |name| {
        for (names[0..count.*]) |other| {
            if (std.mem.orderZ(u8, name, other) == .eq) break;
        } else {
            names[count.*] = name;
            count.* += 1;
        }
    }
    return true;
}

const max_images = 8;
const max_bindings = 64;
const max_timed_passes = 128;
const slot_queries = 2 + max_timed_passes;
const max_frames = 2;
const frame_staging_size: u64 = 4 * 1024 * 1024;
const max_pending_copies = 64;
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
    vkGetPhysicalDeviceSurfacePresentModesKHR: Pfn("vkGetPhysicalDeviceSurfacePresentModesKHR"),
    vkGetPhysicalDeviceMemoryProperties: Pfn("vkGetPhysicalDeviceMemoryProperties"),
    vkGetPhysicalDeviceProperties: Pfn("vkGetPhysicalDeviceProperties"),
    vkGetPhysicalDeviceProperties2: Pfn("vkGetPhysicalDeviceProperties2"),
    vkGetPhysicalDeviceFeatures: Pfn("vkGetPhysicalDeviceFeatures"),
    vkGetPhysicalDeviceFeatures2: Pfn("vkGetPhysicalDeviceFeatures2"),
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
    vkCmdDrawMeshTasksIndirectEXT: ?Pfn("vkCmdDrawMeshTasksIndirectEXT") = null,
    vkGetBufferDeviceAddress: Pfn("vkGetBufferDeviceAddress"),
    vkCreateAccelerationStructureKHR: ?Pfn("vkCreateAccelerationStructureKHR") = null,
    vkDestroyAccelerationStructureKHR: ?Pfn("vkDestroyAccelerationStructureKHR") = null,
    vkGetAccelerationStructureBuildSizesKHR: ?Pfn("vkGetAccelerationStructureBuildSizesKHR") = null,
    vkGetAccelerationStructureDeviceAddressKHR: ?Pfn("vkGetAccelerationStructureDeviceAddressKHR") = null,
    vkCmdBuildAccelerationStructuresKHR: ?Pfn("vkCmdBuildAccelerationStructuresKHR") = null,
    vkCmdDispatch: Pfn("vkCmdDispatch"),
    vkCmdDispatchIndirect: Pfn("vkCmdDispatchIndirect"),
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
        if (gipa(instance, name)) |f| {
            @field(fns, name) = @ptrCast(f);
        } else if (instance == null and @typeInfo(@FieldType(Fns, name)) == .optional) {
            @field(fns, name) = null;
        }
    }
}

pub const Buffer = struct { handle: vk.VkBuffer };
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
    /// Drivers give a new texture the handles of one that is gone; this tells them apart where a group is kept by its texture.
    serial: u32,
};
pub const Sampler = vk.VkSampler;
pub const ShaderModule = vk.VkShaderModule;
pub const RenderPipeline = struct { compile: *Compile, layout: Layout };
pub const ComputePipeline = struct { compile: *Compile, layout: Layout };

/// A pipeline compiling on a thread of its own. Drivers take up to seconds over one and a game makes a hundred at its start,
/// so they compile side by side, as many at once as there are cores, and the first use of each waits for it.
const Compile = struct {
    thread: ?std.Thread = null,
    handle: vk.VkPipeline = null,
    failed: ?anyerror = null,

    /// `make` with `args` fills in the pipeline. What `args` point at must outlive the thread, as descriptions written in place do.
    fn start(device: *Device, comptime make: anytype, args: anytype) !*Compile {
        const self = try gpa.create(Compile);
        self.* = .{};
        try device.own(.{ .pipeline = self });
        self.thread = try std.Thread.spawn(.{}, run, .{ self, device.compiling, make, args });
        return self;
    }

    fn run(self: *Compile, slots: ?*sdl.SDL_Semaphore, comptime make: anytype, args: anytype) void {
        sdl.SDL_WaitSemaphore(slots);
        defer sdl.SDL_SignalSemaphore(slots);
        self.handle = @call(.auto, make, args) catch |err| {
            self.failed = err;
            return;
        };
    }

    fn done(self: *Compile) vk.VkPipeline {
        if (self.thread) |t| t.join();
        self.thread = null;
        if (self.failed) |err| std.debug.panic("the driver would not compile a pipeline: {t}", .{err});
        return self.handle;
    }
};
/// What rays meet: a structure for each mesh, and one over the instances of them that each frame builds afresh.
pub const RayScene = struct {
    meshes: []const vk.VkDeviceAddress,
    top: vk.VkAccelerationStructureKHR,
    scratch: vk.VkDeviceAddress,
    /// `RayRecord`s, one buffer a frame in flight.
    instances: [max_frames]Staging,
    capacity: u32,
    moving: []const Moving,

    const Moving = struct { mesh: RayTriangles, made: vk.VkAccelerationStructureKHR, scratch: vk.VkDeviceAddress };
};

const RayTriangles = struct {
    geometry: [2]vk.VkAccelerationStructureGeometryKHR,
    ranges: [2]vk.VkAccelerationStructureBuildRangeInfoKHR,
    count: u32 = 0,
    moves: bool,

    fn build(t: *const RayTriangles, from: vk.VkAccelerationStructureKHR) vk.VkAccelerationStructureBuildGeometryInfoKHR {
        var b = rayBuild(vk.VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR, t.geometry[0..t.count]);
        if (t.moves) b.flags |= vk.VK_BUILD_ACCELERATION_STRUCTURE_ALLOW_UPDATE_BIT_KHR;
        if (from != null) b.mode = vk.VK_BUILD_ACCELERATION_STRUCTURE_MODE_UPDATE_KHR;
        b.srcAccelerationStructure = from;
        return b;
    }
};

/// VkAccelerationStructureInstanceKHR, whose bit fields do not translate.
const RayRecord = extern struct { transform: [12]f32, id_mask: u32, flags: u32, mesh: vk.VkDeviceAddress };

/// `images`: whether it holds textures to write.
pub const BindGroup = struct { set: vk.VkDescriptorSet, layout: vk.VkPipelineLayout, images: bool };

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
    pipeline: *Compile,
    pool: vk.VkDescriptorPool,
    rays: vk.VkAccelerationStructureKHR,
};

const Staging = struct { buffer: vk.VkBuffer = null, memory: vk.VkDeviceMemory = null, mapped: [*]u8 = undefined, size: u64 = 0 };

const FrameSlot = struct {
    cmd: vk.VkCommandBuffer = null,
    frame_done: vk.VkFence = null,
    acquired: vk.VkSemaphore = null,
    /// For the image of `Frame.hold`'s made picture.
    acquired_made: vk.VkSemaphore = null,
    staging: Staging = .{},
    staging_head: u64 = 0,
    timed: bool = false,
    /// Passes of its frame begun while they were timed.
    timed_passes: u32 = 0,
    /// Buffers let go of while its frame was recorded, each after its memory: they go once that frame is done.
    retired: std.ArrayList(Owned) = .empty,
};

const PendingCopy = struct {
    dst: vk.VkBuffer,
    dst_offset: u64,
    src_offset: u64,
    len: u64,
};

pub const Device = struct {
    gipa: Pfn("vkGetInstanceProcAddr"),
    /// Which of `steps.all` have the extensions they asked for.
    granted: [steps.all.len]bool,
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
    /// `Frame.hold` was called: the swapchain is to have two images more, and has them if `pairs`.
    holds: bool = false,
    pairs: bool = false,
    /// The last frame's own picture, not yet shown, then this frame's made one and its own.
    held: ?struct { slot: usize, image: u32 } = null,
    coming: ?struct { slot: usize, made: u32, image: u32 } = null,
    image_count: u32 = 0,
    images: [max_images]vk.VkImage = undefined,
    views: [max_images]vk.VkImageView = undefined,
    /// One per image: the presentation engine may still wait on an image's semaphore. Made for every possible
    /// image so a rebuilt swapchain with more images needs no new ones.
    rendered: [max_images]vk.VkSemaphore = undefined,
    slots: [max_frames]FrameSlot = @splat(.{}),
    slot_index: usize = 0,
    slot_ready: bool = false,
    active_cmd: vk.VkCommandBuffer = null,
    copy_dirty: bool = false,
    pending_copies: [max_pending_copies]PendingCopy = undefined,
    pending_copy_count: usize = 0,
    pool: vk.VkCommandPool = null,
    /// For copies that run outside frames, such as `writeTexture`.
    upload_cmd: vk.VkCommandBuffer = null,
    /// 1 when the device cannot filter anisotropically.
    max_anisotropy: f32 = 1,
    /// Whether the device samples BC textures.
    bc: bool = false,
    /// Whether VK_EXT_mesh_shader is enabled on this device.
    mesh_shaders: bool = false,
    /// Whether rays can be traced from any shader: VK_KHR_ray_query and what it needs are on.
    rays: bool = false,
    ray_scratch_step: u32 = 1,
    textures_made: u32 = 0,
    /// Lets as many pipelines compile at once as there are cores.
    compiling: ?*sdl.SDL_Semaphore = null,
    owned: std.ArrayList(Owned) = .empty,
    /// Host-visible copy target for readbacks.
    staging: Staging = .{},
    /// Host-visible copy source for `writeTexture` and large one-shot uploads.
    upload: Staging = .{},
    read: enum { none, in_flight, ready } = .none,
    read_slot: usize = 0,
    read_len: usize = 0,
    /// Per frame slot its start, its end and the start of each timed pass; null when the queue cannot write timestamps.
    timestamps: vk.VkQueryPool = null,
    tick_ns: f64 = 0,
    tick_mask: u64 = 0,
    /// Whether passes are timed one by one, and a finished frame's not yet returned by `passTimes`.
    timing: bool = false,
    pass_times: [max_timed_passes]f64 = undefined,
    pass_times_len: ?usize = null,
    /// GPU seconds of a finished frame not yet returned by `gpuTime`.
    time: ?f64 = null,

    // No errdefer cleanup: a failed init ends the program.
    pub fn init(window: ?*sdl.SDL_Window) !Device {
        // A window's VULKAN flag already made SDL load the library.
        if (window == null and !sdl.SDL_Vulkan_LoadLibrary(null)) return fail("SDL_Vulkan_LoadLibrary");
        const gipa: Pfn("vkGetInstanceProcAddr") = @ptrCast(sdl.SDL_Vulkan_GetVkGetInstanceProcAddr() orelse return fail("SDL_Vulkan_GetVkGetInstanceProcAddr"));
        load(gipa, null);

        var ext_names: [48][*:0]const u8 = undefined;
        var ext_count: u32 = 0;
        if (window != null) {
            const sdl_exts = sdl.SDL_Vulkan_GetInstanceExtensions(&ext_count) orelse return fail("SDL_Vulkan_GetInstanceExtensions");
            for (sdl_exts[0..ext_count], 0..) |name, i| ext_names[i] = name;
        }
        // NVIDIA's driver lists 291 for one device in 2026; what does not fit would count as missing.
        var available: [1024]vk.VkExtensionProperties = undefined;
        var available_count: u32 = available.len;
        try check(fns.vkEnumerateInstanceExtensionProperties(null, &available_count, &available));
        // MoltenVK is only listed when the app opts in to portability drivers.
        var instance_flags: vk.VkInstanceCreateFlags = 0;
        if (has(available[0..available_count], vk.VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME)) {
            ext_names[ext_count] = vk.VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME;
            ext_count += 1;
            instance_flags |= vk.VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR;
        }

        var granted: [steps.all.len]bool = undefined;
        for (steps.all, &granted) |s, *g| g.* = grant(s, null, null, available[0..available_count], &ext_names, &ext_count);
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

        // Prefer discrete GPUs over integrated/virtual ones on multi-GPU systems.
        var gpus: [16]vk.VkPhysicalDevice = undefined;
        var gpu_count: u32 = gpus.len;
        try check(fns.vkEnumeratePhysicalDevices(instance, &gpu_count, &gpus));
        const queue_flags = vk.VK_QUEUE_GRAPHICS_BIT | vk.VK_QUEUE_COMPUTE_BIT;
        var best: ?struct { physical: vk.VkPhysicalDevice, family: u32, timestamp_bits: u32, score: u32 } = null;
        for (gpus[0..gpu_count]) |cand| {
            var families: [16]vk.VkQueueFamilyProperties = undefined;
            var family_count: u32 = families.len;
            fns.vkGetPhysicalDeviceQueueFamilyProperties(cand, &family_count, &families);
            for (families[0..family_count], 0..) |props, i| {
                var present: vk.VkBool32 = vk.VK_TRUE;
                if (surface != null) try check(fns.vkGetPhysicalDeviceSurfaceSupportKHR(cand, @intCast(i), surface, &present));
                if (props.queueFlags & queue_flags == queue_flags and present == vk.VK_TRUE) {
                    var dev_props: vk.VkPhysicalDeviceProperties = undefined;
                    fns.vkGetPhysicalDeviceProperties(cand, &dev_props);
                    const score: u32 = switch (dev_props.deviceType) {
                        vk.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => 1000,
                        vk.VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => 100,
                        vk.VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU => 10,
                        else => 1,
                    };
                    if (best == null or score > best.?.score)
                        best = .{ .physical = cand, .family = @intCast(i), .timestamp_bits = props.timestampValidBits, .score = score };
                    break;
                }
            }
        }
        const picked = best orelse return error.NoVulkanDevice;
        const physical, const family, const timestamp_bits = .{ picked.physical, picked.family, picked.timestamp_bits };

        var dev_exts: [64][*:0]const u8 = undefined;
        dev_exts[0] = vk.VK_KHR_SWAPCHAIN_EXTENSION_NAME;
        var dev_ext_count: u32 = @intFromBool(surface != null);
        available_count = available.len;
        try check(fns.vkEnumerateDeviceExtensionProperties(physical, null, &available_count, &available));
        // Required whenever the driver (MoltenVK) offers it; spelled out because vulkan.h files it under beta.
        if (has(available[0..available_count], "VK_KHR_portability_subset")) {
            dev_exts[dev_ext_count] = "VK_KHR_portability_subset";
            dev_ext_count += 1;
        }
        var mesh_features: vk.VkPhysicalDeviceMeshShaderFeaturesEXT = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MESH_SHADER_FEATURES_EXT,
        };
        var use_mesh_shaders = false;
        if (has(available[0..available_count], vk.VK_EXT_MESH_SHADER_EXTENSION_NAME)) {
            var feats2: vk.VkPhysicalDeviceFeatures2 = .{
                .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
                .pNext = &mesh_features,
            };
            fns.vkGetPhysicalDeviceFeatures2(physical, &feats2);
            if (mesh_features.meshShader == vk.VK_TRUE and fns.vkCmdDrawMeshTasksIndirectEXT != null) {
                dev_exts[dev_ext_count] = vk.VK_EXT_MESH_SHADER_EXTENSION_NAME;
                dev_ext_count += 1;
                use_mesh_shaders = true;
            }
        }
        const ray_extensions = [_][*:0]const u8{ vk.VK_KHR_ACCELERATION_STRUCTURE_EXTENSION_NAME, vk.VK_KHR_RAY_QUERY_EXTENSION_NAME, vk.VK_KHR_DEFERRED_HOST_OPERATIONS_EXTENSION_NAME };
        var query_feature: vk.VkPhysicalDeviceRayQueryFeaturesKHR = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_QUERY_FEATURES_KHR };
        var structure_feature: vk.VkPhysicalDeviceAccelerationStructureFeaturesKHR = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_FEATURES_KHR, .pNext = &query_feature };
        var use_rays = for (ray_extensions) |name| {
            if (!has(available[0..available_count], name)) break false;
        } else true;
        if (use_rays) {
            var feats2: vk.VkPhysicalDeviceFeatures2 = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, .pNext = &structure_feature };
            fns.vkGetPhysicalDeviceFeatures2(physical, &feats2);
            use_rays = structure_feature.accelerationStructure == vk.VK_TRUE and query_feature.rayQuery == vk.VK_TRUE;
        }
        if (use_rays) for (ray_extensions) |name| {
            dev_exts[dev_ext_count] = name;
            dev_ext_count += 1;
        };
        for (steps.all, &granted) |s, *g| g.* = g.* and grant(s, instance, physical, available[0..available_count], &dev_exts, &dev_ext_count);
        var offered12: vk.VkPhysicalDeviceVulkan12Features = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES };
        var offered: vk.VkPhysicalDeviceFeatures2 = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, .pNext = &offered12 };
        fns.vkGetPhysicalDeviceFeatures2(physical, &offered);
        const features = offered.features;
        var enable_mesh: vk.VkPhysicalDeviceMeshShaderFeaturesEXT = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MESH_SHADER_FEATURES_EXT,
            .meshShader = vk.VK_TRUE,
        };
        // Slang's SPIR-V for half and the 16-bit integers declares these.
        var vk12: vk.VkPhysicalDeviceVulkan12Features = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
            .pNext = if (use_mesh_shaders) &enable_mesh else null,
            .shaderFloat16 = offered12.shaderFloat16,
            .bufferDeviceAddress = @intFromBool(use_rays),
        };
        if (use_rays) {
            structure_feature = .{ .sType = structure_feature.sType, .pNext = &query_feature, .accelerationStructure = vk.VK_TRUE };
            query_feature.pNext = vk12.pNext;
            vk12.pNext = &structure_feature;
        }
        var vk11: vk.VkPhysicalDeviceVulkan11Features = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES,
            .pNext = &vk12,
            .shaderDrawParameters = vk.VK_TRUE,
        };
        var device: vk.VkDevice = null;
        try check(fns.vkCreateDevice(physical, &.{
            .sType = vk.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
            .pNext = &vk.VkPhysicalDeviceVulkan13Features{
                .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
                // Slang's SPIR-V for SV_InstanceID declares the DrawParameters capability.
                .pNext = &vk11,
                .dynamicRendering = vk.VK_TRUE,
            },
            .queueCreateInfoCount = 1,
            .pQueueCreateInfos = &.{ .sType = vk.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = family, .queueCount = 1, .pQueuePriorities = &@as(f32, 1) },
            .enabledExtensionCount = dev_ext_count,
            .ppEnabledExtensionNames = &dev_exts,
            .pEnabledFeatures = &.{ .samplerAnisotropy = features.samplerAnisotropy, .textureCompressionBC = features.textureCompressionBC, .independentBlend = features.independentBlend, .shaderInt16 = features.shaderInt16 },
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
            .gipa = gipa,
            .granted = granted,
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
        self.mesh_shaders = use_mesh_shaders;
        self.rays = use_rays;
        if (use_rays) {
            var limits: vk.VkPhysicalDeviceAccelerationStructurePropertiesKHR = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_PROPERTIES_KHR };
            var props2: vk.VkPhysicalDeviceProperties2 = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, .pNext = &limits };
            fns.vkGetPhysicalDeviceProperties2(physical, &props2);
            self.ray_scratch_step = limits.minAccelerationStructureScratchOffsetAlignment;
        }
        self.compiling = sdl.SDL_CreateSemaphore(@intCast(@max(1, sdl.SDL_GetNumLogicalCPUCores()))) orelse return fail("SDL_CreateSemaphore");
        if (timestamp_bits > 0) {
            self.tick_ns = props.limits.timestampPeriod;
            self.tick_mask = std.math.shr(u64, std.math.maxInt(u64), 64 - timestamp_bits);
            try check(fns.vkCreateQueryPool(device, &.{ .sType = vk.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, .queryType = vk.VK_QUERY_TYPE_TIMESTAMP, .queryCount = slot_queries * max_frames }, null, &self.timestamps));
        }
        const semaphore_info: vk.VkSemaphoreCreateInfo = .{ .sType = vk.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
        for (&self.rendered) |*sem| try check(fns.vkCreateSemaphore(device, &semaphore_info, null, sem));
        try check(fns.vkCreateCommandPool(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .flags = vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
            .queueFamilyIndex = family,
        }, null, &self.pool));
        var cmds: [max_frames + 1]vk.VkCommandBuffer = undefined;
        try check(fns.vkAllocateCommandBuffers(device, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = self.pool,
            .level = vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = cmds.len,
        }, &cmds));
        for (&self.slots, 0..) |*slot, i| {
            slot.cmd = cmds[i];
            try check(fns.vkCreateSemaphore(device, &semaphore_info, null, &slot.acquired));
            try check(fns.vkCreateSemaphore(device, &semaphore_info, null, &slot.acquired_made));
            try check(fns.vkCreateFence(device, &.{ .sType = vk.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = vk.VK_FENCE_CREATE_SIGNALED_BIT }, null, &slot.frame_done));
        }
        self.upload_cmd = cmds[max_frames];
        return self;
    }

    pub fn deinit(self: *Device) void {
        const dev = self.device;
        _ = fns.vkDeviceWaitIdle(dev);
        while (self.owned.pop()) |obj| destroy(dev, obj);
        self.owned.deinit(gpa);
        sdl.SDL_DestroySemaphore(self.compiling);
        for (&self.slots) |*slot| {
            while (slot.retired.pop()) |obj| destroy(dev, obj);
            slot.retired.deinit(gpa);
            fns.vkDestroyBuffer(dev, slot.staging.buffer, null);
            fns.vkFreeMemory(dev, slot.staging.memory, null);
            fns.vkDestroyFence(dev, slot.frame_done, null);
            fns.vkDestroySemaphore(dev, slot.acquired, null);
            fns.vkDestroySemaphore(dev, slot.acquired_made, null);
        }
        for ([_]Staging{ self.staging, self.upload }) |s| {
            fns.vkDestroyBuffer(dev, s.buffer, null);
            fns.vkFreeMemory(dev, s.memory, null);
        }
        fns.vkDestroyCommandPool(dev, self.pool, null);
        fns.vkDestroyQueryPool(dev, self.timestamps, null);
        for (self.rendered) |sem| fns.vkDestroySemaphore(dev, sem, null);
        self.destroySwapchainImages();
        // The swapchain and surface functions exist only with their extensions, so only with a surface.
        if (self.surface != null) fns.vkDestroySwapchainKHR(dev, self.swapchain, null);
        fns.vkDestroyDevice(dev, null);
        if (self.surface != null) fns.vkDestroySurfaceKHR(self.instance, self.surface, null);
        fns.vkDestroyInstance(self.instance, null);
        if (self.surface == null) sdl.SDL_Vulkan_UnloadLibrary();
    }

    pub const Raw = struct { instance: vk.VkInstance, physical: vk.VkPhysicalDevice, device: vk.VkDevice, queue: vk.VkQueue, vkGetInstanceProcAddr: Pfn("vkGetInstanceProcAddr") };

    pub fn raw(self: *const Device) Raw {
        return .{ .instance = self.instance, .physical = self.physical, .device = self.device, .queue = self.queue, .vkGetInstanceProcAddr = self.gipa };
    }

    pub fn wait(self: *Device) void {
        _ = fns.vkDeviceWaitIdle(self.device);
    }

    /// Whether the package `name` got the extensions it asked for.
    pub fn grants(self: *const Device, name: []const u8) bool {
        return for (steps.all, self.granted) |s, g| {
            if (std.mem.eql(u8, s.name, name)) break g;
        } else false;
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

    pub fn supportsMeshShaders(self: *const Device) bool {
        return self.mesh_shaders;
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
        if (u.rays and self.rays) usage |= vk.VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | vk.VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR;
        const b = try self.deviceBuffer(desc.size, usage);
        try self.own(.{ .memory = b.memory });
        try self.own(.{ .buffer = b.buffer });
        return .{ .handle = b.buffer };
    }

    pub fn supportsRays(self: *const Device) bool {
        return self.rays;
    }

    /// shortcut: the structures are left as large as they were built, about twice what they need; copy them compacted once
    /// scenes run a card out of memory.
    pub fn createRayScene(self: *Device, meshes: []const gpu.RayMesh, capacity: u32) !RayScene {
        if (!self.rays) return error.Unsupported;
        const Plan = struct { mesh: RayTriangles, offset: u64, size: u64, scratch: u64, again: u64 };
        const plans = try gpa.alloc(Plan, meshes.len);
        defer gpa.free(plans);
        var total: u64 = 0;
        var most: u64 = 0;
        var again: u64 = 0;
        for (meshes, plans) |m, *plan| {
            const t = &plan.mesh;
            t.* = .{ .geometry = undefined, .ranges = undefined, .moves = m.moves };
            var counts: [2]u32 = undefined;
            var first = m.first_index;
            for ([2]u32{ m.opaque_indices, m.masked_indices }, [2]vk.VkGeometryFlagsKHR{ vk.VK_GEOMETRY_OPAQUE_BIT_KHR, 0 }) |n, flags| {
                // An empty first part stays, so that the second is always geometry 1.
                t.geometry[t.count] = .{
                    .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR,
                    .geometryType = vk.VK_GEOMETRY_TYPE_TRIANGLES_KHR,
                    .flags = flags,
                    .geometry = .{ .triangles = .{
                        .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_TRIANGLES_DATA_KHR,
                        .vertexFormat = vk.VK_FORMAT_R32G32B32_SFLOAT,
                        .vertexData = .{ .deviceAddress = self.addressOf(m.vertices.handle) + @as(u64, m.first_vertex) * m.vertex_stride },
                        .vertexStride = m.vertex_stride,
                        .maxVertex = m.vertex_count - 1,
                        .indexType = vk.VK_INDEX_TYPE_UINT32,
                        .indexData = .{ .deviceAddress = self.addressOf(m.indices.handle) },
                    } },
                };
                t.ranges[t.count] = .{ .primitiveCount = n / 3, .primitiveOffset = first * 4 };
                counts[t.count] = n / 3;
                first += n;
                t.count += 1;
            }
            const sizes = self.raySizes(t.build(null), &counts);
            plan.offset = total;
            plan.size = sizes.accelerationStructureSize;
            plan.scratch = std.mem.alignForward(u64, sizes.buildScratchSize, self.ray_scratch_step);
            total += std.mem.alignForward(u64, plan.size, 256);
            most = @max(most, plan.scratch);
            plan.again = if (m.moves) std.mem.alignForward(u64, sizes.updateScratchSize, self.ray_scratch_step) else 0;
            again += plan.again;
        }
        const place = vk.VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_STORAGE_BIT_KHR | vk.VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT;
        const work = vk.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | vk.VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT;
        const store = try self.ownBuffer(@max(256, total), place);
        const scratch_size = @max(most, 32 << 20);
        const scratch = std.mem.alignForward(u64, self.addressOf(try self.ownBuffer(scratch_size + self.ray_scratch_step, work)), self.ray_scratch_step);

        const addresses = try gpa.alloc(vk.VkDeviceAddress, meshes.len);
        var moving: std.ArrayList(RayScene.Moving) = .empty;
        var next: u64 = if (again == 0) 0 else std.mem.alignForward(u64, self.addressOf(try self.ownBuffer(again + self.ray_scratch_step, work)), self.ray_scratch_step);
        // Within a frame the vertices may still be on their way in its commands, so the builds go after them.
        const cmd = self.active_cmd orelse try self.beginUpload();
        memoryBarrier(cmd, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_WRITE_BIT, ray_build, vk.VK_ACCESS_SHADER_READ_BIT);
        var used: u64 = 0;
        for (plans, addresses) |*plan, *at| {
            const made = try self.rayStructure(store, plan.offset, plan.size, vk.VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR);
            at.* = fns.vkGetAccelerationStructureDeviceAddressKHR.?(self.device, &.{ .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_DEVICE_ADDRESS_INFO_KHR, .accelerationStructure = made });
            if (used + plan.scratch > scratch_size) {
                memoryBarrier(cmd, ray_build, vk.VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR, ray_build, vk.VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR | vk.VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR);
                used = 0;
            }
            buildRays(cmd, plan.mesh.build(null), &plan.mesh.ranges, made, scratch + used);
            used += plan.scratch;
            if (!plan.mesh.moves) continue;
            try moving.append(gpa, .{ .mesh = plan.mesh, .made = made, .scratch = next });
            next += plan.again;
        }
        memoryBarrier(cmd, ray_build, vk.VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR, ray_build, vk.VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR);
        if (self.active_cmd == null) try self.endUpload();

        const top_sizes = self.raySizes(rayBuild(vk.VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR, &.{rayInstances(0)}), &.{capacity});
        const top_store = try self.ownBuffer(top_sizes.accelerationStructureSize, place);
        const top_scratch = try self.ownBuffer(top_sizes.buildScratchSize + self.ray_scratch_step, work);
        var scene: RayScene = .{
            .meshes = addresses,
            .top = try self.rayStructure(top_store, 0, top_sizes.accelerationStructureSize, vk.VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR),
            .scratch = std.mem.alignForward(u64, self.addressOf(top_scratch), self.ray_scratch_step),
            .instances = undefined,
            .capacity = capacity,
            .moving = try moving.toOwnedSlice(gpa),
        };
        for (&scene.instances) |*s| {
            s.* = try self.hostBuffer(@max(1, capacity) * @sizeOf(RayRecord), vk.VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR | vk.VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT);
            try self.own(.{ .memory = s.memory });
            try self.own(.{ .buffer = s.buffer });
        }
        return scene;
    }

    fn addressOf(self: *Device, buffer: vk.VkBuffer) vk.VkDeviceAddress {
        return fns.vkGetBufferDeviceAddress(self.device, &.{ .sType = vk.VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO, .buffer = buffer });
    }

    fn ownBuffer(self: *Device, len: u64, usage: vk.VkBufferUsageFlags) !vk.VkBuffer {
        const b = try self.deviceBuffer(len, usage);
        try self.own(.{ .memory = b.memory });
        try self.own(.{ .buffer = b.buffer });
        return b.buffer;
    }

    fn raySizes(self: *Device, build: vk.VkAccelerationStructureBuildGeometryInfoKHR, counts: []const u32) vk.VkAccelerationStructureBuildSizesInfoKHR {
        var sizes: vk.VkAccelerationStructureBuildSizesInfoKHR = .{ .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_SIZES_INFO_KHR };
        fns.vkGetAccelerationStructureBuildSizesKHR.?(self.device, vk.VK_ACCELERATION_STRUCTURE_BUILD_TYPE_DEVICE_KHR, &build, counts.ptr, &sizes);
        return sizes;
    }

    fn rayStructure(self: *Device, store: vk.VkBuffer, offset: u64, size_: u64, kind: vk.VkAccelerationStructureTypeKHR) !vk.VkAccelerationStructureKHR {
        var made: vk.VkAccelerationStructureKHR = null;
        try check(fns.vkCreateAccelerationStructureKHR.?(self.device, &.{ .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_CREATE_INFO_KHR, .buffer = store, .offset = offset, .size = size_, .type = kind }, null, &made));
        try self.own(.{ .rays = made });
        return made;
    }

    pub fn writeBuffer(self: *Device, buffer: Buffer, offset: u64, data: []const u8) void {
        if (data.len == 0) return;
        const len: u64 = data.len;
        if (self.active_cmd != null) {
            const slot = &self.slots[self.slot_index];
            const head = std.mem.alignForward(u64, slot.staging_head, 4);
            if (len <= frame_staging_size / 2 and self.ensureFrameStaging(slot, head + len)) {
                @memcpy(slot.staging.mapped[@intCast(head)..][0..data.len], data);
                slot.staging_head = head + len;
                fns.vkCmdCopyBuffer(self.active_cmd, slot.staging.buffer, buffer.handle, 1, &.{ .srcOffset = head, .dstOffset = offset, .size = len });
                self.copy_dirty = true;
                return;
            }
            self.uploadBufferSync(buffer.handle, offset, data);
            return;
        }
        if (len <= 512 * 1024 and self.pending_copy_count < max_pending_copies) {
            self.ensureSlotReady() catch {};
            const slot = &self.slots[self.slot_index];
            const head = std.mem.alignForward(u64, slot.staging_head, 4);
            if (self.ensureFrameStaging(slot, head + len)) {
                @memcpy(slot.staging.mapped[@intCast(head)..][0..data.len], data);
                slot.staging_head = head + len;
                self.pending_copies[self.pending_copy_count] = .{ .dst = buffer.handle, .dst_offset = offset, .src_offset = head, .len = len };
                self.pending_copy_count += 1;
                return;
            }
        }
        self.flushPendingSync();
        self.waitAll();
        self.uploadBufferSync(buffer.handle, offset, data);
    }

    pub fn createTexture(self: *Device, desc: gpu.TextureDesc) !Texture {
        if (desc.dimension == .@"2d" and desc.layers != 1 or desc.dimension == .@"3d" and desc.usage.render_target) return error.InvalidTexture;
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

    pub fn destroyBuffer(self: *Device, buffer: Buffer) void {
        // What was written to it may still wait to be copied, and an in-flight frame may still use it.
        self.flushPendingSync();
        self.waitAll();
        for (self.owned.items, 0..) |obj, i| if (obj == .buffer and obj.buffer == buffer.handle) {
            // `createBuffer` put its memory just before it.
            const gone = [2]Owned{ self.owned.orderedRemove(i - 1), self.owned.orderedRemove(i - 1) };
            // The frame being recorded begins with the copies of what was written before it, and this may be where they go.
            if (self.active_cmd != null) {
                self.slots[self.slot_index].retired.appendSlice(gpa, &gone) catch std.log.err("vulkan: out of memory, a buffer is never freed", .{});
                return;
            }
            destroy(self.device, gone[1]);
            destroy(self.device, gone[0]);
            return;
        };
    }

    pub fn destroyTexture(self: *Device, texture: Texture) void {
        // An in-flight frame may still use it.
        self.waitAll();
        for (self.owned.items, 0..) |obj, i| if (obj == .texture and obj.texture.image == texture.image) {
            destroy(self.device, self.owned.orderedRemove(i));
            return;
        };
    }

    pub fn mark(self: *Device) usize {
        return self.owned.items.len;
    }

    pub fn freeSince(self: *Device, place: usize) void {
        self.flushPendingSync();
        self.waitAll();
        while (self.owned.items.len > place) destroy(self.device, self.owned.pop().?);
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
    pub fn createShaderModule(self: *Device, embedded: []const u8) !ShaderModule {
        const code = try gpu.shaderCode(embedded);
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
        return .{ .compile = try .start(self, compileRender, .{ self.device, desc, layout.pipeline }), .layout = layout };
    }

    fn compileRender(device: vk.VkDevice, desc: gpu.RenderPipelineDesc, layout: vk.VkPipelineLayout) !vk.VkPipeline {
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
        var color_formats: [1 + gpu.max_also]vk.VkFormat = undefined;
        color_formats[0] = if (desc.color_format) |f| vkFormat(f) else vk.VK_FORMAT_UNDEFINED;
        for (desc.also, color_formats[1..][0..desc.also.len]) |f, *to| to.* = vkFormat(f);
        const color_count: u32 = @intCast(@intFromBool(desc.color_format != null) + desc.also.len);
        const dynamic = [_]vk.VkDynamicState{ vk.VK_DYNAMIC_STATE_VIEWPORT, vk.VK_DYNAMIC_STATE_SCISSOR };
        var pipeline: vk.VkPipeline = null;
        try check(fns.vkCreateGraphicsPipelines(device, null, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &vk.VkPipelineRenderingCreateInfo{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                .colorAttachmentCount = color_count,
                .pColorAttachmentFormats = &color_formats,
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
                .pAttachments = &([_]vk.VkPipelineColorBlendAttachmentState{.{
                    .colorWriteMask = vk.VK_COLOR_COMPONENT_R_BIT | vk.VK_COLOR_COMPONENT_G_BIT | vk.VK_COLOR_COMPONENT_B_BIT | vk.VK_COLOR_COMPONENT_A_BIT,
                    .blendEnable = @intFromBool(desc.blend != .none),
                    .srcColorBlendFactor = if (desc.blend == .add) vk.VK_BLEND_FACTOR_ONE else vk.VK_BLEND_FACTOR_SRC_ALPHA,
                    .dstColorBlendFactor = if (desc.blend == .add) vk.VK_BLEND_FACTOR_ONE else vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
                    .colorBlendOp = vk.VK_BLEND_OP_ADD,
                    .srcAlphaBlendFactor = vk.VK_BLEND_FACTOR_ZERO,
                    .dstAlphaBlendFactor = vk.VK_BLEND_FACTOR_ONE,
                    .alphaBlendOp = if (desc.blend == .add) vk.VK_BLEND_OP_MAX else vk.VK_BLEND_OP_ADD, // max reads no factors
                }} ++ @as([gpu.max_also]vk.VkPipelineColorBlendAttachmentState, @splat(.{ .colorWriteMask = vk.VK_COLOR_COMPONENT_R_BIT | vk.VK_COLOR_COMPONENT_G_BIT | vk.VK_COLOR_COMPONENT_B_BIT | vk.VK_COLOR_COMPONENT_A_BIT }))),
            },
            .layout = layout,
        }, null, &pipeline));
        return pipeline;
    }

    pub fn createMeshPipeline(self: *Device, desc: gpu.MeshPipelineDesc) !RenderPipeline {
        if (!self.mesh_shaders) return error.Unsupported;
        const layout = try self.createLayout(desc.bindings, vk.VK_SHADER_STAGE_MESH_BIT_EXT | vk.VK_SHADER_STAGE_FRAGMENT_BIT);
        return .{ .compile = try .start(self, compileMesh, .{ self.device, desc, layout.pipeline }), .layout = layout };
    }

    fn compileMesh(device: vk.VkDevice, desc: gpu.MeshPipelineDesc, layout: vk.VkPipelineLayout) !vk.VkPipeline {
        const stages = [_]vk.VkPipelineShaderStageCreateInfo{
            .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_MESH_BIT_EXT, .module = desc.module, .pName = desc.mesh_entry },
            .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_FRAGMENT_BIT, .module = desc.module, .pName = desc.fragment_entry },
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
        try check(fns.vkCreateGraphicsPipelines(device, null, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &vk.VkPipelineRenderingCreateInfo{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                .colorAttachmentCount = color_count,
                .pColorAttachmentFormats = &color_format,
                .depthAttachmentFormat = if (desc.depth) |d| vkFormat(d.format) else vk.VK_FORMAT_UNDEFINED,
            },
            .stageCount = stages.len,
            .pStages = &stages,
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
                    .blendEnable = @intFromBool(desc.blend != .none),
                    .srcColorBlendFactor = if (desc.blend == .add) vk.VK_BLEND_FACTOR_ONE else vk.VK_BLEND_FACTOR_SRC_ALPHA,
                    .dstColorBlendFactor = if (desc.blend == .add) vk.VK_BLEND_FACTOR_ONE else vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
                    .colorBlendOp = vk.VK_BLEND_OP_ADD,
                    .srcAlphaBlendFactor = vk.VK_BLEND_FACTOR_ZERO,
                    .dstAlphaBlendFactor = vk.VK_BLEND_FACTOR_ONE,
                    .alphaBlendOp = if (desc.blend == .add) vk.VK_BLEND_OP_MAX else vk.VK_BLEND_OP_ADD, // max reads no factors
                },
            },
            .layout = layout,
        }, null, &pipeline));
        return pipeline;
    }

    pub fn createComputePipeline(self: *Device, desc: gpu.ComputePipelineDesc) !ComputePipeline {
        const layout = try self.createLayout(desc.bindings, vk.VK_SHADER_STAGE_COMPUTE_BIT);
        return .{ .compile = try .start(self, compileCompute, .{ self.device, desc, layout.pipeline }), .layout = layout };
    }

    fn compileCompute(device: vk.VkDevice, desc: gpu.ComputePipelineDesc, layout: vk.VkPipelineLayout) !vk.VkPipeline {
        var pipeline: vk.VkPipeline = null;
        try check(fns.vkCreateComputePipelines(device, null, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
            .stage = .{ .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk.VK_SHADER_STAGE_COMPUTE_BIT, .module = desc.module, .pName = desc.entry },
            .layout = layout,
        }, null, &pipeline));
        return pipeline;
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
        var tops: [max_bindings]vk.VkWriteDescriptorSetAccelerationStructureKHR = undefined;
        for (resources, layout.bindings[0..layout.len], 0..) |resource, kind, i| {
            const wanted: std.meta.Tag(gpu.Resource) = switch (kind) {
                .uniform, .storage => .buffer,
                .texture, .image => .texture,
                .sampler => .sampler,
                .rays => .rays,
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
                    images[i] = .{ .imageView = t.view, .imageLayout = resting(t).layout };
                    writes[i].pImageInfo = &images[i];
                },
                .sampler => |x| {
                    images[i] = .{ .sampler = x };
                    writes[i].pImageInfo = &images[i];
                },
                .rays => {
                    tops[i] = .{ .sType = vk.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET_ACCELERATION_STRUCTURE_KHR, .accelerationStructureCount = 1, .pAccelerationStructures = &resources[i].rays.top };
                    writes[i].pNext = &tops[i];
                },
            }
        }
        fns.vkUpdateDescriptorSets(self.device, @intCast(resources.len), &writes, 0, null);
        return .{ .set = set, .layout = layout.pipeline, .images = std.mem.indexOfScalar(gpu.Binding, layout.bindings[0..layout.len], .image) != null };
    }

    pub fn beginFrame(self: *Device) !?Frame {
        const dev = self.device;
        try self.ensureSlotReady();
        const slot = &self.slots[self.slot_index];
        if (self.stale and !try self.buildSwapchain()) return null; // window minimised
        var index: u32 = 0;
        if (self.surface != null) {
            const acquired = fns.vkAcquireNextImageKHR(dev, self.swapchain, forever, slot.acquired, null, &index);
            if (acquired == vk.VK_ERROR_OUT_OF_DATE_KHR) {
                self.stale = true;
                return null;
            }
            if (acquired == vk.VK_SUBOPTIMAL_KHR) self.suboptimal();
            try check(acquired);
        }
        const cmd = slot.cmd;
        try check(fns.vkBeginCommandBuffer(cmd, &.{ .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT }));
        self.active_cmd = cmd;
        self.copy_dirty = false;
        if (self.pending_copy_count > 0) {
            for (self.pending_copies[0..self.pending_copy_count]) |c| {
                fns.vkCmdCopyBuffer(cmd, slot.staging.buffer, c.dst, 1, &.{ .srcOffset = c.src_offset, .dstOffset = c.dst_offset, .size = c.len });
            }
            self.pending_copy_count = 0;
            self.copy_dirty = true;
        }
        if (self.timestamps != null) {
            const q: u32 = @intCast(self.slot_index * slot_queries);
            fns.vkCmdResetQueryPool(cmd, self.timestamps, q, slot_queries);
            slot.timed_passes = 0;
            fns.vkCmdWriteTimestamp(cmd, vk.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, self.timestamps, q);
        }
        const image, const view = if (self.offscreen) |o| .{ o.image, o.view } else .{ self.images[index], self.views[index] };
        // Waits only on the acquire semaphore's stage, so compute passes before the render pass run freely.
        transition(cmd, image, all(vk.VK_IMAGE_ASPECT_COLOR_BIT), .{ .layout = vk.VK_IMAGE_LAYOUT_UNDEFINED, .stages = vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, .access = 0 }, color_target);
        return .{ .device = self, .slot = self.slot_index, .index = index, .image = image, .view = view };
    }

    pub fn readback(self: *Device) ?[]const u8 {
        if (self.read == .in_flight and fns.vkGetFenceStatus(self.device, self.slots[self.read_slot].frame_done) == vk.VK_SUCCESS) self.read = .ready;
        if (self.read != .ready) return null;
        self.read = .none;
        return self.staging.mapped[0..self.read_len];
    }

    pub fn gpuTime(self: *Device) ?f64 {
        const time = self.time;
        self.time = null;
        return time;
    }

    pub fn timePasses(self: *Device, on: bool) void {
        self.timing = on and self.timestamps != null;
    }

    /// How many frames before the last one begun `passTimes` tells of.
    pub const pass_lag = max_frames;

    pub fn passTimes(self: *Device) ?[]const f64 {
        const len = self.pass_times_len orelse return null;
        self.pass_times_len = null;
        return self.pass_times[0..len];
    }

    /// Marks when all before the pass about to begin is done, so what runs beside it counts for the earlier one.
    fn timePass(self: *Device, slot: usize) void {
        const s = &self.slots[slot];
        if (!self.timing or s.timed_passes == max_timed_passes) return;
        fns.vkCmdWriteTimestamp(s.cmd, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, self.timestamps, @intCast(slot * slot_queries + 2 + s.timed_passes));
        s.timed_passes += 1;
    }

    fn seconds(self: *const Device, from: u64, to: u64) f64 {
        return @as(f64, @floatFromInt((to -% from) & self.tick_mask)) * self.tick_ns / std.time.ns_per_s;
    }

    fn own(self: *Device, obj: Owned) !void {
        self.owned.append(gpa, obj) catch |err| {
            destroy(self.device, obj);
            return err;
        };
    }

    fn ensureSlotReady(self: *Device) !void {
        if (self.slot_ready) return;
        const dev = self.device;
        const slot = &self.slots[self.slot_index];
        try check(fns.vkWaitForFences(dev, 1, &slot.frame_done, vk.VK_TRUE, forever));
        if (self.read == .in_flight and self.read_slot == self.slot_index) self.read = .ready;
        if (slot.timed) {
            var ticks: [slot_queries]u64 = undefined;
            const passes = slot.timed_passes;
            if (fns.vkGetQueryPoolResults(dev, self.timestamps, @intCast(self.slot_index * slot_queries), 2 + passes, @sizeOf(@TypeOf(ticks)), &ticks, @sizeOf(u64), vk.VK_QUERY_RESULT_64_BIT) == vk.VK_SUCCESS) {
                self.time = self.seconds(ticks[0], ticks[1]);
                for (0..passes) |i| self.pass_times[i] = self.seconds(ticks[2 + i], if (i + 1 < passes) ticks[3 + i] else ticks[1]);
                if (passes > 0) self.pass_times_len = passes;
            }
            slot.timed = false;
        }
        while (slot.retired.pop()) |obj| destroy(dev, obj);
        slot.staging_head = 0;
        self.slot_ready = true;
    }

    fn waitAll(self: *Device) void {
        var fences: [max_frames]vk.VkFence = undefined;
        for (self.slots, &fences) |slot, *f| f.* = slot.frame_done;
        check(fns.vkWaitForFences(self.device, max_frames, &fences, vk.VK_TRUE, forever)) catch {};
    }

    fn ensureFrameStaging(self: *Device, slot: *FrameSlot, needed: u64) bool {
        if (needed <= slot.staging.size) return true;
        if (slot.staging.buffer != null) return false;
        const alloc_size = @max(frame_staging_size, needed);
        slot.staging = self.hostBuffer(alloc_size, vk.VK_BUFFER_USAGE_TRANSFER_SRC_BIT) catch return false;
        return true;
    }

    fn flushCopyBarrier(self: *Device) void {
        if (!self.copy_dirty or self.active_cmd == null) return;
        const base_stages: vk.VkPipelineStageFlags = vk.VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT | vk.VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | vk.VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | vk.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | vk.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | vk.VK_PIPELINE_STAGE_TRANSFER_BIT;
        const mesh_stage: vk.VkPipelineStageFlags = if (self.mesh_shaders) vk.VK_PIPELINE_STAGE_MESH_SHADER_BIT_EXT else 0;
        fns.vkCmdPipelineBarrier(
            self.active_cmd,
            vk.VK_PIPELINE_STAGE_TRANSFER_BIT,
            base_stages | mesh_stage,
            0,
            1,
            &.{
                .sType = vk.VK_STRUCTURE_TYPE_MEMORY_BARRIER,
                .srcAccessMask = vk.VK_ACCESS_TRANSFER_WRITE_BIT,
                .dstAccessMask = vk.VK_ACCESS_INDIRECT_COMMAND_READ_BIT | vk.VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | vk.VK_ACCESS_INDEX_READ_BIT | vk.VK_ACCESS_UNIFORM_READ_BIT | vk.VK_ACCESS_SHADER_READ_BIT | vk.VK_ACCESS_SHADER_WRITE_BIT | vk.VK_ACCESS_TRANSFER_READ_BIT,
            },
            0,
            null,
            0,
            null,
        );
        self.copy_dirty = false;
    }

    fn flushPendingSync(self: *Device) void {
        if (self.pending_copy_count == 0) return;
        self.waitAll();
        const slot = &self.slots[self.slot_index];
        const cmd = self.beginUpload() catch return;
        for (self.pending_copies[0..self.pending_copy_count]) |c| {
            fns.vkCmdCopyBuffer(cmd, slot.staging.buffer, c.dst, 1, &.{ .srcOffset = c.src_offset, .dstOffset = c.dst_offset, .size = c.len });
        }
        self.endUpload() catch {};
        self.pending_copy_count = 0;
        slot.staging_head = 0;
    }

    fn uploadBufferSync(self: *Device, buffer: vk.VkBuffer, offset: u64, data: []const u8) void {
        const staging = self.grow(&self.upload, data.len) catch |err| return std.log.err("vulkan: writeBuffer staging: {t}", .{err});
        @memcpy(self.upload.mapped[0..data.len], data);
        const cmd = self.beginUpload() catch return;
        fns.vkCmdCopyBuffer(cmd, staging, buffer, 1, &.{ .srcOffset = 0, .dstOffset = offset, .size = data.len });
        self.endUpload() catch {};
    }

    fn deviceBuffer(self: *Device, len: u64, usage: vk.VkBufferUsageFlags) !struct { buffer: vk.VkBuffer, memory: vk.VkDeviceMemory } {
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
        const memory = try self.allocate(needs, vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        errdefer fns.vkFreeMemory(dev, memory, null);
        try check(fns.vkBindBufferMemory(dev, buffer, memory, 0));
        return .{ .buffer = buffer, .memory = memory };
    }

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
        const visible = vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        // The processor reads memory it does not cache a hundred times slower.
        const memory = (if (usage & vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT != 0) self.allocate(needs, visible | vk.VK_MEMORY_PROPERTY_HOST_CACHED_BIT) catch null else null) orelse try self.allocate(needs, visible);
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
            .pNext = if (self.rays) &vk.VkMemoryAllocateFlagsInfo{ .sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, .flags = vk.VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT } else null,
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
        const volume = desc.dimension == .@"3d";
        var usage: vk.VkImageUsageFlags = 0;
        if (desc.usage.storage) usage |= vk.VK_IMAGE_USAGE_STORAGE_BIT;
        if (desc.usage.sampled) usage |= vk.VK_IMAGE_USAGE_SAMPLED_BIT;
        if (desc.usage.render_target) usage |= if (desc.format == .depth32_float) vk.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT else vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
        if (desc.usage.copy_dst) usage |= vk.VK_IMAGE_USAGE_TRANSFER_DST_BIT;
        if (desc.usage.copy_src) usage |= vk.VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
        var image: vk.VkImage = null;
        try check(fns.vkCreateImage(dev, &.{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = if (volume) vk.VK_IMAGE_TYPE_3D else vk.VK_IMAGE_TYPE_2D,
            .format = format,
            .extent = .{ .width = desc.width, .height = desc.height, .depth = if (volume) desc.layers else 1 },
            .mipLevels = desc.mip_levels,
            .arrayLayers = if (volume) 1 else desc.layers,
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
            .@"3d" => vk.VK_IMAGE_VIEW_TYPE_3D,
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
        self.textures_made +%= 1;
        return .{ .image = image, .view = view, .attachments = attachments, .memory = memory, .width = desc.width, .height = desc.height, .layers = desc.layers, .format = desc.format, .usage = desc.usage, .serial = self.textures_made };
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
        self.showHeld();
        // The last frame's present may still use the old images.
        try check(fns.vkDeviceWaitIdle(dev));
        self.destroySwapchainImages();
        var present_modes: [16]vk.VkPresentModeKHR = undefined;
        var mode_count: u32 = present_modes.len;
        var present_mode: vk.VkPresentModeKHR = vk.VK_PRESENT_MODE_FIFO_KHR;
        if (fns.vkGetPhysicalDeviceSurfacePresentModesKHR(self.physical, self.surface, &mode_count, &present_modes) == vk.VK_SUCCESS) {
            for (present_modes[0..mode_count]) |m| if (m == vk.VK_PRESENT_MODE_MAILBOX_KHR) {
                present_mode = vk.VK_PRESENT_MODE_MAILBOX_KHR;
                break;
            };
        }
        const more: u32 = if (self.holds) 2 else 0;
        const min_images: u32 = if (present_mode == vk.VK_PRESENT_MODE_MAILBOX_KHR)
            @min(@max(caps.minImageCount + 1, 3) + more, if (caps.maxImageCount > 0) caps.maxImageCount else 3 + more)
        else
            @min(caps.minImageCount + more, if (caps.maxImageCount > 0) caps.maxImageCount else max_images);
        const old = self.swapchain;
        try check(fns.vkCreateSwapchainKHR(dev, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = self.surface,
            .minImageCount = min_images,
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
            .presentMode = present_mode,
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
        // With fewer, waiting for a third image might never end.
        self.pairs = self.holds and self.image_count >= caps.minImageCount + 2;
        if (self.holds and !self.pairs) std.log.info("this window has too few images to show made pictures", .{});
        self.stale = false;
        return true;
    }

    fn createOffscreen(self: *Device) !void {
        self.offscreen = try self.createImage(.{ .width = self.extent.width, .height = self.extent.height, .format = self.colorFormat(), .usage = .{ .render_target = true, .copy_src = true } });
    }

    /// Whether the last frame's own picture is held and was still being drawn: returns when it is done.
    pub fn waitHeld(self: *Device) bool {
        const fence = &self.slots[(self.held orelse return false).slot].frame_done;
        if (fns.vkGetFenceStatus(self.device, fence.*) == vk.VK_SUCCESS) return false;
        check(fns.vkWaitForFences(self.device, 1, fence, vk.VK_TRUE, forever)) catch return false;
        return true;
    }

    /// Shows the last frame's own picture, if it is still held.
    pub fn showHeld(self: *Device) void {
        const h = self.held orelse return;
        self.held = null;
        self.show(h.image);
    }

    /// After `Frame.hold` and `showHeld`: shows this frame's made picture as soon as it is done and holds its own.
    pub fn showMade(self: *Device) void {
        const c = self.coming orelse return;
        self.coming = null;
        self.show(c.made);
        self.held = .{ .slot = c.slot, .image = c.image };
    }

    fn show(self: *Device, image: u32) void {
        const presented = fns.vkQueuePresentKHR(self.queue, &.{
            .sType = vk.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &self.rendered[image],
            .swapchainCount = 1,
            .pSwapchains = &self.swapchain,
            .pImageIndices = &image,
        });
        switch (presented) {
            vk.VK_ERROR_OUT_OF_DATE_KHR => self.stale = true,
            vk.VK_SUBOPTIMAL_KHR => self.suboptimal(),
            else => check(presented) catch {},
        }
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
    slot: usize,
    /// The swapchain image this frame presents; unused offscreen.
    index: u32,
    /// The image this frame draws to: the swapchain image, or `Device.offscreen`.
    image: vk.VkImage,
    view: vk.VkImageView,
    read: union(enum) { none, pixels, texture: Texture, buffer: struct { buffer: vk.VkBuffer, offset: u64, size: u64 } } = .none,

    pub fn beginRaw(self: *Frame) RawPass {
        self.device.flushCopyBarrier();
        self.device.timePass(self.slot);
        const commands = self.device.slots[self.slot].cmd;
        // What was drawn before may still read what the package is to write.
        memoryBarrier(commands, vk.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vk.VK_ACCESS_MEMORY_WRITE_BIT, vk.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vk.VK_ACCESS_MEMORY_READ_BIT | vk.VK_ACCESS_MEMORY_WRITE_BIT);
        return .{ .commands = commands };
    }

    pub fn buildRayScene(self: *Frame, scene: RayScene, instances: []const gpu.RayInstance) void {
        self.device.flushCopyBarrier();
        const cmd = self.device.slots[self.slot].cmd;
        const from = scene.instances[self.slot];
        const n = @min(instances.len, scene.capacity);
        const records: [*]RayRecord = @ptrCast(@alignCast(from.mapped));
        for (instances[0..n], records) |i, *r| r.* = .{
            .transform = i.transform,
            .id_mask = i.id | @as(u32, i.mask) << 24,
            .flags = @as(u32, if (i.one_sided) 0 else vk.VK_GEOMETRY_INSTANCE_TRIANGLE_FACING_CULL_DISABLE_BIT_KHR) << 24,
            .mesh = scene.meshes[i.mesh],
        };
        // The frame before may still be tracing through it.
        memoryBarrier(cmd, vk.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vk.VK_ACCESS_MEMORY_WRITE_BIT, ray_build, vk.VK_ACCESS_SHADER_READ_BIT | vk.VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR | vk.VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR);
        if (scene.moving.len > 0) {
            for (scene.moving) |*m| buildRays(cmd, m.mesh.build(m.made), &m.mesh.ranges, m.made, m.scratch);
            memoryBarrier(cmd, ray_build, vk.VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR, ray_build, vk.VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR);
        }
        buildRays(cmd, rayBuild(vk.VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR, &.{rayInstances(self.device.addressOf(from.buffer))}), &.{.{ .primitiveCount = @intCast(n) }}, scene.top, scene.scratch);
        memoryBarrier(cmd, ray_build, vk.VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR, vk.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vk.VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR);
    }

    pub fn beginComputePass(self: *Frame) ComputePass {
        self.device.flushCopyBarrier();
        self.device.timePass(self.slot);
        return .{ .cmd = self.device.slots[self.slot].cmd, .mesh_shaders = self.device.mesh_shaders };
    }

    pub fn beginRenderPass(self: *Frame, desc: gpu.RenderPassDesc) RenderPass {
        const d = self.device;
        d.flushCopyBarrier();
        d.timePass(self.slot);
        const cmd = d.slots[self.slot].cmd;
        var extent = d.extent;
        var pass: RenderPass = .{ .cmd = cmd, .targets = undefined, .count = 0 };
        var color_attachments: [1 + gpu.max_also]vk.VkRenderingAttachmentInfo = undefined;
        for (0..if (desc.color == null) 0 else 1 + desc.also.len) |k| {
            const target = if (k == 0) desc.color.? else desc.also[k - 1];
            const c = target.clear;
            var clear: vk.VkClearColorValue = .{ .float32 = .{ @floatCast(c[0]), @floatCast(c[1]), @floatCast(c[2]), @floatCast(c[3]) } };
            var view = self.view;
            // The surface stays a colour target from `beginFrame` to `present`.
            pass.targets[k] = .{ .image = self.image, .range = all(vk.VK_IMAGE_ASPECT_COLOR_BIT), .resting = color_target, .use = color_target };
            if (target.texture) |t| {
                extent = .{ .width = @max(1, t.width >> @intCast(target.level)), .height = @max(1, t.height >> @intCast(target.level)) };
                view = t.attachments[target.level * t.layers + target.layer];
                if (t.format == .r32_uint) clear = .{ .uint32 = .{ @intFromFloat(c[0]), @intFromFloat(c[1]), @intFromFloat(c[2]), @intFromFloat(c[3]) } };
                const range: vk.VkImageSubresourceRange = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = target.level, .levelCount = 1, .baseArrayLayer = target.layer, .layerCount = 1 };
                pass.targets[k] = .{ .image = t.image, .range = range, .resting = resting(t), .use = color_target };
            }
            pass.count = k + 1;
            color_attachments[k] = .{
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
            .colorAttachmentCount = @intCast(pass.count - @intFromBool(desc.depth != null)),
            .pColorAttachments = &color_attachments,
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
        _ = self.finish(null) catch return;
        if (d.surface == null) return;
        d.showHeld();
        d.show(self.index);
    }

    /// Instead of `present`, for a frame with a picture `made` to be shown before its own: draws both and shows neither, which
    /// `Device.showHeld` and `Device.showMade` are for. False where that cannot be, and the frame is presented alone.
    pub fn hold(self: *Frame, made: Texture) bool {
        const d = self.device;
        if (d.surface != null and !d.holds) {
            d.holds = true;
            d.stale = true;
        }
        if (!d.pairs) {
            self.present();
            return false;
        }
        const image = (self.finish(made) catch return false) orelse {
            d.showHeld();
            d.show(self.index);
            return false;
        };
        d.coming = .{ .slot = self.slot, .made = image, .image = self.index };
        return true;
    }

    /// Submits the frame, and with `made` puts that on a second image, which is returned if there was one.
    fn finish(self: *Frame, made: ?Texture) !?u32 {
        const d = self.device;
        const slot = &d.slots[self.slot];
        const cmd = slot.cmd;
        d.flushCopyBarrier();
        const color = all(vk.VK_IMAGE_ASPECT_COLOR_BIT);
        const w = d.extent.width;
        const h = d.extent.height;
        const len: u64 = switch (self.read) {
            .none => 0,
            .buffer => |r| r.size,
            .pixels => @as(u64, w) * h * 4,
            .texture => |t| @as(u64, t.width) * t.height * @as(u64, if (t.format == .rgba16_float) 8 else 4),
        };
        if (len > 0 and d.read == .in_flight)
            check(fns.vkWaitForFences(d.device, 1, &d.slots[d.read_slot].frame_done, vk.VK_TRUE, forever)) catch {};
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
            d.read_slot = self.slot;
        }
        const presenting = d.surface != null;
        const swap_image = if (presenting) d.images[self.index] else null;
        if (!presenting) {
            // Nothing to present: the next frame's barrier takes the image from whatever layout it is in.
        } else if (d.offscreen != null) {
            if (!read_image)
                barrier(cmd, self.image, color, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_READ_BIT);
            scaleInto(cmd, self.image, w, h, swap_image, d.swap_extent);
        } else if (read_image)
            barrier(cmd, swap_image, color, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, 0, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0)
        else
            barrier(cmd, swap_image, color, vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0);
        var second: ?u32 = null;
        if (made) |t| if (presenting) {
            var index: u32 = 0;
            const acquired = fns.vkAcquireNextImageKHR(d.device, d.swapchain, forever, slot.acquired_made, null, &index);
            if (acquired == vk.VK_SUCCESS or acquired == vk.VK_SUBOPTIMAL_KHR) {
                second = index;
                transition(cmd, t.image, color, resting(t), copy_src);
                scaleInto(cmd, t.image, t.width, t.height, d.images[index], d.swap_extent);
                transition(cmd, t.image, color, copy_src, resting(t));
            } else d.stale = true;
        };
        if (d.timestamps != null) fns.vkCmdWriteTimestamp(cmd, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, d.timestamps, @intCast(self.slot * slot_queries + 1));
        d.active_cmd = null;
        d.slot_ready = false;
        try check(fns.vkEndCommandBuffer(cmd));
        try check(fns.vkResetFences(d.device, 1, &slot.frame_done));
        const pictures: u32 = if (!presenting) 0 else if (second != null) 2 else 1;
        try check(fns.vkQueueSubmit(d.queue, 1, &.{
            .sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .waitSemaphoreCount = pictures,
            .pWaitSemaphores = &[_]vk.VkSemaphore{ slot.acquired, slot.acquired_made },
            .pWaitDstStageMask = &@as([2]vk.VkPipelineStageFlags, @splat(vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT)),
            .commandBufferCount = 1,
            .pCommandBuffers = &cmd,
            .signalSemaphoreCount = pictures,
            .pSignalSemaphores = &[_]vk.VkSemaphore{ d.rendered[self.index], d.rendered[second orelse 0] },
        }, slot.frame_done));
        slot.timed = d.timestamps != null;
        d.slot_index = (self.slot + 1) % max_frames;
        return second;
    }
};

/// `from`, which is ready to be copied from, over the whole of a swapchain image, which is then ready to be shown.
fn scaleInto(cmd: vk.VkCommandBuffer, from: vk.VkImage, w: u32, h: u32, to: vk.VkImage, size: vk.VkExtent2D) void {
    const color = all(vk.VK_IMAGE_ASPECT_COLOR_BIT);
    // From the acquire semaphore's stage, which the blit's transfer stage follows.
    barrier(cmd, to, color, vk.VK_IMAGE_LAYOUT_UNDEFINED, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_WRITE_BIT);
    const layers: vk.VkImageSubresourceLayers = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 };
    fns.vkCmdBlitImage(cmd, from, vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, to, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &.{
        .srcSubresource = layers,
        .srcOffsets = .{ .{}, .{ .x = @intCast(w), .y = @intCast(h), .z = 1 } },
        .dstSubresource = layers,
        .dstOffsets = .{ .{}, .{ .x = @intCast(size.width), .y = @intCast(size.height), .z = 1 } },
    }, vk.VK_FILTER_LINEAR);
    barrier(cmd, to, color, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, vk.VK_PIPELINE_STAGE_TRANSFER_BIT, vk.VK_ACCESS_TRANSFER_WRITE_BIT, vk.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0);
}

pub const RawPass = struct {
    commands: vk.VkCommandBuffer,

    pub fn end(self: *RawPass) void {
        memoryBarrier(self.commands, vk.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vk.VK_ACCESS_MEMORY_WRITE_BIT, vk.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vk.VK_ACCESS_MEMORY_READ_BIT | vk.VK_ACCESS_MEMORY_WRITE_BIT);
    }
};

pub const ComputePass = struct {
    cmd: vk.VkCommandBuffer,
    mesh_shaders: bool = false,

    pub fn setPipeline(self: *ComputePass, pipeline: ComputePipeline) void {
        fns.vkCmdBindPipeline(self.cmd, vk.VK_PIPELINE_BIND_POINT_COMPUTE, pipeline.compile.done());
    }

    pub fn setBindGroup(self: *ComputePass, group: BindGroup) void {
        // What was drawn before may still read them.
        if (group.images) memoryBarrier(self.cmd, vk.VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | vk.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, 0, vk.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0);
        fns.vkCmdBindDescriptorSets(self.cmd, vk.VK_PIPELINE_BIND_POINT_COMPUTE, group.layout, 0, 1, &group.set, 0, null);
    }

    pub fn dispatch(self: *ComputePass, groups: u32) void {
        fns.vkCmdDispatch(self.cmd, groups, 1, 1);
    }

    pub fn dispatchIndirect(self: *ComputePass, args: Buffer, offset: u64) void {
        fns.vkCmdDispatchIndirect(self.cmd, args.handle, offset);
    }

    /// Makes the pass's writes visible to downstream indirect draws, shaders, compute and transfers.
    pub fn end(self: *ComputePass) void {
        const base_stages: vk.VkPipelineStageFlags = vk.VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT | vk.VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | vk.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | vk.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | vk.VK_PIPELINE_STAGE_TRANSFER_BIT;
        const mesh_stage: vk.VkPipelineStageFlags = if (self.mesh_shaders) vk.VK_PIPELINE_STAGE_MESH_SHADER_BIT_EXT else 0;
        fns.vkCmdPipelineBarrier(
            self.cmd,
            vk.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
            base_stages | mesh_stage,
            0,
            1,
            &.{
                .sType = vk.VK_STRUCTURE_TYPE_MEMORY_BARRIER,
                .srcAccessMask = vk.VK_ACCESS_SHADER_WRITE_BIT,
                .dstAccessMask = vk.VK_ACCESS_INDIRECT_COMMAND_READ_BIT | vk.VK_ACCESS_SHADER_READ_BIT | vk.VK_ACCESS_SHADER_WRITE_BIT | vk.VK_ACCESS_TRANSFER_READ_BIT,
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
    /// The colour targets if any, then the depth target if any, to return to their resting layouts at `end`.
    targets: [2 + gpu.max_also]Target,
    count: usize,

    const Target = struct { image: vk.VkImage, range: vk.VkImageSubresourceRange, resting: Use, use: Use };

    pub fn setPipeline(self: *RenderPass, pipeline: RenderPipeline) void {
        fns.vkCmdBindPipeline(self.cmd, vk.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline.compile.done());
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

    pub fn drawMeshTasksIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        fns.vkCmdDrawMeshTasksIndirectEXT.?(self.cmd, args.handle, offset, 1, 12);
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
/// tracking: textures that compute writes stay in the one layout for it, sampled ones are in theirs, render targets in their
/// attachment layout.
fn resting(t: Texture) Use {
    if (t.usage.storage) return .{ .layout = vk.VK_IMAGE_LAYOUT_GENERAL, .stages = shader_stages, .access = vk.VK_ACCESS_SHADER_READ_BIT | vk.VK_ACCESS_SHADER_WRITE_BIT };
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
        .rg16_float => vk.VK_FORMAT_R16G16_SFLOAT,
        .r32_float => vk.VK_FORMAT_R32_SFLOAT,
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

const ray_build = vk.VK_PIPELINE_STAGE_ACCELERATION_STRUCTURE_BUILD_BIT_KHR;

fn memoryBarrier(cmd: vk.VkCommandBuffer, src_stage: vk.VkPipelineStageFlags, src_access: vk.VkAccessFlags, dst_stage: vk.VkPipelineStageFlags, dst_access: vk.VkAccessFlags) void {
    fns.vkCmdPipelineBarrier(cmd, src_stage, dst_stage, 0, 1, &.{ .sType = vk.VK_STRUCTURE_TYPE_MEMORY_BARRIER, .srcAccessMask = src_access, .dstAccessMask = dst_access }, 0, null, 0, null);
}

fn rayInstances(at: vk.VkDeviceAddress) vk.VkAccelerationStructureGeometryKHR {
    return .{
        .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR,
        .geometryType = vk.VK_GEOMETRY_TYPE_INSTANCES_KHR,
        .geometry = .{ .instances = .{ .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_INSTANCES_DATA_KHR, .data = .{ .deviceAddress = at } } },
    };
}

fn rayBuild(kind: vk.VkAccelerationStructureTypeKHR, geometry: []const vk.VkAccelerationStructureGeometryKHR) vk.VkAccelerationStructureBuildGeometryInfoKHR {
    return .{
        .sType = vk.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR,
        .type = kind,
        .flags = vk.VK_BUILD_ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT_KHR,
        .mode = vk.VK_BUILD_ACCELERATION_STRUCTURE_MODE_BUILD_KHR,
        .geometryCount = @intCast(geometry.len),
        .pGeometries = geometry.ptr,
    };
}

fn buildRays(cmd: vk.VkCommandBuffer, how: vk.VkAccelerationStructureBuildGeometryInfoKHR, ranges: [*]const vk.VkAccelerationStructureBuildRangeInfoKHR, into: vk.VkAccelerationStructureKHR, scratch: vk.VkDeviceAddress) void {
    var build = how;
    build.dstAccelerationStructure = into;
    build.scratchData = .{ .deviceAddress = scratch };
    fns.vkCmdBuildAccelerationStructuresKHR.?(cmd, 1, &build, &@as([*c]const vk.VkAccelerationStructureBuildRangeInfoKHR, ranges));
}

fn descriptorType(kind: gpu.Binding) vk.VkDescriptorType {
    return switch (kind) {
        .uniform => vk.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER,
        .storage => vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
        .texture => vk.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
        .sampler => vk.VK_DESCRIPTOR_TYPE_SAMPLER,
        .rays => vk.VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR,
        .image => vk.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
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
        .pipeline => |o| {
            if (o.thread) |t| t.join();
            fns.vkDestroyPipeline(dev, o.handle, null);
            gpa.destroy(o);
        },
        .pool => |o| fns.vkDestroyDescriptorPool(dev, o, null),
        .rays => |o| fns.vkDestroyAccelerationStructureKHR.?(dev, o, null),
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
