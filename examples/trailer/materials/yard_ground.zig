const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const lerp = material.lerp;

pub const size = .{ 48, 48 };
pub const finish: material.Finish = .{ .specular = 0.3 };

const west = -32.0;
const south = 14.0;

const damp: material.Color = .{ 0.108, 0.044, 0.024 };
const bare: material.Color = .{ 0.168, 0.074, 0.040 };
const dust: material.Color = .{ 0.325, 0.166, 0.093 };

const Way = struct { from: [2]f32, over: [2]f32, to: [2]f32, wide: f32, pale: f32, deep: f32 = 0.004, rib: f32 = 0 };
const ways = [_]Way{
    .{ .from = .{ -21, 0.3 }, .over = .{ -13, 1.0 }, .to = .{ -3, 1.7 }, .wide = 0.25, .pale = 0.9, .deep = 0.008, .rib = 0.11 },
    .{ .from = .{ -20, 2.6 }, .over = .{ -12, 3.3 }, .to = .{ -2, 3.6 }, .wide = 0.25, .pale = 0.9, .deep = 0.008, .rib = 0.11 },
    .{ .from = .{ -1.3, -5 }, .over = .{ -1.9, 3 }, .to = .{ -2.6, 14 }, .wide = 0.24, .pale = 0.7, .deep = 0.005, .rib = 0.11 },
    .{ .from = .{ 0.7, -1 }, .over = .{ 0.1, 5 }, .to = .{ -0.8, 14 }, .wide = 0.22, .pale = 0.45, .rib = 0.11 },
    .{ .from = .{ -24, -6 }, .over = .{ -24.5, 2 }, .to = .{ -18, 9 }, .wide = 0.2, .pale = 0.5, .rib = 0.1 },
    .{ .from = .{ -15, 2 }, .over = .{ -14.6, 2.6 }, .to = .{ -13.9, 3.2 }, .wide = 0.07, .pale = 0.9 },
    .{ .from = .{ -11.8, -4.6 }, .over = .{ -10.4, -3.8 }, .to = .{ -9, -1 }, .wide = 0.09, .pale = 0.7 },
    .{ .from = .{ -24, 12 }, .over = .{ -2, 5.5 }, .to = .{ 16, 6.5 }, .wide = 0.3, .pale = 0.5 },
    .{ .from = .{ -32, -19.5 }, .over = .{ -10, -27 }, .to = .{ 16, -31 }, .wide = 0.9, .pale = 0.6 },
    .{ .from = .{ -32, -24 }, .over = .{ -10, -31 }, .to = .{ 8, -34 }, .wide = 0.7, .pale = 0.5 },
};

fn bump(x: f32) f32 {
    return @exp(-x * x);
}

