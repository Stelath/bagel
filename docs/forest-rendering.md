# Forest rendering and validation

The desktop reference scene uses the 1 km × 1 km area from (−3450, −3000) to (−2450, −2000) in the surrounding 8192 m world. The sample owns placement, camera settings and environment presets. All effects and upscalers live in the engine. See the [build and launch instructions](../examples/forest/README.md#temporal-rendering).

## How the updated image is made

- Rocks with no canopy equivalent retain distance-appropriate triangle clusters. In the GPU mesh record a negative voxel switch marks a landmark, which bypasses both voxelization for display and the canopy handover. The same branch applies to both visibility passes and the CPU LOD model. The existing rock meshes follow contours and common tilted beds. Short local slope samples drive gullies and loose rock placement. Drainage still uses the connected world flow graph.
- The terrain bake carries some loose material along downhill paths. It limits accumulation and stops before the stream carve. The material shader uses a shared world-space bedding field on the terrain and opted-in mineral meshes, with weathering on exposed rocks and shaded bark. The near-ground relief search refines its first ray crossing. This offsets the apparent surface inside triangles. Outer silhouettes still require geometry.
- Each plant prototype uses connected pieces of its finest geometry. The runtime loader looks for nearby wood in 0.5 m cells and packs a supporting joint into the existing vertex stream. Rotation proceeds from the leaf to the twig to the limb, with a trunk bend and delayed gusts. Each tree sways in two crossed modes of nearly one frequency and its crown in three more, twigs and leaves each keep a beat of their own, and the push goes with the square of the gust, so no two trees move alike and a lull is still ([GPU Gems 3, chapter 6](https://developer.nvidia.com/gpugems/gpugems3/part-i-geometry/chapter-6-gpu-generated-procedural-wind-animations-trees), [DynamicTree](https://arxiv.org/abs/2510.22213), [Goldshmid et al.](https://arxiv.org/abs/2504.10584)). A stem never bends past 0.8 of its height. The grass also samples earlier wind pressure. Motion uses an analytic approximation to inertia. The inferred links can miss disconnected branches. The cached sun shadows are drawn in the rest pose, and what they fall on moves its lookup in the two nearest cascades by how far the wind moves the leaves above it. Each caster marks in its depth's lowest bit whether it gives way, so rocks, posts and dead trunks keep still shadows. The leaves themselves look up at rest. On an M1 Pro at 1080p High this takes 0.1 ms on open ground and 0.5 ms where most of the view is in tree shade.
- At load, four ground-level horizon values per map texel encode projected obstructions from terrain and porous crowns. The GI gather relights these directions using the live sky, increasing their contribution with distance. Water uses the same horizon and the canopy colour for offscreen reflections. These are diffuse approximations around the ground plane. They cannot reproduce the exact mirrored outline of an offscreen object.
- With GI and fog shadows active, a stratified sun march runs at half resolution, capped at 1024 × 640. Depth-aware interpolation weights the result by the length of the scattering path. It shares an atlas with filtered GI to stay within the WebGPU texture limit. The sky's light in the fog comes from the bounced light's volume; on cards with rays, where only the fog reads it, a ray up and one down from each probe and frame find it, so that it is dark between close trunks. GI filters irradiance before material shading, using normal, surface class, depth and log-luminance moments. The classification distinguishes foliage, grass, terrain and other surfaces.
- Camera-relative projection keeps detail near the eye. TAA stores up to 12 samples of local history age in the half-float exponent and logarithmic depth in the mantissa. Matched taps help with mixed coverage. Stationary edges can accumulate across jitter. Camera cuts clear the history. The subpixel depth test applies to this private history only. Scene depth remains reversed 32-bit float.
- Visibility, resolve and previous-frame reprojection share the same plant deformation. A sparse list of edited transforms supports rigid movement of clustered meshes and plain draw sets. Ordinary objects use the camera transform. The plain draw marker covers the first 2048 sets. Very distant voxel aggregates and water reflections still lack individual motion. The Metal backend rotates staging pages when small uploads fill the current page. Large uploads still use the synchronous path.
- MetalFX uses a dedicated temporal scaler, an 18-sample jitter sequence, reversed depth and the same HDR scene as TAA. The projection offset has the opposite sign from the sample location. The optional Vulkan integrations use FidelityFX and NGX. Unsupported device and SDK configurations retain the built-in path.

## Ground-level lighting and traversal

The forest opts into `app.setEffects(.{ .irradiance_volume = true })`. A 32 × 16 × 32 lattice covers the nearest 64 × 32 × 64 metres. At each world-anchored location the GPU gathers eight cones for each of six axis directions. The field updates as the voxel levels rebuild. It stores 98,304 float4s (1.5 MiB). Evaluate it with squared normal components, adding the opposite hemisphere for leaves. Trilinear weights are reduced behind a surface and at occupied probes or obstructed midpoints. This coarse visibility test may miss thin occluders. Confidence and a border fade retain the direct cone estimate where support is poor. Distant ground continues to use the terrain and canopy horizons.

The GI filter widens to a second ring in unstable regions and reduces history when the gathered lighting changes rapidly. Compare with `--without probes`, which also turns off those refinements. Fast keeps the cheaper cone path. The volume does not rely on a ray tracing API. The existing furnace test checks the volume in isotropic light.

The camera belongs to the forest sample. Ground movement projects heading onto the horizontal plane, compensates for slope and derives height from the same triangle split as terrain rendering. There is no rigid-body collision. The renderer stays independent of the sample. See the [camera controls and offline capture commands](../examples/forest/README.md#temporal-rendering).

## Leaf silhouettes and riverbanks

The reference conversion fits curved grids to individual leaves before expanding the USD prototypes. It uses eight triangles per leaf on the trees and twelve on hazel. A fitted patch follows the original leaf axes and retains the base as it scales. The colour texture carries measured opacity with a cutoff of 0.45. At full detail, the cutout defines the teeth and lobes. Palette-only conversion still uses geometry. Rebuild instructions and the fallback asset paths are in the [sample guide](../examples/forest/README.md#summer-reference-environment).

The reference world computes gravel from the signed distance to the channel, with wider bars in some stretches. Previously the conservative mask for underwater grass also covered the neighboring 4 m map cells. The visible gravel now tapers out by 3 m before interpolation. Riparian trees require at least 4.4 m of channel clearance and shrubs at least 3.15 m. Placement and the world verifier check the interpolated gravel weight too. The engine separately checks the water ribbon level for scattered ground cover and procedural blades. This is conservative in steep channels and does not simulate flooding.

### Woodland motion check

The same 960 × 540 High pan with 2.6 m/s wind gave 0.420% large luma changes before the new conversions. Masked leaves initially raised this to 0.685%. Reducing the random alpha threshold excursion to 18% on two-sided materials brought it to 0.526% with the new geometry. The calm result was 0.512%. The strafe test after 40 stopped frames gave 0.299% divergent samples and a 0.968 edge ratio. These are regression checks for the whole view. They include real motion and changes in canopy coverage.

## Earlier M1 Pro motion and frame pacing

These measurements predate the landscape, lighting volume and ground-cover changes above. The current camera route and assets differ.

ReleaseFast Metal at 1920 × 1080 output. Each benchmark draws three 300-frame offscreen views in succession, moving by `--move 0.014,0,-0.012,0.0012`. Rates include the initial uploads. The two High runs per upscaler were interleaved. The 0.60 and Fast runs are single observations.

| Preset | Reconstruction | Internal | Whole-run FPS | Woodland p50 / p95 | Worst across views |
| --- | --- | --- | --- | --- | --- |
| High | TAA | 1280 × 720 | 57.8, 56.9 | 17.76 / 21.86 ms | 725 ms |
| High | MetalFX | 1280 × 720 | 55.8, 54.1 | 17.63 / 21.72 ms | 1019 ms |
| High at 0.60 | TAA | 1152 × 648 | 61.3 | 16.05 / 20.33 ms | 1146 ms |
| Fast | TAA | 1280 × 720 | 58.7 | 15.44 / 19.49 ms | 1203 ms |

For a 60-frame High woodland pan with 2.6 m/s wind, yaw increased by 0.001 radians per frame. After tracking scene rays and skipping three startup frames, the fraction of samples changing by at least 12 display luma levels was 0.357% for the preceding TAA build, 0.347% for the revised TAA and 0.268% for MetalFX. Mean absolute changes were 0.723, 0.684 and 0.802 levels respectively. The comparison uses the same path and output size. Terrain and lighting changed along with reconstruction.

In the separate 960 × 540 strafe test described in the README, the first frame below 1% divergent samples came 31 frames after stopping with TAA and 24 with MetalFX. At frame 40 the ratios of horizontal gradients to the fixed control were 0.964 and 0.954. The test includes lighting adaptation and real vegetation movement. It cannot establish perceptual parity. The 60 Hz videos use fixed simulation steps. No preset demonstrated a sustained 60 FPS across all views.

## Regression checks

Run engine and forest tests with Zig 0.17.1. The forest smoke suite covers cluster culling, GI, wind bounds, wind reprojection, grass, water, terrain and the canopy. Check both backends and run the browser suite with and without compressed textures. The browser uses the smaller stand-in world. The SDK paths require device-specific checks outside the smoke fixture. Check feature-selection logs, resize, camera cuts, wind against the sky, the edge of the water and a close lateral strafe. Confirm that the distant shelf persists when the canopy handover changes.
