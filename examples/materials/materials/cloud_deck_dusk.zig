const material = @import("material");
const deck = @import("cloud_deck.zig");

pub const size = deck.size;
pub const finish: material.Finish = .{ .glow = .{ 400, 150, 45 }, .specular = 0 };

pub fn make(m: material.Maker) !material.Surface {
    return deck.lit(m, 0, 0.42, 0.95);
}