pub fn make(m: material.Maker) !material.Surface {
    const sway: material.Bend = .{ .x = try m.noise(.{ .size = .{ 2.3, 2.9 }, .seed = 11, .octaves = 5, .gain = 0.55 }), .y = try m.noise(.{ .size = .{ 2.7, 2.1 }, .seed = 12, .octaves = 5, .gain = 0.55 }) };
    const far: material.Bend = .{ .x = try m.scale(sway.x, 0.75), .y = try m.scale(sway.y, 0.75) };
    const short: material.Bend = .{ .x = try m.scale(sway.x, 0.22), .y = try m.scale(sway.y, 0.22) };
    const broad = try m.bend(try m.noise(.{ .size = .{ 3.9, 3.3 }, .seed = 1, .octaves = 4, .gain = 0.55 }), far);
    const torn = try m.bend(try m.noise(.{ .size = .{ 0.47, 0.41 }, .seed = 2, .octaves = 4, .gain = 0.7 }), short);
    const drawn = try m.noise(.{ .size = .{ 0.16, 2.6 }, .seed = 3, .octaves = 4, .gain = 0.7 });
    const across = try m.bend(try m.noise(.{ .size = .{ 3.4, 0.24 }, .seed = 4, .octaves = 3, .gain = 0.7 }), far);
    const grain = try m.noise(.{ .size = .{ 0.06, 0.06 }, .seed = 5, .octaves = 2, .gain = 0.9 });
    const wet = try m.bend(try m.noise(.{ .size = .{ 2.1, 1.8 }, .seed = 6, .octaves = 4, .gain = 0.6 }), far);
    const strewn = try m.noise(.{ .size = .{ 1.1, 0.9 }, .seed = 7, .octaves = 4, .gain = 0.7 });
    for (strewn) |*s| s.* = 0.06 + 0.94 * smooth(-0.1, 1.9, s.*);
    const crumbs = try m.patches(.{ .density = 34, .size = .{ 0.11, 0.085 }, .smallest = 0.26, .fine = 3.2, .corners = 0.7, .where = strewn, .seed = 8 });

    const pale = try m.field();
    const cut = try m.field();
    @memset(pale, 0);
    @memset(cut, 0);
    var prng: std.Random.DefaultPrng = .init(5);
    const r = prng.random();
    for (ways) |w| stamp(m, w, pale, cut, torn);
    for (0..70) |k| {
        const from = [2]f32{ -32 + 48 * r.float(f32), -34 + 48 * r.float(f32) };
        const turn = std.math.tau * r.float(f32);
        const long = 3 + 11 * r.float(f32);
        const curl = (r.float(f32) - 0.5) * (if (k % 3 == 0) @as(f32, 3.4) else 1.2);
        const over = [2]f32{ from[0] + 0.5 * long * @cos(turn), from[1] + 0.5 * long * @sin(turn) };
        const to = [2]f32{ over[0] + 0.5 * long * @cos(turn + curl), over[1] + 0.5 * long * @sin(turn + curl) };
        stamp(m, .{ .from = from, .over = over, .to = to, .wide = if (k % 2 == 0) 0.05 + 0.04 * r.float(f32) else 0.12 + 0.1 * r.float(f32), .pale = lerp(@as(f32, -0.7), 0.9, r.float(f32)), .deep = 0.003 + 0.004 * r.float(f32), .rib = if (k % 2 == 0) 0.055 else 0.1 }, pale, cut, torn);
    }

    const out = try m.surface();
    for (out.height, out.color, out.roughness, 0..) |*h, *c, *q, i| {
        const at = m.place(i);
        const x = west + size[0] * at[0];
        const z = south - size[1] * at[1];
        const down = z + 7.3 - 0.11 * (x + 13.5);
        const bank = smooth(-22.4, -20.6, x) * smooth(-6.0, -8.2, x) * smooth(-1.2, 0, down) * smooth(9.2, 7.0, down);
        const fan = -14 + (x + 14) / (1 + 0.045 * @max(down, 0));
        const lines = m.sample(drawn, .{ fan / size[0], z / size[1] });
        const driven = smooth(-22, -17, x) * smooth(-2, 1, z) * smooth(4.6, 3.2, z);
        const lie = lerp(0.2 * lines + 0.4 * across[i], 1.0 * lines, bank);
        const apart = 0.5 * torn[i] + 0.25 * grain[i];
        var tone = 0.85 * broad[i] + apart + 0.55 * lie;
        tone += 0.35 * smooth(-18, -24, x) + 0.35 * smooth(1, 10, x) + 0.25 * driven + 0.5 * smooth(2.2, 0.4, down) * bank;
        tone -= 0.55 * smooth(-15, -12, x) * smooth(-3, -6, x) * smooth(3.8, 5.4, z) + 0.5 * smooth(-8.6, -6.6, x) * smooth(0.5, -2.2, x) * smooth(2, -2, z) * smooth(-16, -9, z);
        const pressed = pale[i];
        const dusty = std.math.clamp(0.06 + 0.60 * smooth(-1.1, 1.7, tone) + 0.14 * smooth(-0.15, 0.25, tone) + 0.60 * pressed, 0, 1);
        const soaked = smooth(0.1, 2.2, wet[i] - 0.5 * tone + 0.35 * apart) * (1 - 0.7 * bank) * (1 - 0.8 * @max(pressed, 0));
        var tint = mix(mix(bare, dust, dusty), damp, 0.6 * soaked);
        tint = shade(tint, 1 + 0.06 * grain[i] + 0.05 * torn[i]);
        h.* = 0.010 * broad[i] * (1 - bank) + 0.0045 * torn[i] + 0.0016 * grain[i] + lerp(0.003 * across[i], 0.0085 * lines, bank) + 0.004 * dusty + cut[i];
        const on = smooth(0, 0.014, crumbs.inside[i]);
        if (on > 0) {
            const half = crumbs.half[i];
            h.* += on * 0.9 * half * @sqrt(smooth(0, half, crumbs.inside[i]));
            tint = mix(tint, shade(mix(bare, dust, crumbs.id[i]), 0.72 + 0.4 * @mod(crumbs.id[i] * 31, 1)), on);
        }
        c.* = tint;
        q.* = 0.92;
    }
    const open = try m.openness(out.height, 0.09);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.45 + 0.55 * smooth(0.45, 0.97, o));
    return out;
}

