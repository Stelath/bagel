//! The renderer's parts that a game can hand to a package, and what it is told to do when two packages want the same
//! one. Only the build reads this (`addGame` in build.zig): the choice becomes a line of each shader's source, so a frame
//! never makes it.
const std = @import("std");

pub const Part = enum {
    /// How a material answers light: a struct that conforms to `ISurface` in shaders/lighting.slang.
    surface,
    /// What lies between a surface and the camera, as haze, fog and shafts of light: one that conforms to `IAir` there.
    air,
};

pub const Package = struct {
    part: Part,
    /// The struct in `module` that does the part.
    name: []const u8,
    /// The Slang file's name without `.slang`.
    module: []const u8,
    /// The game's own file; null for one of the engine's, in shaders/.
    file: ?std.Build.LazyPath = null,
};

/// What becomes of a part when more than one of a game's packages does it. Without a word from the game, the build stops.
pub const Clashes = struct {
    /// `last` takes the last in the game's list.
    surface: enum { refuse, last } = .refuse,
    /// `stack` keeps them all, each in front of the one before it in the list.
    air: enum { refuse, last, stack } = .refuse,
};

pub const realistic: Package = .{ .part = .surface, .name = "Realistic", .module = "realistic" };
pub const haze: Package = .{ .part = .air, .name = "Haze", .module = "haze" };
/// Light in two flat bands, as a cartoon's.
pub const cel: Package = .{ .part = .surface, .name = "Cel", .module = "cel" };

/// The first two of `use` that do the same part where the game has not said what that should mean.
pub fn clash(use: []const Package, clashes: Clashes) ?[2]Package {
    for (use, 0..) |a, i| for (use[i + 1 ..]) |b| {
        if (a.part != b.part) continue;
        const refused = switch (a.part) {
            .surface => clashes.surface == .refuse,
            .air => clashes.air == .refuse,
        };
        if (refused) return .{ a, b };
    };
    return null;
}

/// The Slang module `parts`, which gives shaders/shading.slang the parts of a game that uses `use`: the engine's own
/// where no package does one. Asserts that nothing clashes.
pub fn source(arena: std.mem.Allocator, use: []const Package, clashes: Clashes) ![]const u8 {
    std.debug.assert(clash(use, clashes) == null);
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    try w.writeAll("import lighting;\n");
    for (use) |p| try w.print("import {s};\n", .{p.module});
    for ([_]Package{ realistic, haze }) |own| {
        var does: ?[]const u8 = null;
        for (use) |p| if (p.part == own.part) {
            const stack = p.part == .air and clashes.air == .stack;
            does = if (does != null and stack) try std.fmt.allocPrint(arena, "Stacked<{s}, {s}>", .{ does.?, p.name }) else p.name;
        };
        if (does == null) try w.print("import {s};\n", .{own.module});
        try w.print("typealias {s} = {s};\n", .{ switch (own.part) {
            .surface => "SurfacePart",
            .air => "AirPart",
        }, does orelse own.name });
    }
    return out.written();
}

test "a game's parts are the engine's until a package does one" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fog: Package = .{ .part = .air, .name = "Fog", .module = "fog" };
    try expectParts(&arena, "Realistic", "Haze", &.{}, .{});
    try expectParts(&arena, "Cel", "Haze", &.{cel}, .{});
    try expectParts(&arena, "Cel", "Fog", &.{ cel, fog }, .{});
}

test "two packages for one part need the game's word" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fog: Package = .{ .part = .air, .name = "Fog", .module = "fog" };
    const two = clash(&.{ cel, haze, fog }, .{ .surface = .last }).?;
    try std.testing.expectEqualStrings("Haze", two[0].name);
    try std.testing.expectEqualStrings("Fog", two[1].name);
    try std.testing.expect(clash(&.{ realistic, cel }, .{ .air = .stack }) != null);
    try expectParts(&arena, "Realistic", "Fog", &.{ haze, fog }, .{ .air = .last });
    try expectParts(&arena, "Realistic", "Stacked<Stacked<Haze, Fog>, Haze>", &.{ haze, fog, haze }, .{ .air = .stack });
    try expectParts(&arena, "Cel", "Haze", &.{ realistic, cel }, .{ .surface = .last });
}

fn expectParts(arena: *std.heap.ArenaAllocator, surface: []const u8, air: []const u8, use: []const Package, clashes: Clashes) !void {
    try std.testing.expectEqual(null, clash(use, clashes));
    const text = try source(arena.allocator(), use, clashes);
    try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.allocPrint(arena.allocator(), "typealias SurfacePart = {s};\n", .{surface})) != null);
    try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.allocPrint(arena.allocator(), "typealias AirPart = {s};\n", .{air})) != null);
}
