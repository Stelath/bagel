//! `cliff_rock` as it lies where it was blasted out not long ago: sharp, still greyer than the hill. Its layers hardly show: on a stone a metre long they look like the grain of wood.

const material = @import("material");
const rock = @import("cliff_rock.zig");

pub const size = rock.size;
pub const finish = rock.finish;

pub fn make(m: material.Maker) !material.Surface {
    const out = try rock.weathered(m, .{ .wet = 0.25, .lichen = 0.8, .moss = 0, .fresh = 1.2, .layers = 0.25 });
    for (out.color) |*c| c.* = material.mix(c.*, .{ 0.262, 0.243, 0.222 }, 0.30);
    return out;
}