fn stamp(m: material.Maker, w: Way, pale: material.Field, cut: material.Field, ragged: material.Field) void {
    const texel = m.texel();
    const reach = 2.2 * w.wide;
    const long = @sqrt(@reduce(.Add, sub(w.to, w.from) * sub(w.to, w.from))) * 1.15;
    const steps: usize = @intFromFloat(long / (0.6 * texel[0]));
    var way: f32 = 0;
    for (0..steps) |k| {
        const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
        const at = point(w, t);
        const ahead = sub(point(w, t + 0.01), point(w, t - 0.01));
        const far = @sqrt(@reduce(.Add, ahead * ahead));
        const side = @Vector(2, f32){ -ahead[1] / far, ahead[0] / far };
        way += far * 50 / @as(f32, @floatFromInt(steps));
        const ends = smooth(0, 0.08, t) * smooth(1, 0.92, t);
        var off: f32 = -reach;
        while (off <= reach) : (off += 0.6 * texel[0]) {
            const p = at + side * @as(@Vector(2, f32), @splat(off));
            const column: i64 = @intFromFloat(@floor((p[0] - west) / texel[0]));
            const row: i64 = @intFromFloat(@floor((p[1] - south + size[1]) / texel[1]));
            if (column < 0 or row < 0 or column >= m.side or row >= m.side) continue;
            const i = @as(usize, @intCast(row)) * m.side + @as(usize, @intCast(column));
            const d = @abs(off) / w.wide;
            const worn = smooth(-1.3, 0.3, ragged[i] + 0.9 - 0.8 * d * d);
            const inner = smooth(1.15, 0.85, d) * ends;
            const knob: f32 = if (w.rib == 0) 1 else smooth(-0.35, 0.35, @sin(std.math.tau * (way / w.rib + (if (off > 0) @as(f32, 0.5) else 0) + 0.8 * d)));
            const tone = w.pale * inner * worn * (0.62 + 0.38 * knob);
            if (@abs(tone) > @abs(pale[i])) pale[i] = tone;
            cut[i] = if (inner > 0.02) @min(cut[i], -w.deep * inner * (0.35 + 0.65 * knob)) else @max(cut[i], 0.5 * w.deep * ends * bump((d - 1.4) / 0.3));
        }
    }
}

fn sub(a: @Vector(2, f32), b: @Vector(2, f32)) @Vector(2, f32) {
    return a - b;
}

fn point(w: Way, t: f32) @Vector(2, f32) {
    const a: @Vector(2, f32) = w.from;
    const b: @Vector(2, f32) = w.over;
    const c: @Vector(2, f32) = w.to;
    const u: @Vector(2, f32) = @splat(1 - t);
    const v: @Vector(2, f32) = @splat(t);
    const two: @Vector(2, f32) = @splat(2);
    return u * u * a + two * u * v * b + v * v * c;
}
