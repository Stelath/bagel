//! The same tape, dark, for a rim: rougher, so that the sun lies on it as a broad band.

const material = @import("material");
const mirror = @import("mirror_tape.zig");

pub const size = mirror.size;

pub fn make(m: material.Maker) !material.Surface {
    return mirror.taped(m, .{ 0.46, 0.48, 0.57 }, 0.3, 0.25);
}
