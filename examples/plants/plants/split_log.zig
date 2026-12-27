//! A length of a trunk split in two for the stove, the flat side up. `-Dage` and `-Dwilt` as for `cut_log`.

const plant = @import("plant");
const cut_log = @import("cut_log.zig");

pub const materials = cut_log.materials;

pub fn make(p: *plant.Plant) !void {
    _ = try cut_log.sawn(p);
    try cut_log.split(p);
}
