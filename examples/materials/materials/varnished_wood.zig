//! Oak parquet in a herringbone, the amber depth of whose varnish is a tinted clear coat over it.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 1.2, 1.2 };
pub const finish: material.Finish = .{ .coat = 1, .coat_roughness = 0.12, .coat_tint = .{ 0.95, 0.80, 0.55 } };

pub fn make(m: material.Maker) !material.Surface {
    const blocks = try m.tiles(.{ .size = .{ 0.45, 0.075 }, .lay = .herringbone, .seed = 1 });
    // One grain for the blocks across and one for those down.
    const across = try grain(m, 0);
    const down = try grain(m, 1);
    const out = try m.surface();
    for (out.height, out.color, out.roughness, blocks.edge, blocks.id, blocks.tilt, blocks.down, 0..) |*h, *c, *r, edge, id, tilt, turned, i| {
        const g = if (turned > 0.5) down else across;
        // Year rings cut along the block: bands that bend with the grain, dense on their late side.
        const at = 3 * g.flow[i] + 4 * tilt + 40 * id;
        const ring = at - @floor(at);
        const late = smooth(0.35, 0.95, ring) * smooth(1, 0.96, ring);
        const pore = smooth(0.9, 1.5, g.pores[i]) * (1 - 0.6 * late);
        const block = smooth(0, 0.0014, edge);
        h.* = 0.0016 * block - 0.0002 * pore + 0.00006 * g.fibre[i];
        var wood = material.mix(.{ 0.44, 0.29, 0.16 }, .{ 0.24, 0.13, 0.06 }, 0.8 * late);
        wood = material.shade(wood, (0.7 + 0.6 * id) * (1 + 0.08 * g.fibre[i]) * (1 - 0.5 * pore));
        c.* = material.shade(wood, 0.15 + 0.85 * block);
        r.* = 0.6;
    }
    return out;
}

const Grain = struct { flow: material.Field, fibre: material.Field, pores: material.Field };

fn grain(m: material.Maker, comptime down: u32) !Grain {
    const along = struct {
        fn size(wide: f32, long: f32) [2]f32 {
            return if (down == 1) .{ wide, long } else .{ long, wide };
        }
    }.size;
    return .{
        .flow = try m.noise(.{ .size = along(0.12, 1.2), .seed = 2 + 10 * down, .octaves = 2 }),
        .fibre = try m.noise(.{ .size = along(0.0012, 0.08), .seed = 3 + 10 * down, .octaves = 3 }),
        .pores = try m.noise(.{ .size = along(0.0016, 0.02), .seed = 4 + 10 * down, .octaves = 2 }),
    };
}
