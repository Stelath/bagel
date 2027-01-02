const material = @import("material");
const deck = @import("cloud_deck.zig");

pub const size = deck.size;
pub const finish: material.Finish = .{ .glow = .{ 320, 100, 15 }, .specular = 0 };

pub fn make(m: material.Maker) !material.Surface {
    return deck.lit(m, .{ .near = 0.016, .from = 0.37, .to = 0.65, .rim = 0.3, .rough = 0.24, .tone = .{ 1, 1, 0.72 } });
}
