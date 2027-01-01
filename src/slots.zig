const std = @import("std");
const shared = @import("render/shared.zig");

pub const Slot = struct {
    mesh: u32,
    index: ?usize,
    plain: bool = false,
    previous: shared.Instance,
    current: shared.Instance,
    generation: u32 = 1,
    active: bool = true,
    free: bool = false,
};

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
    try std.testing.expectEqual(4, trimmed(&slots, 4));
    try std.testing.expectEqual(0, trimmed(slots[0..3], 3));
}
