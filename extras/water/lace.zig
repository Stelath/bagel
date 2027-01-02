const bagel = @import("bagel");
const gpu = bagel.gpu;
const Passes = bagel.Passes;
const live_water = @import("live.zig");

pub const Lace = struct {
    drift: gpu.Texture,
    spare: gpu.Texture,
    maps: [3]gpu.Texture,
    drift_pipeline: gpu.RenderPipeline,
    run_pipeline: gpu.RenderPipeline,
    knit_pipeline: gpu.RenderPipeline,
    less_pipeline: gpu.RenderPipeline,
    drift_groups: [2]gpu.BindGroup,
    run_groups: [2]gpu.BindGroup,
    knit_groups: [2]gpu.BindGroup,
    less_groups: [2]gpu.BindGroup,

    pub fn init(d: *gpu.Device, side: u32, detail: live_water.Detail, uniform: gpu.Buffer, states: [2]gpu.Buffer) !Lace {
        const module = try d.createShaderModule(@embedFile("shaders/lace"));
        const all = [_]gpu.Binding{ .uniform, .storage, .texture, .texture, .sampler, .sampler };
        const clamped = try d.createSampler(.{ .address_mode = .clamp_to_edge });
        const wrapped = try d.createSampler(.{});
        var self: Lace = undefined;
        self.drift = try d.createTexture(.{ .width = detail.side, .height = detail.side, .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } });
        const map: gpu.TextureDesc = .{ .width = side, .height = side, .format = .rg16_float, .usage = .{ .render_target = true, .sampled = true } };
        self.spare = try d.createTexture(map);
        inline for (&self.maps, 0..) |*t, l| t.* = try d.createTexture(.{ .width = side >> 2 * l, .height = side >> 2 * l, .format = map.format, .usage = map.usage });
        inline for (.{ "drift", "run", "knit", "less" }) |name| @field(self, name ++ "_pipeline") = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_" ++ name,
            .color_format = if (name[0] == 'd') .rgba16_float else .rg16_float,
            .cull_mode = .none,
            .bindings = if (name[0] == 'd') all[0..2] else &all,
        });
        for (states, 0..) |state, i| {
            const first = [_]gpu.Resource{ .{ .buffer = uniform }, .{ .buffer = state } };
            self.drift_groups[i] = try d.createBindGroup(self.drift_pipeline, &first);
            inline for (.{ "run", "knit", "less" }, .{ self.maps[0], self.spare, self.maps[i] }) |name, before| {
                @field(self, name ++ "_groups")[i] = try d.createBindGroup(@field(self, name ++ "_pipeline"), &(first ++ [_]gpu.Resource{ .{ .texture = self.drift }, .{ .texture = before }, .{ .sampler = clamped }, .{ .sampler = wrapped } }));
            }
        }
        return self;
    }

    pub fn deinit(self: *Lace, d: *gpu.Device) void {
        for ([_]gpu.Texture{ self.drift, self.spare } ++ self.maps) |t| d.destroyTexture(t);
    }

    pub fn step(self: *const Lace, passes: *Passes, frame: *gpu.Frame, state: u1) void {
        live_water.fill(passes, frame, self.drift, self.drift_pipeline, self.drift_groups[state]);
        live_water.fill(passes, frame, self.spare, self.run_pipeline, self.run_groups[state]);
        live_water.fill(passes, frame, self.maps[0], self.knit_pipeline, self.knit_groups[state]);
    }

    pub fn lessen(self: *const Lace, passes: *Passes, frame: *gpu.Frame) void {
        for (self.maps[1..], self.less_groups) |to, group| live_water.fill(passes, frame, to, self.less_pipeline, group);
    }
};
