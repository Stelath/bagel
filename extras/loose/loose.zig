const std = @import("std");
const bagel = @import("bagel");
const grains = @import("grains.zig");
const pack = @import("pack.zig");
const Grains = grains.Grains;
const gpu = bagel.gpu;

pub const GrainKind = grains.Kind;
pub const GrainSource = grains.Source;
pub const Solid = grains.Solid;
pub const Pack = pack.Desc;
pub const Flyer = pack.Flyer;

pub const Layer = struct {
    grains: ?Grains = null,
    flying: bool = false,
    pack: ?pack.Pack = null,
    spare: ?pack.Pack = null,

    const GrainTest = @import("graintest.zig").GrainTest;
    const PackTest = @import("packtest.zig").PackTest;
    pub const tests: []const type = if (bagel.in_browser) &.{GrainTest} else &.{ GrainTest, PackTest };

    pub fn drawGrains(self: *Layer, app: *bagel.App, kinds: []const GrainKind) !void {
        const d = app.renderer.device;
        const new: Grains = try .init(d, kinds);
        if (self.grains) |*g| g.deinit(d);
        self.grains = new;
        for ([_]*?pack.Pack{ &self.pack, &self.spare }) |laid| if (laid.*) |*p| {
            p.traded = null;
        };
    }

    pub fn throw(self: *Layer, source: GrainSource) void {
        self.grains.?.throw(source);
    }

    pub fn sweep(self: *Layer) void {
        if (self.grains) |*g| g.sweep();
    }

    pub fn lay(self: *Layer, app: *bagel.App, desc: ?Pack) !void {
        try self.layIn(&app.renderer, app.allocator, desc);
    }

    pub fn layIn(self: *Layer, r: *bagel.Renderer, allocator: std.mem.Allocator, desc: ?Pack) !void {
        if (self.pack) |p| self.spare = p;
        self.pack = null;
        if (r.step(bagel.steps.Bounce)) |c| c.lay(allocator, null);
        if (desc) |new| {
            if (self.spare != null and std.meta.eql(self.spare.?.desc.size, new.size)) {
                try self.spare.?.again(r.device, allocator, new);
                self.pack = self.spare;
            } else {
                self.pack = try .init(r, allocator, new);
                if (self.spare) |*p| p.deinit(r.device, allocator);
            }
            self.spare = null;
            const laid = self.pack.?.desc;
            if (r.step(bagel.steps.Bounce)) |c| c.lay(allocator, .{ .corner = laid.corner, .spacing = laid.spacing, .size = laid.size, .heights = laid.heights });
        }
        self.sweep();
    }

    pub fn setSolids(self: *Layer, solids: []const Solid) void {
        if (self.grains) |*g| g.setSolids(solids);
        if (self.pack) |*p| p.setSolids(solids);
    }

    pub fn restart(self: *Layer, _: *bagel.App) !void {
        if (self.grains) |*g| g.restart();
        if (self.pack) |*p| p.restart();
    }

    pub fn deinit(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator) void {
        if (self.grains) |*g| g.deinit(d);
        if (self.pack) |*p| p.deinit(d, allocator);
        if (self.spare) |*p| p.deinit(d, allocator);
    }

    pub fn simulate(self: *Layer, s: *const bagel.Stage, last: bagel.Last) !void {
        const detail = detailAt(s.quality);
        self.flying = false;
        if (self.grains) |*g| {
            if (self.pack) |*p| if (p.throws(s.environment.weather.wind_speed)) g.keepUp();
            g.detail = detail.grains;
            self.flying = g.about();
            const eye = s.unjittered.lod.eye;
            if (self.flying) try g.move(s, last.depth, if (self.pack) |*p| p.height(eye[0], eye[2]) else std.math.floatMax(f32)) else g.forget();
        }
        if (self.pack) |*p| try p.move(s, detail, if (self.flying) &self.grains.? else null);
    }

    pub fn depth(self: *Layer, pass: *gpu.RenderPass) !void {
        if (self.pack) |*p| p.draw(pass, null);
    }

    pub fn surface(self: *Layer, pass: *gpu.RenderPass, variant: bagel.Variant) !void {
        if (self.pack) |*p| p.draw(pass, variant);
    }

    pub fn afterSmoothing(self: *Layer, s: *const bagel.Stage, seen: bagel.Seen, cover: ?bagel.Cover, light: bagel.Lighting, steady: *bagel.Steady) !void {
        if (self.flying) try self.grains.?.draw(s, if (cover) |c| c.depth else seen.depth, light, steady);
    }
};

fn detailAt(quality: bagel.Quality) pack.Detail {
    return switch (quality) {
        .ultra => .{ .cell = 0.0075, .grains = 1.6 },
        .high => .{ .cell = 0.0125, .grains = 0.6 },
        .balanced => .{ .cell = 0.0125, .grains = 0.75 },
        .fast => .{ .cell = 0.02, .grains = 0.35 },
        .auto, .native => .{},
    };
}

test {
    _ = grains;
    _ = pack;
    _ = @import("air.zig");
}
