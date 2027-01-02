const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const render = @import("realistic.zig");
const lighting = @import("lighting.zig");
const View = @import("view.zig").View;
const terrain = @import("terrain.zig");
const grass = @import("grass.zig");
const World = @import("../world/world.zig").World;
const world_files = @import("../world/files.zig");
const ground_test = @import("groundtest.zig");

const stripe = 8;
const root_tolerance = 0.001;
const weight_floor = 0.1 - 1e-4;
const max_roots = 4096;
const settle = 32;
const max_still_mean = 1.5;
const max_still_share = 0.01;
const still_step = 8;
const band_rows = 20;
const high = 7;
const max_band_step = 5;
const max_end = 2;
const core_limits = .{ .textures = 16, .samplers = 16, .storage = 8, .uniforms = 12 };

const Step = enum { counts, blades, still, next, high, bare, done };

pub const GrassTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    world: *World,
    renderer: render.Renderer,
    weights: [2][]u8,
    step: Step = .counts,
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    counts: [3]u32 = undefined,
    still: []u8 = &.{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !?GrassTest {
        if (!@import("world_files").present) return null;
        const w = try allocator.create(World);
        errdefer allocator.destroy(w);
        w.* = try World.open(allocator, io, try world_files.source(io), 64);
        errdefer w.deinit();
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.steps.solids.texture_size = 16;
        const kinds = try allocator.alloc(@import("streamed.zig").Kind, w.index.kinds.count);
        defer allocator.free(kinds);
        @memset(kinds, .{ .mesh = null, .scale = 1 });
        const bare = try ground_test.Set.init(allocator, .{ .colour = .{ 0.12, 0.1, 0.06 }, .pattern = 0 });
        defer bare.deinit(allocator);
        const meadow = try ground_test.Set.init(allocator, .{ .colour = .{ 0.14, 0.17, 0.055 }, .pattern = 0 });
        defer meadow.deinit(allocator);
        const texels: usize = w.index.texels;
        var weights: [2][]u8 = undefined;
        for (&weights) |*m| m.* = try allocator.alloc(u8, texels * texels);
        for (0..texels) |k| for (0..texels) |i| {
            const z = w.ground.origin + @as(f32, @floatFromInt(k)) * w.index.map_spacing;
            const grows = z < 0 or (i / stripe) % 2 == 0;
            weights[1][k * texels + i] = if (grows) 255 else 0;
            weights[0][k * texels + i] = 255 - weights[1][k * texels + i];
        };
        try r.steps.drawWorld(allocator, w, kinds, &.{ .{ .set = bare.mesh(), .weights = weights[0] }, .{ .set = meadow.mesh(), .weights = weights[1], .flowers = weights[0], .blades = .{ .mixed = true } } });
        var self: GrassTest = .{ .allocator = allocator, .device = device, .world = w, .renderer = r, .weights = weights };
        self.checkBindings();
        return self;
    }

    pub fn deinit(self: *GrassTest) void {
        self.allocator.free(self.still);
        for (self.weights) |m| self.allocator.free(m);
        self.renderer.deinit(self.allocator);
        self.world.deinit();
        self.allocator.destroy(self.world);
    }

    pub fn frame(self: *GrassTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        if (self.step == .done) return !self.failed;
        if (self.pending) return null;
        const r = &self.renderer;
        const g = &r.steps.grass.?;
        if (self.index == 0) switch (self.step) {
            .counts => r.steps.smoothing.on = false,
            .still, .high, .bare => {
                r.steps.smoothing.on = true;
                r.steps.smoothing.cut();
                g.on = self.step != .bare;
            },
            else => {},
        };
        if (self.step == .counts) g.read = true;
        try r.render(self.allocator, &f, self.view(), .{});
        if (g.on and !g.drawn()) {
            self.report(false, "grass: the {s} camera picks no tile", .{@tagName(self.step)});
            self.step = .done;
            return null;
        }
        self.index += 1;
        if ((self.step == .still or self.step == .high or self.step == .bare) and self.index < settle) return null;
        switch (self.step) {
            .counts => {},
            .blades => f.readBuffer(g.blades, 0, @as(u64, g.params.first[3]) * 16),
            else => f.readPixels(),
        }
        self.pending = true;
        return null;
    }

    fn view(self: *const GrassTest) View {
        const g = self.world.ground;
        const north = self.step == .counts or self.step == .blades;
        const z: f32 = if (north) 40 else -40;
        const up: f32 = if (self.step == .high or self.step == .bare) high else 1.7;
        const eye: math.Vec3 = .{ 2, g.height(2, z) + up, z };
        const ahead: f32 = if (north) 30 else -50;
        return .init(self.device.size(), eye, .{ 2, g.height(2, z + ahead), z + ahead }, std.math.pi / 3.0, 0.1);
    }

    fn check(self: *GrassTest, bytes: []const u8) !void {
        switch (self.step) {
            .counts => {
                self.counts = grass.Grass.counts(bytes);
                const c = self.counts;
                const cap = self.renderer.steps.grass.?.lists();
                self.report(c[0] > 0 and c[1] > 0 and c[2] > 0 and c[0] <= cap[0] and c[1] <= cap[1] and c[2] <= cap[2], "grass (g3): {d} / {d} / {d} blades near to far over {d} tiles, in lists of {d} / {d} / {d}: {d} dropped", .{
                    c[0], c[1], c[2], self.renderer.steps.grass.?.picked, cap[0], cap[1], cap[2], (c[0] -| cap[0]) + (c[1] -| cap[1]) + (c[2] -| cap[2]),
                });
                self.step = .blades;
            },
            .blades => {
                self.checkBlades(std.mem.bytesAsSlice([4]u32, bytes));
                self.step = .still;
                self.index = 0;
            },
            .still => {
                self.still = try self.allocator.dupe(u8, bytes);
                self.step = .next;
            },
            .next => {
                var sum: f64 = 0;
                var over: usize = 0;
                const n = bytes.len / 4;
                for (0..n) |p| {
                    var most: u8 = 0;
                    for (0..3) |c| most = @max(most, @max(bytes[4 * p + c], self.still[4 * p + c]) - @min(bytes[4 * p + c], self.still[4 * p + c]));
                    sum += @floatFromInt(most);
                    over += @intFromBool(most > still_step);
                }
                const mean = sum / @as(f64, @floatFromInt(n));
                const share = @as(f64, @floatFromInt(over)) / @as(f64, @floatFromInt(n));
                self.report(mean <= max_still_mean and share <= max_still_share, "grass (g4): a still camera in the meadow, frame {d} to {d} under the anti-aliasing: pixels change by {d:.2} of 255 on average (at most {d}), {d:.3}% by more than {d} (at most {d}%)", .{
                    settle, settle + 1, mean, max_still_mean, share * 100, still_step, max_still_share * 100,
                });
                self.step = .high;
                self.index = 0;
            },
            .high => {
                @memcpy(self.still, bytes);
                self.step = .bare;
                self.index = 0;
            },
            .bare => {
                try self.checkBands(bytes);
                self.renderer.steps.grass.?.on = true;
                self.step = .done;
            },
            .done => unreachable,
        }
    }

    fn checkBlades(self: *GrassTest, blades: []align(1) const [4]u32) void {
        const g = &self.renderer.steps.grass.?;
        const t = &self.renderer.steps.terrain.?;
        const eye = self.view().lod.eye;
        var total: usize = 0;
        for (0..3) |l| total += @min(self.counts[l], g.lists()[l]);
        const stride = @max(1, total / max_roots);
        var checked: usize = 0;
        var worst: f32 = 0;
        var undrawn: usize = 0;
        var lightest: f32 = 1;
        var seen: usize = 0;
        var kinds: [8]usize = @splat(0);
        for (0..3) |l| for (blades[g.params.first[l]..][0..@min(self.counts[l], g.lists()[l])]) |b| {
            const root: math.Vec3 = .{ @bitCast(b[0]), @bitCast(b[1]), @bitCast(b[2]) };
            lightest = @min(lightest, self.meadowWeight(root[0], root[2]));
            if (seen % stride == 0) {
                checked += 1;
                if (t.selection.drawnHeight(eye, root[0], root[2])) |y| worst = @max(worst, @abs(y - root[1])) else undrawn += 1;
            }
            seen += 1;
            kinds[b[3] >> 21 & 7] += 1;
        };
        self.report(checked > 0 and undrawn == 0 and worst <= root_tolerance, "grass (g1): {d} of {d} blades' roots at most {d:.5} m from the drawn terrain (at most {d} m allowed), {d} over no drawn patch", .{ checked, seen, worst, root_tolerance, undrawn });
        self.report(seen > 0 and lightest >= weight_floor, "grass (g2): over the stripes, the {d} blades' roots have a meadow weight of at least {d:.4} (blades grow from {d:.4})", .{ seen, lightest, weight_floor });
        self.report(@min(kinds[4], kinds[5], kinds[6], kinds[7]) > 0, "grass (g7): the mixed meadow grows {d} long blades, {d} stalks, {d} of soft turf and {d} fine ones", .{ kinds[4], kinds[5], kinds[6], kinds[7] });
    }

    fn meadowWeight(self: *const GrassTest, x: f32, z: f32) f32 {
        const u = self.renderer.steps.terrain.?.selection.uniform;
        const last: f32 = @floatFromInt(u.map_texels - 1);
        const f: [2]f32 = .{ std.math.clamp((x - u.origin) / u.map_spacing, 0, last), std.math.clamp((z - u.origin) / u.map_spacing, 0, last) };
        const i: [2]usize = .{ @min(@as(usize, @intFromFloat(f[0])), u.map_texels - 2), @min(@as(usize, @intFromFloat(f[1])), u.map_texels - 2) };
        const c: [2]f32 = .{ f[0] - @as(f32, @floatFromInt(i[0])), f[1] - @as(f32, @floatFromInt(i[1])) };
        var w: [4]f32 = undefined;
        for (&w, 0..) |*v, k| {
            const at = (i[1] + k / 2) * u.map_texels + i[0] + k % 2;
            const sum = @as(f32, @floatFromInt(self.weights[0][at])) + @as(f32, @floatFromInt(self.weights[1][at]));
            v.* = if (sum > 0) @as(f32, @floatFromInt(self.weights[1][at])) / sum else 0;
        }
        const top = w[0] + (w[1] - w[0]) * c[0];
        const bottom = w[2] + (w[3] - w[2]) * c[0];
        return top + (bottom - top) * c[1];
    }

    fn checkBands(self: *GrassTest, bytes: []const u8) !void {
        const size = self.device.size();
        const blue_first = self.device.colorFormat() == .bgra8_unorm;
        const weights: [3]f32 = if (blue_first) .{ 0.0722, 0.7152, 0.2126 } else .{ 0.2126, 0.7152, 0.0722 };
        const rows = try self.allocator.alloc(f32, size[1]);
        defer self.allocator.free(rows);
        var most: f32 = 0;
        for (rows, 0..) |*r, y| {
            var sum: f32 = 0;
            var changed: f32 = 0;
            for (0..size[0]) |x| {
                const p = 4 * (y * size[0] + x);
                var change: f32 = 0;
                for (0..3) |c| change += weights[c] * (@as(f32, @floatFromInt(self.still[p + c])) - @as(f32, @floatFromInt(bytes[p + c])));
                sum += change;
                changed += @abs(change);
            }
            most = @max(most, changed / @as(f32, @floatFromInt(size[0])));
            r.* = sum / @as(f32, @floatFromInt(size[0]));
        }
        var worst: f32 = 0;
        var worst_row: usize = 0;
        var y: usize = band_rows;
        while (y + band_rows <= size[1]) : (y += band_rows) {
            const a = average(rows[y - band_rows .. y]);
            const b = average(rows[y .. y + band_rows]);
            if (@abs(b - a) > worst) {
                worst = @abs(b - a);
                worst_row = y;
            }
        }
        const v = self.view();
        const g = self.world.ground;
        const radius = self.renderer.steps.grass.?.params.radius;
        var end_sum: f32 = 0;
        var end_rows: usize = 0;
        for (rows, 0..) |r, row| {
            const ndc = 1 - (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(size[1])) * 2;
            const dir = math.normalize(v.ray[2] + v.ray[1] * @as(math.Vec3, @splat(ndc)));
            var d: f32 = 0;
            while (d < 2 * radius) : (d += 0.05) {
                const p = v.lod.eye + dir * @as(math.Vec3, @splat(d));
                if (p[1] < g.height(p[0], p[2])) break;
            }
            if (d < 0.9 * radius or d > radius) continue;
            end_sum += @abs(r);
            end_rows += 1;
        }
        const end = if (end_rows > 0) end_sum / @as(f32, @floatFromInt(end_rows)) else std.math.inf(f32);
        self.report(most > max_band_step and worst <= max_band_step and end <= max_end, "grass (g5): where grass ends, from {d} m up, the frame with grass less the one without steps by at most {d:.2} of 255 from one band of {d} rows to the next (at row {d}; at most {d}; {d:.1} at most a pixel in a row), and is {d:.2} on average over the {d} rows of the radius's last tenth (at most {d})", .{
            high, worst, band_rows, worst_row, max_band_step, most, end, end_rows, max_end,
        });
    }

    fn checkBindings(self: *GrassTest) void {
        const pipelines = .{
            .{ "grass's forward", grass.Grass.bindings ++ lighting.bindings },
            .{ "grass's generation", grass.Grass.gen_bindings },
            .{ "grass's contact shadow", grass.Grass.contact_bindings },
            .{ "grass's light", grass.Grass.light_bindings ++ lighting.bindings },
            .{ "terrain's forward", terrain.Terrain.bindings ++ lighting.bindings },
        };
        const limit = [4]u32{ core_limits.uniforms, core_limits.storage, core_limits.textures, core_limits.samplers };
        inline for (pipelines) |p| {
            var n: [4]u32 = @splat(0);
            for (p[1]) |b| n[@backingInt(b)] += 1;
            self.report(n[0] <= limit[0] and n[1] <= limit[1] and n[2] <= limit[2] and n[3] <= limit[3], "grass (g6): the " ++ p[0] ++ " pipeline binds {d} uniform buffers, {d} storage buffers, {d} textures and {d} samplers (core WebGPU allows {d}, {d}, {d} and {d} a stage)", .{ n[0], n[1], n[2], n[3], limit[0], limit[1], limit[2], limit[3] });
        }
    }

    fn average(values: []const f32) f32 {
        var sum: f32 = 0;
        for (values) |x| sum += x;
        return sum / @as(f32, @floatFromInt(values.len));
    }

    fn report(self: *GrassTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};
