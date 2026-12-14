//! WebGPU backend for the browser build. Every call goes through the thin
//! JavaScript bridge in `web/bagel.js`, which keeps the WebGPU objects in a
//! handle table; all decisions are made here.

const Handle = u32;

const wgpu = struct {
    extern "webgpu" fn device() Handle;
    extern "webgpu" fn configureCanvas(device: Handle, format: [*]const u8, format_len: usize) Handle;
    extern "webgpu" fn createShaderModule(device: Handle, code: [*]const u8, code_len: usize) Handle;
    extern "webgpu" fn createRenderPipeline(
        device: Handle,
        module: Handle,
        vertex_entry: [*]const u8,
        vertex_entry_len: usize,
        fragment_entry: [*]const u8,
        fragment_entry_len: usize,
        format: [*]const u8,
        format_len: usize,
    ) Handle;
    extern "webgpu" fn currentTextureView(context: Handle) Handle;
    extern "webgpu" fn createCommandEncoder(device: Handle) Handle;
    extern "webgpu" fn beginRenderPass(encoder: Handle, view: Handle, r: f64, g: f64, b: f64, a: f64) Handle;
    extern "webgpu" fn setPipeline(pass: Handle, pipeline: Handle) void;
    extern "webgpu" fn draw(pass: Handle, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void;
    extern "webgpu" fn end(pass: Handle) void;
    extern "webgpu" fn finish(encoder: Handle) Handle;
    extern "webgpu" fn submit(device: Handle, command_buffer: Handle) void;
    extern "webgpu" fn release(handle: Handle) void;
};

// shortcut: fixed format instead of navigator.gpu.getPreferredCanvasFormat(), costs a copy where rgba8unorm is preferred; query it when that matters.
const format = "bgra8unorm";

const vs = "vs_main";
const fs = "fs_main";
const shader =
    \\struct Out {
    \\    @builtin(position) position: vec4f,
    \\    @location(0) color: vec3f,
    \\};
    \\
    \\@vertex fn vs_main(@builtin(vertex_index) i: u32) -> Out {
    \\    var positions = array(vec2f(0.0, 0.5), vec2f(-0.5, -0.5), vec2f(0.5, -0.5));
    \\    var colors = array(vec3f(1.0, 0.0, 0.0), vec3f(0.0, 1.0, 0.0), vec3f(0.0, 0.0, 1.0));
    \\    return Out(vec4f(positions[i], 0.0, 1.0), colors[i]);
    \\}
    \\
    \\@fragment fn fs_main(in: Out) -> @location(0) vec4f {
    \\    return vec4f(in.color, 1.0);
    \\}
;

pub const Gpu = struct {
    device: Handle,
    context: Handle,
    pipeline: Handle,

    pub fn init() !Gpu {
        const device = wgpu.device();
        const module = wgpu.createShaderModule(device, shader, shader.len);
        defer wgpu.release(module);
        return .{
            .device = device,
            .context = wgpu.configureCanvas(device, format, format.len),
            .pipeline = wgpu.createRenderPipeline(device, module, vs, vs.len, fs, fs.len, format, format.len),
        };
    }

    /// One frame: clear, draw the triangle, present (the browser presents when the frame callback returns).
    pub fn draw(self: *Gpu) !void {
        const view = wgpu.currentTextureView(self.context);
        defer wgpu.release(view);
        const encoder = wgpu.createCommandEncoder(self.device);
        defer wgpu.release(encoder);
        const pass = wgpu.beginRenderPass(encoder, view, 0.05, 0.05, 0.08, 1.0);
        defer wgpu.release(pass);
        wgpu.setPipeline(pass, self.pipeline);
        wgpu.draw(pass, 3, 1, 0, 0);
        wgpu.end(pass);
        const commands = wgpu.finish(encoder);
        defer wgpu.release(commands);
        wgpu.submit(self.device, commands);
    }

    pub fn deinit(self: *Gpu) void {
        wgpu.release(self.pipeline);
        wgpu.release(self.context);
        wgpu.release(self.device);
    }
};
