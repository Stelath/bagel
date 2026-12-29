//! The renderer's parts that a game can hand to a package, and what it is told to do when two packages want the same
//! one. Only the build reads this (`addGame` in build.zig): the choice becomes a line of each shader's source, so a frame
//! never makes it. The parts from `rebuild` on are chosen as the game starts instead (src/steps.zig).
const std = @import("std");

pub const Part = enum {
    /// How a material answers light: a struct that conforms to `ISurface` in shaders/lighting.slang.
    surface,
    /// What lies between a surface and the camera, as haze, fog and shafts of light: one that conforms to `IAir` there.
    air,
    /// What lights there are besides the sun: one that conforms to `ILights` there.
    lights,
    /// Where a material's textures are read: one that conforms to `ITextures` there.
    textures,
    /// What is seen where nothing stands in front: one that conforms to `ISky` there.
    sky,
    /// What makes the steady picture of the surface's size from the one drawn: a `Step` in Zig, in place of the engine's
    /// temporal anti-aliasing.
    rebuild,
    /// What makes pictures to show between two drawn ones: a `Step` in Zig. The engine has none of its own.
    between,

    /// Whether a line of the shaders' source chooses it.
    pub fn shades(part: Part) bool {
        return part != .rebuild and part != .between;
    }
};

pub const Gpu = enum { metal, vulkan, webgpu };

/// What a package's module is made for.
pub const Kit = struct { target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, gpu: Gpu };

pub const Package = struct {
    part: Part,
    /// The struct in `module` that does the part.
    name: []const u8,
    /// The Slang or Zig file's name without its extension.
    module: []const u8,
    /// The game's own file; null for one of the engine's, in shaders/.
    file: ?std.Build.LazyPath = null,
    /// For a `Step` that takes more than `file`, as a vendor's library does: its Zig module, or null where it cannot be built,
    /// because the system is another or the library is not there. Not called for the browser.
    make: ?*const fn (*std.Build, Kit) ?*std.Build.Module = null,
    /// Whether it leaves the light under skin to the renderer (src/render/skin.zig).
    spreads: bool = false,
    /// Whether it draws a whole planet: shaders/planet.slang's textures and `Environment.planet` are then bound for it.
    planet: bool = false,
    /// As its `Step.raw`: the game then gets the shaders that leave light its grain and draw the guides.
    raw: bool = false,
};

/// What becomes of a part when more than one of a game's packages does it. Without a word from the game, the build stops.
pub const Clashes = struct {
    /// `last` takes the last in the game's list.
    surface: enum { refuse, last } = .refuse,
    /// `stack` keeps them all, each in front of the one before it in the list.
    air: enum { refuse, last, stack } = .refuse,
    lights: enum { refuse, last } = .refuse,
    textures: enum { refuse, last } = .refuse,
    sky: enum { refuse, last } = .refuse,
    /// `first` takes the first in the game's list that runs on the graphics card there is.
    rebuild: enum { refuse, first } = .refuse,
    between: enum { refuse, first } = .refuse,
};

pub const realistic: Package = .{ .part = .surface, .name = "Realistic", .module = "realistic" };
pub const haze: Package = .{ .part = .air, .name = "Haze", .module = "haze" };
/// Dusty air in the boxes of `Environment.dust`, to stack on `haze`: shafts of sun, and motes in them.
pub const dust: Package = .{ .part = .air, .name = "Dusty", .module = "dust" };
pub const daylight: Package = .{ .part = .lights, .name = "Daylight", .module = "daylight" };
/// The lamps of `Environment.lamps`.
pub const lamps: Package = .{ .part = .lights, .name = "Lamps", .module = "lamps" };
/// Light in two flat bands, as a cartoon's.
pub const cel: Package = .{ .part = .surface, .name = "Cel", .module = "cel" };
/// `realistic` and, where a material's `Finish` asks for them, clear coats, cloth, skin, thin sheets and glow.
pub const layered: Package = .{ .part = .surface, .name = "LayeredRealistic", .module = "layered" };
/// `layered` and people: skin that light spreads under, over the picture as far as over the skin, and hair lit along itself.
pub const people: Package = .{ .part = .surface, .name = "RealisticPeople", .module = "people", .spreads = true };
pub const plain: Package = .{ .part = .textures, .name = "Plain", .module = "plain" };
/// Textures that do not show their repeat, where a material's `Finish.vary` asks for it.
pub const varied: Package = .{ .part = .textures, .name = "Varied", .module = "varied" };
/// The sky over flat land, with its weather.
pub const dome: Package = .{ .part = .sky, .name = "Dome", .module = "dome" };
/// `Environment.planet` from any height: its air, sea and clouds, down to the edge and past it.
pub const planet: Package = .{ .part = .sky, .name = "WholePlanet", .module = "planet", .planet = true };
pub const all = [_]Package{ realistic, haze, dust, daylight, lamps, cel, layered, people, plain, varied, dome, planet };

