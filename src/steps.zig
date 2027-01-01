const std = @import("std");
const gpu = @import("gpu.zig");
const packages = @import("packages");

pub const rebuild: []const Step = packages.rebuild;

pub const between: []const Step = packages.between;

pub const all: []const Step = rebuild ++ between;

pub const raw = for (rebuild) |s| {
    if (s.raw) break true;
} else false;

pub const Step = struct {
    name: []const u8,
    raw: bool = false,
    extensions: ?*const fn (instance: ?*anyopaque, physical: ?*anyopaque) ?[]const [*:0]const u8 = null,
    open: *const fn (device: *gpu.Device, frame: *gpu.Frame, picture: Picture) anyerror!*anyopaque,
    draw: *const fn (self: *anyopaque, frame: *gpu.Frame, picture: Picture) anyerror!void,
    close: *const fn (self: *anyopaque, device: *gpu.Device) void,
};

pub const Picture = struct {
    color: gpu.Texture,
    depth: gpu.Texture,
    motion: gpu.Texture,
    bent: ?gpu.Texture = null,
    output: gpu.Texture,
    guides: ?Guides = null,
    size: [2]u32,
    out: [2]u32,
    jitter: [2]f32,
    reset: bool,
    exposure: gpu.Texture,
    near: f32,
    fov_y: f32,
    seconds: f32,
    eye: [3]f32,
    axes: [3][3]f32,
    to_last: [4][4]f32,
    from_last: [4][4]f32,
};

pub const Guides = struct {
    diffuse: gpu.Texture,
    specular: gpu.Texture,
    normal: gpu.Texture,

    pub fn targets(g: Guides) [3]gpu.ColorTarget {
        return .{ .{ .texture = g.diffuse }, .{ .texture = g.specular }, .{ .texture = g.normal } };
    }
};

pub const Open = struct {
    step: Step,
    self: *anyopaque,
    size: [2]u32,
    out: [2]u32,
    output: gpu.Texture,

    pub fn first(list: *[]const Step, d: *gpu.Device, frame: *gpu.Frame, picture: *Picture, format: gpu.TextureFormat) !?Open {
        while (list.len > 0) : (list.* = list.*[1..]) {
            const step = list.*[0];
            if (step.raw and picture.guides == null) return null;
            if (@hasDecl(gpu.Device, "grants") and !d.grants(step.name)) continue;
            picture.output = try d.createTexture(.{ .width = picture.out[0], .height = picture.out[1], .format = format, .usage = .{ .storage = true, .sampled = true, .render_target = true, .copy_src = true } });
            const self = step.open(d, frame, picture.*) catch |err| {
                std.log.info("{s} does not run here: {t}", .{ step.name, err });
                d.destroyTexture(picture.output);
                continue;
            };
            std.log.info("{s}: {d}x{d} drawn, {d}x{d} shown", .{ step.name, picture.size[0], picture.size[1], picture.out[0], picture.out[1] });
            return .{ .step = step, .self = self, .size = picture.size, .out = picture.out, .output = picture.output };
        }
        return null;
    }

    pub fn suits(o: Open, list: []const Step, picture: Picture) bool {
        return list.len > 0 and o.step.open == list[0].open and (!o.step.raw or picture.guides != null) and std.meta.eql(o.size, picture.size) and std.meta.eql(o.out, picture.out);
    }

    pub fn close(o: Open, d: *gpu.Device) void {
        o.step.close(o.self, d);
        d.destroyTexture(o.output);
    }
};
