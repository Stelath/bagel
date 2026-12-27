//! The engine's CPU-only tests, run by `zig build test` at the engine root.

test {
    _ = @import("audio/air.zig");
    _ = @import("audio/birds.zig");
    _ = @import("audio/mixer.zig");
    _ = @import("audio/nature.zig");
    _ = @import("audio/shore.zig");
    _ = @import("math/math.zig");
    _ = @import("parts.zig");
    _ = @import("platform/input.zig");
    _ = @import("walker.zig");
    _ = @import("render/bakedlight.zig");
    _ = @import("render/between.zig");
    _ = @import("render/canopy.zig");
    _ = @import("render/clouds.zig");
    _ = @import("render/cull.zig");
    _ = @import("render/environment.zig");
    _ = @import("render/eyes.zig");
    _ = @import("render/falls.zig");
    _ = @import("render/flow.zig");
    _ = @import("render/gi.zig");
    _ = @import("render/glass.zig");
    _ = @import("render/grass.zig");
    _ = @import("render/panes.zig");
    _ = @import("render/marks.zig");
    _ = @import("render/grains.zig");
    _ = @import("render/pack.zig");
    _ = @import("render/lens.zig");
    _ = @import("render/liquid.zig");
    _ = @import("render/lod.zig");
    _ = @import("render/lookouts.zig");
    _ = @import("render/steady.zig");
    _ = @import("render/mesh.zig");
    _ = @import("render/rays.zig");
    _ = @import("render/renderer.zig");
    _ = @import("render/rooms.zig");
    _ = @import("render/shared.zig");
    _ = @import("render/sky.zig");
    _ = @import("render/taa.zig");
    _ = @import("render/shadow.zig");
    _ = @import("render/terrain.zig");
    _ = @import("render/water.zig");
    _ = @import("render/sea.zig");
    _ = @import("render/wind.zig");
    _ = @import("world/world.zig");
    _ = @import("world/scatter.zig");
}
