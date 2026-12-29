//! Pictures between two drawn ones, made by a package (src/steps.zig), the engine having none of its own. The tone pass then
//! draws the finished picture into a texture instead of onto the surface, the package makes from it, the last one, their depth
//! and their motion the picture half way between, and both are shown in the order they belong: the one between first, so what
//! was drawn is always shown half a frame late. An interface is drawn over both, after this.
//!
//! Frames so made look smoother but answer the player no sooner. Whoever counts them says how many were drawn.

const std = @import("std");
const gpu = @import("../gpu.zig");
const steps = @import("../steps.zig");

pub const Between = struct {
    /// The packages that may do it, the best first; one that cannot run is dropped. `App` sets it.
    packages: []const steps.Step = &.{},
    open: ?Open = null,
    copy: ?gpu.RenderPipeline = null,
    bend: ?gpu.RenderPipeline = null,

    const Open = struct {
        package: steps.Open,
        /// The finished picture.
        drawn: gpu.Texture,
        group: gpu.BindGroup,
        bent: ?struct { texture: gpu.Texture, group: gpu.BindGroup } = null,
    };

    /// Known when the game is built if it has no such package.
    pub fn wanted(self: *const Between) bool {
        return steps.between.len > 0 and self.packages.len > 0;
    }

    pub fn deinit(self: *Between, d: *gpu.Device) void {
        self.close(d);
    }

    fn close(self: *Between, d: *gpu.Device) void {
        if (steps.between.len == 0) return;
        const o = self.open orelse return;
        self.open = null;
        o.package.close(d);
        d.destroyTexture(o.drawn);
        if (o.bent) |b| d.destroyTexture(b.texture);
    }

    /// Where the tone pass is to draw: null for the surface. `picture` is this frame's, from `Taa.picture`; null for a frame that
    /// is drawn alone.
    pub fn target(self: *Between, d: *gpu.Device, frame: *gpu.Frame, picture: ?*steps.Picture) !?gpu.Texture {
        if (steps.between.len == 0) return null;
        const p = picture orelse {
            self.close(d);
            return null;
        };
        if (self.open) |o| if (!o.package.suits(self.packages, p.*)) self.close(d);
        if (self.open == null and self.packages.len > 0) {
            const format = d.colorFormat();
            const drawn = try d.createTexture(.{ .width = p.out[0], .height = p.out[1], .format = format, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
            p.color = drawn;
            const package = try steps.Open.first(&self.packages, d, frame, p, format) orelse {
                d.destroyTexture(drawn);
                std.log.info("no pictures between the drawn ones", .{});
                return null;
            };
            if (self.copy == null) self.copy = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/watercopy")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = format,
                .cull_mode = .none,
                .bindings = &.{.texture},
            });
            self.open = .{ .package = package, .drawn = drawn, .group = try d.createBindGroup(self.copy.?, &.{.{ .texture = drawn }}) };
            p.reset = true;
        }
        const o = self.open orelse return null;
        p.color = o.drawn;
        p.output = o.package.output;
        return o.drawn;
    }

    /// After the tone pass: makes the picture between and puts the drawn one on the surface. `lens` is the uniform of the glass
    /// that bent it, if one did.
    pub fn draw(self: *Between, d: *gpu.Device, frame: *gpu.Frame, picture: *steps.Picture, lens: ?gpu.Buffer) !void {
        if (steps.between.len == 0) return;
        const o = &self.open.?;
        if (lens) |uniform| {
            if (self.bend == null) self.bend = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/bent")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .bindings = &.{.uniform},
            });
            if (o.bent == null) o.bent = .{
                .texture = try d.createTexture(.{ .width = (picture.out[0] + 1) / 2, .height = (picture.out[1] + 1) / 2, .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }),
                .group = try d.createBindGroup(self.bend.?, &.{.{ .buffer = uniform }}),
            };
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = o.bent.?.texture } });
            pass.setPipeline(self.bend.?);
            pass.setBindGroup(o.bent.?.group);
            pass.draw(3, 1);
            pass.end();
            picture.bent = o.bent.?.texture;
        }
        try o.package.step.draw(o.package.self, frame, picture.*);
        var pass = frame.beginRenderPass(.{});
        pass.setPipeline(self.copy.?);
        pass.setBindGroup(o.group);
        pass.draw(3, 1);
        pass.end();
    }

    /// The picture between the last frame and this one, to be shown before this frame's own. Null if there is none.
    pub fn made(self: *const Between) ?gpu.Texture {
        return if (steps.between.len > 0) if (self.open) |o| o.package.output else null else null;
    }
};

/// When a drawn picture is shown after the made one before it, in a window: half a frame later. Times in nanoseconds.
///
/// shortcut: the game's own thread waits for it, so where the game's code takes more than half of a frame drawn pictures come
/// late and the made ones close behind them; show them from a thread of their own if such a game needs it.
pub const Pace = struct {
    last: ?u64 = null,

    /// A longer frame is a hitch, and what follows is not held back for it.
    const longest = 50 * std.time.ns_per_ms;

    /// `now` is when a frame was found drawn, and with it its made picture, which goes on the screen by itself; `waited`, if it was
    /// waited for. Otherwise it was done some time ago and is late already.
    pub fn due(self: *Pace, now: u64, waited: bool) u64 {
        const last = self.last;
        self.last = now;
        if (!waited) return now;
        return now + @min(now -| (last orelse now), longest) / 2;
    }
};

/// Shown times, in milliseconds, of a game whose code takes `cpu` a frame and the card `gpu`, in the order of `App.present`.
fn shownAt(comptime frames: usize, cpu: [frames]u64, gpu_ms: u64) [2 * frames]u64 {
    var pace: Pace = .{};
    var shown: [2 * frames]u64 = undefined;
    var done: [frames]u64 = undefined;
    var t: u64 = 0;
    for (0..frames) |n| {
        if (n >= 2) t = @max(t, done[n - 2]);
        t += cpu[n] * std.time.ns_per_ms;
        done[n] = @max(t, if (n > 0) done[n - 1] else 0) + gpu_ms * std.time.ns_per_ms;
        if (n > 0) {
            const waited = t < done[n - 1];
            t = @max(t, done[n - 1]);
            t = @max(t, pace.due(t, waited));
            shown[2 * n - 1] = t;
        }
        shown[2 * n] = @max(t, done[n]);
    }
    shown[2 * frames - 1] = std.math.maxInt(u64);
    return shown;
}

test "pictures are shown evenly, in order, and a late one at once" {
    const ms = std.time.ns_per_ms;
    // The card is the slower: 10 ms a frame, a picture every 5, and no frame drawn later than without.
    const even = shownAt(12, @splat(3), 10);
    for (even[4..22], even[5..23]) |a, b| try std.testing.expectEqual(5 * ms, b - a);
    // The game's code is the slower: nothing waits, so it still draws a frame every 12 ms.
    const slow = shownAt(12, @splat(12), 4);
    for (4..10) |n| try std.testing.expectEqual(12 * ms, slow[2 * n + 2] - slow[2 * n]);
    // A hitch of 300 ms in frame 5: in order, and even again three frames on.
    var cpu: [12]u64 = @splat(3);
    cpu[5] = 300;
    const hitch = shownAt(12, cpu, 10);
    for (hitch[0..22], hitch[1..23]) |a, b| try std.testing.expect(b >= a);
    for (hitch[16..22], hitch[17..23]) |a, b| try std.testing.expectEqual(5 * ms, b - a);
}
