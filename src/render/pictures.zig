const std = @import("std");
const gpu = @import("../gpu.zig");

pub const Last = struct { colour: gpu.Texture, depth: gpu.Texture };

pub const Seen = struct { depth: gpu.Texture, ids: gpu.Texture };

pub const Scene = struct { colour: gpu.Texture, depth: gpu.Texture, flow: ?Flow = null };

pub const Flow = struct { texture: gpu.Texture, window: [4]f32 };

pub const Steady = struct { colour: gpu.Texture, depth: gpu.Texture, motion: ?gpu.Texture = null, worn: ?f32 = null };

pub const Cover = struct { depth: gpu.Texture };

pub const PictureGroups = struct {
    items: [4]?struct { picture: gpu.Texture, depth: ?gpu.Texture, group: gpu.BindGroup } = @splat(null),
    next: usize = 0,

    pub fn get(self: *PictureGroups, d: *gpu.Device, pipeline: anytype, picture: gpu.Texture, depth: ?gpu.Texture, resources: []const gpu.Resource) !gpu.BindGroup {
        for (self.items) |item| if (item) |i| if (std.meta.eql(i.picture, picture) and std.meta.eql(i.depth, depth)) return i.group;
        const group = try d.createBindGroup(pipeline, resources);
        self.items[self.next] = .{ .picture = picture, .depth = depth, .group = group };
        self.next = (self.next + 1) % self.items.len;
        return group;
    }
};