/// The first two of `use` that do the same part where the game has not said what that should mean.
pub fn clash(use: []const Package, clashes: Clashes) ?[2]Package {
    for (use, 0..) |a, i| for (use[i + 1 ..]) |b| {
        if (a.part != b.part) continue;
        const refused = switch (a.part) {
            .surface => clashes.surface == .refuse,
            .air => clashes.air == .refuse,
            .lights => clashes.lights == .refuse,
            .textures => clashes.textures == .refuse,
            .sky => clashes.sky == .refuse,
            .rebuild => clashes.rebuild == .refuse,
            .between => clashes.between == .refuse,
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
    for ([_]Package{ realistic, haze, daylight, plain, dome }) |own| {
        var does: ?[]const u8 = null;
        for (use) |p| if (p.part == own.part) {
            const stack = p.part == .air and clashes.air == .stack;
            does = if (does != null and stack) try std.fmt.allocPrint(arena, "Stacked<{s}, {s}>", .{ does.?, p.name }) else p.name;
        };
        if (does == null) try w.print("import {s};\n", .{own.module});
        try w.print("typealias {s} = {s};\n", .{ switch (own.part) {
            .surface => "SurfacePart",
            .air => "AirPart",
            .lights => "LightsPart",
            .textures => "TexturesPart",
            .sky => "SkyPart",
            .rebuild, .between => unreachable,
        }, does orelse own.name });
    }
    return out.written();
}

/// The Zig module `packages`, which gives src/steps.zig those of `use` that do a step.
pub fn steps(arena: std.mem.Allocator, use: []const Package) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    try w.writeAll("const Step = @import(\"bagel\").Step;\n");
    for ([_]Part{ .rebuild, .between }) |part| {
        try w.print("pub const {t}: []const Step = &.{{", .{part});
        for (use) |p| if (p.part == part) try w.print(" @import(\"{s}\").{f},", .{ p.module, std.zig.fmtId(p.name) });
        try w.writeAll(" };\n");
    }
    return out.written();
}

test "steps are listed for the engine" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const one: Package = .{ .part = .rebuild, .name = "sharp", .module = "vendor" };
    const two: Package = .{ .part = .rebuild, .name = "own", .module = "mine" };
    try std.testing.expect(clash(&.{ one, cel, two }, .{}) != null);
    try std.testing.expectEqual(null, clash(&.{ one, cel, two }, .{ .rebuild = .first }));
    const three: Package = .{ .part = .between, .name = "more", .module = "vendor" };
    try std.testing.expectEqual(null, clash(&.{ one, three }, .{}));
    try std.testing.expect(std.mem.endsWith(u8, try steps(arena.allocator(), &.{}), "pub const rebuild: []const Step = &.{ };\npub const between: []const Step = &.{ };\n"));
    try std.testing.expect(std.mem.endsWith(u8, try steps(arena.allocator(), &.{ one, cel, two, three }), "pub const rebuild: []const Step = &.{ @import(\"vendor\").sharp, @import(\"mine\").own, };\npub const between: []const Step = &.{ @import(\"vendor\").more, };\n"));
}

test "a game's parts are the engine's until a package does one" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fog: Package = .{ .part = .air, .name = "Fog", .module = "fog" };
    try expectParts(&arena, "Realistic", "Haze", &.{}, .{});
    try expectParts(&arena, "Cel", "Haze", &.{cel}, .{});
    try expectParts(&arena, "Cel", "Fog", &.{ cel, fog }, .{});
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{}, .{}), "typealias TexturesPart = Plain;\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{varied}, .{}), "typealias TexturesPart = Varied;\n") != null);
    try std.testing.expect(std.mem.endsWith(u8, try source(arena.allocator(), &.{}, .{}), "typealias SkyPart = Dome;\n"));
    try std.testing.expect(std.mem.endsWith(u8, try source(arena.allocator(), &.{planet}, .{}), "typealias SkyPart = WholePlanet;\n"));
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{}, .{}), "typealias LightsPart = Daylight;\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{lamps}, .{}), "typealias LightsPart = Lamps;\n") != null);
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
