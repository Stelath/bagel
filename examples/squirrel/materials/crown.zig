//! The four ages of leaf that are still on the trees, side by side for the crowns: oak_leaves.zig's green ones above, the
//! yellow ones below.

const material = @import("material");
const leaves = @import("oak_leaves.zig");

pub const size = .{ 2 * leaves.size[0], 2 * leaves.size[1] };

pub fn make(m: material.Maker) !material.Surface {
    const quarter: material.Maker = .{ .gpa = m.gpa, .side = m.side / 2, .size = leaves.size };
    var out = try m.surface();
    // Their meshes cut them out; one hole that none of them reaches tells the engine that these are a crown's leaves.
    out.opacity = try m.field();
    @memset(out.opacity.?, 1);
    out.opacity.?[0] = 0;
    inline for (0..4) |age| {
        const one = try leaves.paint(quarter, age);
        for (0..quarter.side) |y| for (0..quarter.side) |x| {
            const from = y * quarter.side + x;
            const to = (y + quarter.side * (age / 2)) * m.side + x + quarter.side * (age % 2);
            out.height[to] = one.height[from];
            out.roughness[to] = one.roughness[from];
            // The engine's own leaves let through about half of what these do.
            out.color[to] = material.shade(one.color[from], 1.8);
        };
    }
    return out;
}
