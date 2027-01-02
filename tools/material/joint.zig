const std = @import("std");
const field = @import("field.zig");
const random = @import("noise.zig");
const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;
const unit = random.unit;
const scramble = random.scramble;

pub const JointShape = struct {
    size: [2]f32,
    seed: u32,
    breaks: u32 = 4,
    whole: f32 = 0.25,
    lean: f32 = 0.25,
    bend: ?field.Bend = null,
};

pub const Joints = struct {
    edge: Field,
    open: Field,
    id: Field,
    out: Field,
};

pub fn joints(m: Maker, j: JointShape) !Joints {
    const made: Joints = .{ .edge = try m.field(), .open = try m.field(), .id = try m.field(), .out = try m.field() };
    const columns = random.repeats(m.size[0], j.size[0]);
    const rows = random.repeats(m.size[1], j.size[1]);
    const size = [2]f32{ m.size[0] / @as(f32, @floatFromInt(columns)), m.size[1] / @as(f32, @floatFromInt(rows)) };
    for (0..m.side) |y| for (0..m.side) |x| {
        const i = y * m.side + x;
        var p = [2]f32{ random.at(x, m.side, columns), random.at(y, m.side, rows) };
        if (j.bend) |b| {
            p[0] += b.x[i] / size[0];
            p[1] += b.y[i] / size[1];
        }
        var near: Near = .{};
        var column = @floor(p[0]);
        const down = random.at(y, m.side, 1);
        if (p[0] < upright(column, columns, j, down)[0]) column -= 1 else if (p[0] >= upright(column + 1, columns, j, down)[0]) column += 1;
        const left, const left_key, const left_middle = upright(column, columns, j, down);
        const right, const right_key, const right_middle = upright(column + 1, columns, j, down);
        var a = (p[0] - left) / (right - left);
        var wide = (right - left) * size[0];
        var middle = [2]f32{ (right_middle - left_middle) * size[0], 0 };
        near.joint(a * wide, left_key);
        near.joint((1 - a) * wide, right_key);
        const steep = @min(j.lean * middle[0] / size[1], 0.28);
        var row = @floor(p[1]);
        if (p[1] < level(left_key, row, rows, steep, a)[0]) row -= 1 else if (p[1] >= level(left_key, row + 1, rows, steep, a)[0]) row += 1;
        const top, const top_key = level(left_key, row, rows, steep, a);
        const bottom, const bottom_key = level(left_key, row + 1, rows, steep, a);
        var b = (p[1] - top) / (bottom - top);
        var tall = (bottom - top) * size[1];
        middle[1] = (level(left_key, row + 1, rows, 0, 0)[0] - level(left_key, row, rows, 0, 0)[0]) * size[1];
        near.joint(b * tall, top_key);
        near.joint((1 - b) * tall, bottom_key);

        var key = scramble(top_key +% 1);
        var out = stands(key, a, b, middle);
        for (0..j.breaks) |_| {
            if (unit(scramble(key +% 11)) < j.whole) break;
            const across = middle[0] > middle[1];
            const long, const at, const along = if (across) .{ &wide, &a, b } else .{ &tall, &b, a };
            const slant = std.math.clamp(j.lean * (2 * unit(scramble(key +% 13)) - 1) * @min(middle[0], middle[1]) / @max(middle[0], middle[1]), -0.3, 0.3);
            const half = 0.5 + 0.3 * (unit(scramble(key +% 12)) - 0.5);
            const joint = half + slant * (along - 0.5);
            near.joint(@abs(at.* - joint) * long.*, scramble(key +% 14));
            const second = at.* >= joint;
            at.* = if (second) (at.* - joint) / (1 - joint) else at.* / joint;
            long.* *= if (second) 1 - joint else joint;
            middle[@intFromBool(!across)] *= if (second) 1 - half else half;
            key = scramble(key *% 2 +% @intFromBool(second) +% 15);
            out += stands(key, a, b, middle);
        }
        made.edge[i] = near.metres;
        made.open[i] = std.math.pow(f32, unit(near.key), 3);
        made.id[i] = unit(scramble(key +% 3));
        made.out[i] = out;
    };
    return made;
}

const Near = struct {
    metres: f32 = std.math.inf(f32),
    key: u32 = 0,
    fn joint(n: *Near, metres: f32, key: u32) void {
        if (metres < n.metres) n.* = .{ .metres = metres, .key = key };
    }
};

fn upright(i: f32, columns: u32, j: JointShape, down: f32) struct { f32, u32, f32 } {
    const key = random.hash(random.wrap(i, columns), 0, j.seed);
    const sway = @sin(std.math.tau * (down + unit(scramble(key +% 2)))) + 0.4 * @sin(std.math.tau * (3 * down + unit(scramble(key +% 3))));
    const middle = i + 0.4 * (unit(key) - 0.5);
    return .{ middle + 0.4 * @min(j.lean, 0.5) * sway / 1.4, scramble(key +% 1), middle };
}

fn level(column: u32, j: f32, rows: u32, steep: f32, a: f32) struct { f32, u32 } {
    const key = random.hash(random.wrap(j, rows), 1, column);
    return .{ j + 0.4 * (unit(key) - 0.5) + steep * (2 * unit(scramble(key +% 2)) - 1) * (a - 0.5), scramble(key +% 1) };
}

fn stands(key: u32, a: f32, b: f32, sides: [2]f32) f32 {
    const r = [3]f32{ unit(scramble(key +% 4)) - 0.5, unit(scramble(key +% 5)) - 0.5, unit(scramble(key +% 6)) - 0.5 };
    return 0.5 * @min(sides[0], sides[1]) * (r[0] + r[1] * (a - 0.5) + r[2] * (b - 0.5));
}
