//! The same tape, dark, for a rim: the sun lies on it as one hard band.

const material = @import("material");
const mirror = @import("mirror_tape.zig");

pub const size = mirror.size;
/// Brushed across the rim: the sun spreads a third of the way round it and stays narrow across.
pub const finish: material.Finish = .{ .brushed = 0.56 };

pub fn make(m: material.Maker) !material.Surface {
    return mirror.taped(m, .{ 0.46, 0.48, 0.57 }, 0.25, 0.12);
}
