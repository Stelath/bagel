const std = @import("std");
const gpu = @import("../gpu.zig");

pub fn mipTexture(d: *gpu.Device, allocator: std.mem.Allocator, texels: []const u8, side: u32, texture_format: gpu.TextureFormat, shape: bool) !gpu.Texture {
    const levels = std.math.log2_int(u32, side) + 1;
    const texture = try d.createTexture(.{ .width = side, .height = side, .mip_levels = levels, .format = texture_format, .usage = .{ .sampled = true, .copy_dst = true } });
    const work = try allocator.dupe(u8, texels);
    defer allocator.free(work);
    const t = std.mem.bytesAsSlice([4]u8, work);
    var s: usize = side;
    for (0..levels) |level| {
        d.writeTexture(texture, @intCast(level), 0, work[0 .. s * s * 4]);
        const half = @max(1, s / 2);
        for (0..half) |y| for (0..half) |x| {
            var sum: [4]u32 = @splat(0);
            var top: u8 = 0;
            for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
                const src = t[@min(2 * y + dy, s - 1) * s + @min(2 * x + dx, s - 1)];
                inline for (0..4) |ch| sum[ch] += src[ch];
                top = @max(top, src[0]);
            };
            const out = &t[y * half + x];
            inline for (0..4) |ch| out[ch] = @intCast((sum[ch] + 2) / 4);
            if (shape) out[0] = top;
        };
        s = half;
    }
    return texture;
}
