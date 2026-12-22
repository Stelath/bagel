//! The checks every generated world must pass, and numbers about it.

const std = @import("std");
const placement = @import("placement.zig");
const density = @import("density.zig");
const world_ = @import("world.zig");
const World = world_.World;

/// The exact tree count; every instance on the ground the CPU query gives, on ground no steeper than
/// its kind allows, and out of the water by its kind's margin.
pub fn verify(w: World) !void {
    const maps = w.densityMaps();
    var trees: usize = 0;
    for (w.placed.instances, w.placed.kinds) |inst, k| {
        trees += @intFromBool(k.isTree());
        if (inst.position[1] != w.ground.height(inst.position[0], inst.position[2])) return error.InstanceOffGround;
        const rule = placement.rules.get(k);
        if (w.ground.slope(inst.position[0], inst.position[2]) > rule.max_slope) {
            std.log.err("{t} at {any} exceeds maximum slope {d}", .{ k, inst.position, rule.max_slope });
            return error.InstanceTooSteep;
        }
        const edge = w.water.edge(inst.position[0], inst.position[2]);
        if (edge < rule.water) return error.InstanceInWater;
        if (w.reference and !placement.onBankSoil(maps, k, inst.position[0], inst.position[2], edge)) return error.PlantOnGravel;
    }
    if (trees != w.requested_trees) return error.WrongTreeCount;
}

pub fn report(gpa: std.mem.Allocator, out: *std.Io.Writer, w: World, written: world_.Written) !void {
    const g = w.ground;
    var lo = std.math.inf(f32);
    var hi = -std.math.inf(f32);
    var bins: [4]usize = @splat(0);
    for (0..g.n) |z| for (0..g.n) |x| {
        const v = g.h[z * g.n + x];
        lo = @min(lo, v);
        hi = @max(hi, v);
        const l = if (x == 0) x else x - 1;
        const r = if (x == g.n - 1) x else x + 1;
        const u = if (z == 0) z else z - 1;
        const d = if (z == g.n - 1) z else z + 1;
        const gx = (g.h[z * g.n + r] - g.h[z * g.n + l]) / (@as(f32, @floatFromInt(r - l)) * g.spacing);
        const gz = (g.h[d * g.n + x] - g.h[u * g.n + x]) / (@as(f32, @floatFromInt(d - u)) * g.spacing);
        const s = @sqrt(gx * gx + gz * gz);
        // tan 10, 25 and 40 degrees
        bins[if (s < 0.17633) 0 else if (s < 0.46631) 1 else if (s < 0.83910) 2 else 3] += 1;
    };
    const cells: f32 = @floatFromInt(g.n * g.n);
    try out.print("height {d:.2} to {d:.2} m; slope under 10 deg {d:.1}%, 10 to 25 {d:.1}%, 25 to 40 {d:.2}%, over 40 {d:.2}%\n", .{
        lo, hi, 100 * pct(bins[0], cells), 100 * pct(bins[1], cells), 100 * pct(bins[2], cells), 100 * pct(bins[3], cells),
    });

    var forest: usize = 0;
    const b = w.maps[@backingInt(density.Kind.broadleaf)];
    const c = w.maps[@backingInt(density.Kind.conifer)];
    for (b, c) |vb, vc| forest += @intFromBool(@as(u32, vb) + vc >= 128);
    try out.print("forest (tree density at least half) covers {d:.1}% of the world\n", .{100 * pct(forest, @floatFromInt(b.len))});

    var counts: [placement.kind_count]usize = @splat(0);
    for (w.placed.kinds) |k| counts[@backingInt(k)] += 1;
    try out.print("instances: oak {d}, beech {d}, conifer {d} ({d:.1}% of trees), shrub {d}, rock {d}; trees from {d} candidates, threshold {d:.3}\n", .{
        counts[0], counts[@backingInt(placement.Kind.beech)], counts[1], 100 * pct(counts[1], @floatFromInt(w.requested_trees)), counts[2], counts[3], w.placed.tree_candidates, w.placed.tree_threshold,
    });

    try out.print("birch {d}, pasture oak {d}, field beech {d}, alder {d}, dome {d}, layered {d}\n", .{ counts[@backingInt(placement.Kind.birch)], counts[@backingInt(placement.Kind.pasture_oak)], counts[@backingInt(placement.Kind.field_beech)], counts[@backingInt(placement.Kind.alder)], counts[@backingInt(placement.Kind.dome_tree)], counts[@backingInt(placement.Kind.layered_tree)] });
    try out.print("understory: {d} ferns, {d} stumps\n", .{ counts[@backingInt(placement.Kind.fern)], counts[@backingInt(placement.Kind.stump)] });
    const side = w.grid.side;
    const per = try gpa.alloc(u32, side * side);
    defer gpa.free(per);
    const k = placement.kind_count;
    for (per, 0..) |*p, i| p.* = w.grid.starts[(i + 1) * k] - w.grid.starts[i * k];
    std.mem.sortUnstable(u32, per, {}, std.sort.asc(u32));
    try out.print("regions: {d}, instances per region median {d}, densest {d} ({d} KB), emptiest {d}\n", .{
        side * side, per[per.len / 2], per[per.len - 1], (per[per.len - 1] * 32 + 64) / 1024, per[0],
    });
    var maps: usize = 0;
    for (written.maps) |m| maps += m;
    try out.print("bytes: index {d}, height {d}, maps {d} ({d} each), stream {d}, regions {d}; total {d:.1} MB\n", .{
        written.index,                                                                                           written.height, maps, written.maps[0], written.stream, written.regions,
        @as(f64, @floatFromInt(written.index + written.height + maps + written.stream + written.regions)) / 1e6,
    });
    if (w.canopy) |cm| {
        var covered: usize = 0;
        var top: u8 = 0;
        for (0..cm.shape.len / 4) |t| {
            covered += @intFromBool(cm.shape[4 * t + 1] >= 128);
            top = @max(top, cm.shape[4 * t]);
        }
        try out.print("canopy: {d} bytes; cover at least half over {d:.1}% of the world; highest crown top {d:.2} m\n", .{ written.canopy, 100 * pct(covered, @floatFromInt(cm.shape.len / 4)), @as(f32, @floatFromInt(top)) * @import("world_format").canopy_height_unit });
    }
    var points: usize = 0;
    for (w.stream.lines) |line| points += line.len;
    try out.print("stream: {d} lines, {d} points\n", .{ w.stream.lines.len, points });
    try out.print("sha256 {x}\n", .{written.digest});
}

fn pct(a: usize, total: f32) f32 {
    return @as(f32, @floatFromInt(a)) / total;
}
