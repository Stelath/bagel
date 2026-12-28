//! What stands behind an `InstanceId`: the places of the instances a game adds and takes away one by one.
const std = @import("std");
const shared = @import("render/shared.zig");

pub const Slot = struct {
    mesh: u32,
    /// Its place among the renderer's instances of its kind of mesh, null once `trimmed` took that away.
    index: ?usize,
    /// Its mesh is one of triangles alone, which has instances of its own.
    plain: bool = false,
    previous: shared.Instance,
    current: shared.Instance,
    generation: u32 = 1,
    active: bool = true,
    /// Its mesh is gone too.
    free: bool = false,
};

/// How many of the `count` instances of baked meshes are left once those at the end that nobody uses any more are taken off:
/// what a larger scene left behind is otherwise walked every frame.
/// shortcut: of slots used again out of order it may take a few calls to find all, bring them in order if that ever matters.
pub fn trimmed(slots: []Slot, count: usize) usize {
    var left = count;
    var i = slots.len;
    while (i > 0) {
        i -= 1;
        const slot = &slots[i];
        if (slot.active or slot.plain or slot.index == null or slot.index.? + 1 != left) continue;
        slot.index = null;
        left -= 1;
    }
    return left;
}

test trimmed {
    const still: shared.Instance = .{ .position = @splat(0), .scale = 0, .rotation = .{ 0, 0, 0, 1 } };
    const one: Slot = .{ .mesh = 0, .index = 0, .previous = still, .current = still };
    // A batch of three first, which nobody may take off; then five, the third of them alive, and a plain one between.
    var slots: [6]Slot = @splat(one);
    for (&slots, [_]usize{ 3, 4, 5, 7, 6, 7 }) |*slot, index| slot.* = .{ .mesh = 0, .index = index, .active = index == 5, .previous = still, .current = still };
    slots[3].plain = true;
    try std.testing.expectEqual(6, trimmed(&slots, 8));
    try std.testing.expectEqual(null, slots[4].index);
    try std.testing.expectEqual(null, slots[5].index);
    try std.testing.expectEqual(7, slots[3].index);
    try std.testing.expectEqual(6, trimmed(&slots, 6));
    slots[2].active = false;
    try std.testing.expectEqual(3, trimmed(&slots, 6));
    try std.testing.expectEqual(3, trimmed(&slots, 3));
}

test "a scene that goes and one that comes within one frame" {
    const still: shared.Instance = .{ .position = @splat(0), .scale = 0, .rotation = .{ 0, 0, 0, 1 } };
    var slots: [4]Slot = undefined;
    for (&slots, 0..) |*slot, i| slot.* = .{ .mesh = 0, .index = i, .active = i == 3, .previous = still, .current = still };
    // With the new scene's already behind them, the old one's places stay: hence `App.addInstance` looks through them first.
    try std.testing.expectEqual(4, trimmed(&slots, 4));
    try std.testing.expectEqual(0, trimmed(slots[0..3], 3));
}
