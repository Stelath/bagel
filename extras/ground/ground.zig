const std = @import("std");
const bagel = @import("bagel");
const format = @import("world_format");
const terrain = @import("terrain.zig");
const Terrain = terrain.Terrain;
const Grass = @import("grass.zig").Grass;
const canopy_layer = @import("canopy.zig");
const Canopy = canopy_layer.Canopy;
const baked = bagel.baked;
const gpu = bagel.gpu;

pub const Blades = @import("grass.zig").Blades;

pub const Cover = struct {
    set: []const u8,
    map: []const u8,
    blades: ?Blades = null,
    flowers: ?[]const u8 = null,
    relief: f32 = 0,
    varied: bool = false,
    excludes_grass: bool = false,
};

pub const Forest = struct {
    shape: []const u8,
    look: []const u8,
    handover: f32,
};

pub const Layer = struct {
    terrain: ?Terrain = null,
    grass: ?Grass = null,
    canopy: ?Canopy = null,
    levels: ?*const format.StreamLevels = null,

    pub const tests: []const type = &.{ @import("groundtest.zig").GroundTest, @import("grasstest.zig").GrassTest, @import("terraintest.zig").TerrainTest };

    pub fn draw(self: *Layer, app: *bagel.App, covers: []const Cover) !void {
        const w = if (app.world) |*w| w else return error.NoWorldOpen;
        const a = app.allocator;
        const layers = try a.alloc(terrain.Layer, covers.len);
        defer a.free(layers);
        const blobs = try a.alloc([]const u8, covers.len);
        defer a.free(blobs);
        var read: usize = 0;
        defer for (layers[0..read], blobs[0..read]) |l, blob| {
            a.free(l.weights);
            if (l.flowers) |f| a.free(f);
            app.freeGround(blob);
        };
        for (layers, blobs, covers) |*l, *blob, c| {
            blob.* = try app.loadGround(c.set);
            l.* = .{ .set = baked.read(blob.*) catch unreachable, .blades = c.blades, .relief = c.relief, .varied = c.varied, .excludes_grass = c.excludes_grass, .weights = w.readMap(a, c.map) catch |err| {
                app.freeGround(blob.*);
                return err;
            } };
            read += 1;
            if (c.flowers) |map| l.flowers = try w.readMap(a, map);
        }
        const solids = &app.renderer.steps.solids;
        try self.lay(app.renderer.device, a, solids.view_buffer, w.index, w.ground, layers, solids.texture_size);
        self.levels = &w.levels;
    }

    pub fn drawForest(self: *Layer, app: *bagel.App, forest: Forest) !void {
        const w = if (app.world) |*w| w else return error.NoWorldOpen;
        try app.handOver(forest.handover);
        const shape = try w.readMap(app.allocator, forest.shape);
        defer app.allocator.free(shape);
        const look = try w.readMap(app.allocator, forest.look);
        defer app.allocator.free(look);
        const solids = &app.renderer.steps.solids;
        var leaves: canopy_layer.Leaves = .{};
        if (solids.streamed) |s| for (s.kinds, w.index.kind_totals) |k, n| if (k.mesh) |m| leaves.add(solids.baked.items[m], n);
        self.grow(app.renderer.device, app.allocator, solids.view_buffer, shape, look, leaves.mean()) catch |err| {
            std.log.err("drawForest: maps '{s}' and '{s}': {t}", .{ forest.shape, forest.look, err });
            return err;
        };
    }

    pub fn lay(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator, view: gpu.Buffer, index: format.Index, ground: format.Ground, layers: []const terrain.Layer, max_side: u32) !void {
        self.terrain = try .init(d, allocator, index, ground, layers, max_side);
        self.grass = try Grass.init(d, allocator, &self.terrain.?, layers, view);
    }

    pub fn grow(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator, view: gpu.Buffer, shape: []const u8, look: []const u8, leaf: u32) !void {
        const t = if (self.terrain) |*t| t else return error.NoGroundDrawn;
        self.canopy = try .init(d, allocator, t, view, shape, look, leaf);
        if (self.grass) |*g| try g.takeShelter(allocator, shape);
    }

    pub fn layForTest(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator, view: gpu.Buffer, index: format.Index, ground: format.Ground, set: baked.Mesh, weights: []const u8) !void {
        try self.lay(d, allocator, view, index, ground, &.{.{ .set = set, .weights = weights }}, bagel.testing.Ground.texture_side);
    }

    pub fn setQuality(self: *Layer, quality: bagel.Quality) void {
        if (self.terrain) |*t| t.setQuality(quality);
        if (self.grass) |*g| g.setQuality(quality);
    }

    pub fn deinit(self: *Layer, _: *gpu.Device, allocator: std.mem.Allocator) void {
        if (self.terrain) |*t| t.deinit(allocator);
        if (self.grass) |*g| g.deinit(allocator);
        if (self.canopy) |*c| c.deinit(allocator);
    }

    pub fn simulate(self: *Layer, s: *const bagel.Stage, light: bagel.Lighting, marks: ?bagel.Marks) !?bagel.Ground {
        const t = self.shown() orelse return null;
        const d = s.device;
        const v = s.view;
        t.prepare(d, v.view_proj, v.lod, v.ray, s.size, s.wind);
        if (self.canopy) |*c| {
            try c.bind(d, light);
            c.prepare(d, &t.selection, v.lod, s.handover);
        }
        if (self.grass) |*g| try g.prepare(d, t, v.lod, s.environment.sunDirection(), s.wind, self.levels.?);
        const grass = self.grown();
        if (grass) |g| {
            s.passes.label("grass");
            s.passes.label("grass counts");
            g.generate(s.frame);
        } else t.setContact(d, null);
        if (marks) |m| t.setMarks(d, m);
        try t.bind(d, light);
        const u = t.selection.uniform;
        return .{
            .uniform = t.uniform_buffer,
            .heights = t.heights,
            .map = t.selection.ground,
            .end = t.selection.end,
            .low = u.low,
            .high = u.high,
            .crowns = if (self.canopy) |c| .{ .horizons = c.horizons, .look = c.look } else null,
            .blades = if (grass) |g| g.blades else null,
        };
    }

    pub fn depth(self: *Layer, pass: *gpu.RenderPass) !void {
        const t = self.shown() orelse return;
        t.draw(pass, t.id_pipeline, t.id_group);
        if (self.canopy) |*c| c.draw(pass, c.id_pipeline, c.id_group);
        if (self.grown()) |g| g.draw(pass, g.pipelines().id, g.id_group);
    }

    pub fn shadow(self: *Layer, s: *const bagel.Stage, seen: bagel.Seen, light: bagel.Lighting) !void {
        const g = self.grown() orelse return;
        const t = &self.terrain.?;
        try g.drawContact(s, t, seen);
        try t.bind(s.device, light);
        try g.bind(s.device, t.contact, light);
        s.passes.label("grass light");
        g.lightBlades(s.frame, s.weather);
    }

    pub fn surface(self: *Layer, pass: *gpu.RenderPass, variant: bagel.Variant) !void {
        const t = self.shown() orelse return;
        t.draw(pass, (if (variant.weather) t.weather_pipeline else t.pipeline).of(variant.guides), t.group.?);
        if (self.canopy) |*c| c.draw(pass, (if (variant.weather) c.weather_pipeline else c.pipeline).of(variant.guides), c.group.?);
        if (self.grown()) |g| g.draw(pass, (if (variant.weather) g.pipelines().weather_draw else g.pipelines().draw).of(variant.guides), g.bound.?.draw);
    }

    fn shown(self: *Layer) ?*Terrain {
        return if (self.terrain) |*t| t else null;
    }

    fn grown(self: *Layer) ?*Grass {
        const g = if (self.grass) |*g| g else return null;
        return if (g.drawn()) g else null;
    }
};

test {
    _ = Layer;
}
