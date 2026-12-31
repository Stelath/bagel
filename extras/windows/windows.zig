const std = @import("std");
const bagel = @import("bagel");
const math = @import("math");
const gpu = bagel.gpu;

pub const Window = struct {
    glazing: bagel.Glazing,
    map: [4]f32 = .{ 0, 0, 1, 1 },
    dirt: f32 = 0,
};

const Row = extern struct { glazing: bagel.Glazing.Row, map: [4]f32, dirt: f32, _rest: [3]f32 = @splat(0) };

const grid = 8;
const own_bindings = [_]gpu.Binding{ .uniform, .storage, .texture, .texture };

pub const Layer = struct {
    placed: ?Placed = null,
    count: usize = 0,
    pipelines: [2]?gpu.RenderPipeline = @splat(null),
    bound: ?struct { group: gpu.BindGroup, mirrored: gpu.Texture, rooms: bool, renewed: u32 } = null,

    const One = struct { id: bagel.GlazingId, map: [4]f32, dirt: f32 };
    const Seen = struct { window: usize, far: f32 };
    const Placed = struct { windows: []One, seen: []Seen, order: []bagel.GlazingId, rows: []Row, buffer: gpu.Buffer, dirt: gpu.Texture };

    pub fn deinit(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator) void {
        self.forget(d);
        const p = self.placed orelse return;
        allocator.free(p.windows);
        allocator.free(p.seen);
        allocator.free(p.order);
        allocator.free(p.rows);
        d.destroyTexture(p.dirt);
    }

    pub fn add(self: *Layer, app: *bagel.App, windows: []const Window, dirt: []const u8) !void {
        if (self.placed != null) return error.WindowsAlreadyAdded;
        const side = std.math.sqrt(dirt.len / 4);
        if (side == 0 or dirt.len != 4 * @as(usize, side) * side) return error.DirtMapSize;
        const allocator = app.allocator;
        const d = app.renderer.device;
        const own = try allocator.alloc(One, windows.len);
        errdefer allocator.free(own);
        const seen = try allocator.alloc(Seen, windows.len);
        errdefer allocator.free(seen);
        const order = try allocator.alloc(bagel.GlazingId, windows.len);
        errdefer allocator.free(order);
        const rows = try allocator.alloc(Row, windows.len);
        errdefer allocator.free(rows);
        const buffer = try d.createBuffer(.{ .size = @max(1, windows.len) * @sizeOf(Row), .usage = .{ .storage = true, .copy_dst = true } });
        const texture = try bagel.mipTexture(d, allocator, dirt, side, .rgba8_unorm_srgb, false);
        errdefer d.destroyTexture(texture);
        for (windows, own) |w, *o| o.* = .{ .id = try app.addGlazing(w.glazing), .map = w.map, .dirt = w.dirt };
        self.placed = .{ .windows = own, .seen = seen, .order = order, .rows = rows, .buffer = buffer, .dirt = texture };
    }

    pub fn move(self: *Layer, app: *bagel.App, i: usize, to: bagel.Glazing) void {
        app.moveGlazing(self.placed.?.windows[i].id, to);
    }

    pub fn shadow(self: *Layer, stage: *bagel.Stage) !void {
        self.count = 0;
        const p = if (self.placed) |*p| p else return;
        for (p.windows, 0..) |w, i| {
            const g = stage.glazing[w.id];
            const ends = [_]math.Vec3{ g.corner, g.corner + g.across, g.corner + g.up, g.corner + g.across + g.up };
            if (!stage.view.sees(@min(ends[0], ends[1], ends[2], ends[3]), @max(ends[0], ends[1], ends[2], ends[3]))) continue;
            p.seen[self.count] = .{ .window = i, .far = math.length((ends[0] + ends[3]) / @as(math.Vec3, @splat(2)) - stage.view.eye) };
            self.count += 1;
        }
        if (self.count == 0) return;
        const seen = p.seen[0..self.count];
        std.mem.sort(Seen, seen, {}, struct {
            fn before(_: void, a: Seen, b: Seen) bool {
                return a.far > b.far;
            }
        }.before);
        for (seen, p.order[0..seen.len], p.rows[0..seen.len]) |s, *id, *row| {
            const w = p.windows[s.window];
            id.* = w.id;
            row.* = .{ .glazing = stage.glazing[w.id].row(), .map = w.map, .dirt = w.dirt };
        }
        stage.device.writeBuffer(p.buffer, 0, std.mem.sliceAsBytes(p.rows[0..seen.len]));
        if (self.bound == null or self.bound.?.rooms != (stage.rooms != null) or self.bound.?.renewed != stage.renewed) try self.bind(stage, p.*);
        try stage.mirror(p.order[0..seen.len], self.bound.?.mirrored);
    }

    pub fn colour(self: *Layer, stage: *bagel.Stage) !void {
        if (self.count == 0) return;
        const bound = self.bound.?;
        stage.passes.label("windows");
        var pass = stage.frame.beginRenderPass(.{ .color = .{ .texture = stage.colour, .load = .load }, .depth = .{ .texture = stage.depth, .load = .load } });
        pass.setPipeline(self.pipelines[@intFromBool(bound.rooms)].?);
        pass.setBindGroup(bound.group);
        pass.draw(@intCast(6 * grid * grid * self.count), 1);
        pass.end();
    }

    fn forget(self: *Layer, d: *gpu.Device) void {
        if (self.bound) |b| d.destroyTexture(b.mirrored);
        self.bound = null;
    }

    fn bind(self: *Layer, stage: *const bagel.Stage, p: Placed) !void {
        const d = stage.device;
        self.forget(d);
        const Stage = bagel.Stage;
        const slot = &self.pipelines[@intFromBool(stage.rooms != null)];
        if (slot.* == null) slot.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(if (stage.rooms != null) @embedFile("shaders/windows_rooms") else @embedFile("shaders/windows")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .none,
            .blend = .over,
            .bindings = if (stage.rooms != null) &(own_bindings ++ Stage.room_bindings ++ Stage.light_bindings) else &(own_bindings ++ Stage.light_bindings),
        });
        const mirrored = try d.createTexture(.{ .width = @divFloor(stage.size[0] + 1, 2), .height = @divFloor(stage.size[1] + 1, 2), .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } });
        errdefer d.destroyTexture(mirrored);
        const resources = [_]gpu.Resource{ .{ .buffer = stage.uniform }, .{ .buffer = p.buffer }, .{ .texture = p.dirt }, .{ .texture = mirrored } };
        const light = stage.light.resources();
        const group = if (stage.rooms) |rooms| try d.createBindGroup(slot.*.?, &(resources ++ rooms.resources() ++ light)) else try d.createBindGroup(slot.*.?, &(resources ++ light));
        self.bound = .{ .group = group, .mirrored = mirrored, .rooms = stage.rooms != null, .renewed = stage.renewed };
    }
};

test "the shader repeats this constant" {
    try bagel.expectConstants("windows.slang", @embedFile("windows.slang"), .{.{ "GRID", grid }});
}

test "the shader reads a window as it is written" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const reflection = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/windows/" ++ format), .{});
        defer reflection.deinit();
        try bagel.expectLayout(Row, reflection.value, "windows");
    }
}
