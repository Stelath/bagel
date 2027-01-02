const std = @import("std");
const bagel = @import("bagel");
const gpu = bagel.gpu;
const format = @import("world_format");
const surface_layer = @import("surface.zig");
const Surface = surface_layer.Surface;
const live_layer = @import("live.zig");
const falls_layer = @import("falls.zig");
const Cascade = @import("cascade.zig").Cascade;
const Surf = @import("surf.zig").Surf;
const Plunge = @import("plunge.zig").Plunge;

pub const Medium = surface_layer.Medium;
pub const Sea = @import("sea.zig").Settings;
pub const Post = live_layer.Post;
pub const Pour = live_layer.Pour;
pub const Strand = falls_layer.Strand;
pub const Sheet = falls_layer.Sheet;

pub const Land = struct {
    device: *gpu.Device,
    allocator: std.mem.Allocator,
    ground: format.Ground,
    levels: *format.StreamLevels,
};

pub const Layer = struct {
    surface: ?Surface = null,
    detail: live_layer.Detail = .{},
    falls: ?falls_layer.Falls = null,
    cascade: ?Cascade = null,
    surf: ?Surf = null,
    plunge: ?Plunge = null,
    pictures: ?Surface.Target = null,
    falls_groups: ?falls_layer.Falls.Groups = null,
    renewed: u32 = 0,
    wet: Wet = .{},

    const Wet = struct { any: bool = false, cascade: bool = false, throws: bool = false };

    pub const tests: []const type = &.{@import("watertest.zig").WaterTest};

    pub fn drawStreams(self: *Layer, app: *bagel.App, medium: Medium) !void {
        const sea = if (self.surface) |w| w.sea else null;
        try self.lay(try landOf(app), app.world.?.stream, medium, if (sea != null and sea.?.on) sea.?.settings else null);
    }

    pub fn setSea(self: *Layer, app: *bagel.App, sea: ?Sea) !void {
        try self.flood(try landOf(app), sea);
    }

    pub fn setBreak(self: *Layer, at: [2]f32) void {
        if (self.surface) |*w| if (w.sea) |*sea| if (sea.settings.plunge) |*wave| {
            wave.at = at;
        };
    }

    pub fn setPosts(self: *Layer, posts: []const Post) !void {
        const w = if (self.surface) |*w| w else return error.NoWater;
        w.live.setPosts(posts);
    }

    pub fn setPours(self: *Layer, pours: []const Pour) !void {
        const w = if (self.surface) |*w| w else return error.NoWater;
        w.live.setPours(pours);
    }

    pub fn drawFalls(self: *Layer, app: *bagel.App, strands: []const Strand, sheets: []const Sheet) !void {
        const d = app.renderer.device;
        if (self.falls) |*f| {
            try f.set(d, app.allocator, strands, sheets);
        } else {
            if (strands.len + sheets.len == 0) return;
            self.falls = try .init(d, app.allocator, strands, sheets);
        }
        self.stir();
    }

    pub fn setQuality(self: *Layer, quality: bagel.Quality) void {
        self.detail.setQuality(quality);
    }

    pub fn restart(self: *Layer, _: *bagel.App) !void {
        if (self.surface) |*w| w.restart();
        if (self.cascade) |*c| c.fresh = true;
    }

    pub fn deinit(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator) void {
        self.forget(d);
        if (self.surface) |*w| w.deinit(d, allocator);
        if (self.falls) |*f| f.deinit(allocator);
        if (self.cascade) |*c| c.deinit(d);
        if (self.plunge) |*p| p.deinit(d);
    }

    fn landOf(app: *bagel.App) error{NoWorldOpen}!Land {
        const w = if (app.world) |*w| w else return error.NoWorldOpen;
        return .{ .device = app.renderer.device, .allocator = app.allocator, .ground = w.ground, .levels = &w.levels };
    }

    pub fn lay(self: *Layer, land: Land, lines: []const format.StreamLine, medium: Medium, sea: ?Sea) !void {
        const d = land.device;
        var new: Surface = try .init(d, land.allocator, lines, land.ground, land.levels, medium, if (sea) |s| try .init(d, land.allocator, land.ground, s) else null, self.detail);
        if (self.surface) |*w| {
            new.on = w.on;
            new.ripples = w.ripples;
            new.live.on = w.live.on;
            new.live.setPosts(w.live.posts[0..w.live.post_count]);
            w.deinit(d, land.allocator);
        }
        self.surface = new;
        self.stir();
        self.forget(d);
    }

    pub fn flood(self: *Layer, land: Land, sea: ?Sea) !void {
        if (self.surface) |*w| if (w.sea) |*s| return s.set(land.device, land.allocator, sea);
        if (sea == null) return;
        const lines: []const format.StreamLine, const medium: Medium = if (self.surface) |w| .{ w.lines, w.medium } else .{ &.{}, .{ .absorption = @splat(0), .scattering = @splat(0) } };
        try self.lay(land, lines, medium, sea);
    }

    pub fn simulate(self: *Layer, s: *const bagel.Stage, sky: bagel.Tables, last: bagel.Last, ground: ?bagel.Ground) !?bagel.Hidden {
        if (self.renewed != s.renewed) self.forget(s.device);
        self.renewed = s.renewed;
        self.wet = .{};
        const w = if (self.surface) |*w| w else return null;
        try self.follow(s, w);
        if (w.live.bed_group == null) try w.live.liesOn(s.device, ground orelse return error.NoWorldDrawn);
        if (self.pictures == null) self.pictures = try w.target(s.device, s.size, s.uniform, last.colour);
        self.wet = try self.move(s, w, sky, last);
        return if (w.sea) |sea| .{ .below = sea.settings.hides() } else null;
    }

    pub fn colour(self: *Layer, s: *const bagel.Stage, light: bagel.Lighting, scene: *const bagel.Scene) !void {
        const f = if (self.falls) |*f| f else return;
        if (!f.prepare(s.device, s.view.lod, s.environment.seconds)) return;
        if (self.falls_groups == null) self.falls_groups = try f.groups(s.device, s.uniform, scene.depth, light);
        s.passes.label("falls");
        f.draw(s.frame, scene.colour, self.falls_groups.?, s.weather);
    }

    pub fn seeThrough(self: *Layer, s: *const bagel.Stage, light: bagel.Lighting, ground: ?bagel.Ground, scene: *bagel.Scene) !void {
        if (self.wet.any) try self.cover(s, light, ground, scene);
        if (self.flow(s)) |moves| scene.flow = moves;
    }

    fn stir(self: *Layer) void {
        const w = if (self.surface) |*w| w else return;
        const f = if (self.falls) |*f| f else return w.live.setPours(&.{});
        var pours: [falls_layer.max_strands]Pour = undefined;
        for (pours[0..f.strands.len], f.strands) |*p, strand| p.* = strand.foot();
        w.live.setPours(pours[0..f.strands.len]);
    }

    fn follow(self: *Layer, s: *const bagel.Stage, w: *Surface) !void {
        var detail = self.detail;
        if (w.sea) |sea| if (sea.settings.parcels > 0) {
            detail.flecks *= 4;
            detail.throws = true;
        };
        if (w.sea) |sea| if (sea.settings.fine > 1) {
            detail = detail.refined(sea.settings.fine);
        };
        if (std.meta.eql(w.live.detail, detail)) return;
        var new: live_layer.Live = try .init(s.device, w.ground, w.vertices, if (w.sea) |sea| sea.shore_map else null, detail);
        new.on = w.live.on;
        new.setPosts(w.live.posts[0..w.live.post_count]);
        w.live.deinit(s.device);
        w.live = new;
        self.stir();
        self.forget(s.device);
    }

    fn move(self: *Layer, s: *const bagel.Stage, w: *Surface, sky: bagel.Tables, last: bagel.Last) !Wet {
        const fall = if (w.on and w.sea != null and w.sea.?.on) w.sea.?.settings.cascade else null;
        if (fall) |c| {
            if (self.cascade == null) self.cascade = try .init(s.device, s.allocator);
            w.live.drawn = false;
            try self.cascade.?.advance(s, c, &w.sea.?, sky, last.colour, last.depth, self.pictures.?.sea.?);
            return .{ .any = true, .cascade = true };
        }
        if (self.cascade) |*c| c.fresh = true;
        if (w.sea) |*sea| if (sea.settings.plunge) |wave| {
            if (self.plunge == null) self.plunge = try .init(s.device);
            sea.plunge = self.plunge.?.place(wave, sea.settings.level, s.environment.seconds);
        };
        if (!w.prepare(s.device, s.view, s.environment.seconds, s.seconds)) return .{};
        w.live.draw(s.passes, s.frame, w.indices, w.args, w.chunks.len);
        const sea = if (w.live.drawn and w.live.lively) if (w.sea) |*sea| sea else null else null;
        if (sea == null or sea.?.settings.parcels == 0) return .{ .any = true };
        if (self.surf) |*x| if (x.count != sea.?.settings.parcels) {
            x.deinit(s.device);
            self.surf = null;
        };
        if (self.surf == null) self.surf = try .init(s.device, sea.?, &w.live, sea.?.settings.parcels);
        self.surf.?.advance(s, sea.?, &w.live);
        return .{ .any = true, .throws = true };
    }

    fn cover(self: *Layer, s: *const bagel.Stage, light: bagel.Lighting, ground: ?bagel.Ground, scene: *bagel.Scene) !void {
        const w = &self.surface.?;
        const t = &self.pictures.?;
        const under = scene.*;
        scene.colour = t.texture;
        if (t.sea) |sea| scene.depth = sea.depth;
        if (self.wet.cascade) return self.cascade.?.draw(s, &w.sea.?, t.texture, t.sea.?);
        if (t.group == null) try w.light(s.device, t, s.uniform, under, if (ground) |g| g.crowns else null, light);
        if (w.sea) |*sea| {
            if (sea.visible) for (0..2) |_| s.passes.label("sea waves");
            s.passes.label("sea grid");
            sea.drawWaves(s.frame, t.sea.?);
        }
        s.passes.label("water");
        w.draw(s.frame, t.*, s.weather);
        const sea = if (w.sea) |*sea| sea else return;
        if (sea.on and sea.settings.plunge != null) try self.plunge.?.draw(s, sea, light, t.texture, t.sea.?.depth, under.depth);
        if (!sea.visible or !w.live.drawn or !w.live.lively) return;
        s.passes.label("spray");
        sea.drawSpray(s.frame, t.texture, t.sea.?, s.weather, w.live.detail.clumps);
        if (self.wet.throws) try self.surf.?.draw(s, sea, &w.live, light, t.texture, t.sea.?.depth);
    }

    fn flow(self: *const Layer, s: *const bagel.Stage) ?bagel.Flow {
        const w = if (self.surface) |*w| w else return null;
        if (self.wet.cascade) return .{ .texture = self.cascade.?.bodies.?[1], .window = .{ @floatFromInt(self.cascade.?.each), 0, 0, -1 } };
        if (w.sea) |*sea| if (sea.on and sea.settings.plunge != null) if (self.plunge.?.moves) |moves| return .{ .texture = moves, .window = .{ 2, 0, 0, -1 } };
        if (!w.live.drawn) return null;
        return .{ .texture = if (self.wet.throws) self.surf.?.moves else w.live.flow, .window = w.live.window(s.seconds) };
    }

    fn forget(self: *Layer, d: *gpu.Device) void {
        if (self.cascade) |*c| c.forget(d);
        if (self.surf) |*x| x.deinit(d);
        self.surf = null;
        if (self.plunge) |*p| p.forget(d);
        if (self.pictures) |t| {
            d.destroyTexture(t.texture);
            if (t.sea) |sea| for ([_]gpu.Texture{ sea.grid, sea.moved, sea.depth }) |picture| d.destroyTexture(picture);
        }
        self.pictures = null;
        self.falls_groups = null;
    }
};

test {
    _ = Layer;
    _ = @import("breaker.zig");
    _ = @import("liquid.zig");
    _ = @import("weave.zig");
}
