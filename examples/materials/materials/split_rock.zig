//! `cliff_rock` as it lies where it was blasted out not long ago: pale, sharp, hardly weathered. Its layers hardly show: on a stone a metre long they look like the grain of wood.

const material = @import("material");
const rock = @import("cliff_rock.zig");

pub const size = rock.size;
pub const finish = rock.finish;

pub fn make(m: material.Maker) !material.Surface {
    const out = try rock.weathered(m, .{ .wet = 0.25, .lichen = 0.35, .moss = 0, .fresh = 1.2, .layers = 0.25 });
    for (out.color) |*c| c.* = material.mix(material.shade(c.*, 1.25), .{ 0.330, 0.300, 0.272 }, 0.40);
    return out;
}
