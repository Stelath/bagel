const std = @import("std");
const gpu = @import("../gpu.zig");

pub const PictureGroups = struct {
    items: [4]?struct { texture: gpu.Texture, group: gpu.BindGroup } = @splat(null),
    next: usize = 0,

    pub fn get(self: *PictureGroups, d: *gpu.Device, pipeline: anytype, texture: gpu.Texture, resources: []const gpu.Resource) !gpu.BindGroup {
        for (self.items) |item| if (item) |i| if (std.meta.eql(i.texture, texture)) return i.group;
        const group = try d.createBindGroup(pipeline, resources);
        self.items[self.next] = .{ .texture = texture, .group = group };
        self.next = (self.next + 1) % self.items.len;
        return group;
    }
};
