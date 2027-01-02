# Research and inspection for simulation, modeling and rendering

Start with what the result must show or do, at what scale and under what conditions. Use every section that applies. A moving, textured model may need all three. For a new build, use a simple first version as the baseline.

## 1. Research the problem before choosing a method

Search by the phenomenon, failure and technical term. Read the methods, figures, validation and limitations of foundational and recent papers. Follow citations from SIGGRAPH, Eurographics, [graphics preprints](https://arxiv.org/list/cs.GR/recent) and the relevant scientific field. Compare approaches in production talks, official manuals, technical breakdowns and published implementations.

| Job | Papers to read | What to investigate in comparable systems |
| --- | --- | --- |
| Simulation | Physics of the phenomenon, experimental measurements, numerical simulation and computer graphics | How the system represents state, advances time, handles boundaries and turns state into visible detail. For water, compare [Wētā FX publications](https://www.wetafx.co.nz/research-and-tech/key-publications), [Blender's fluid integration](https://github.com/blender/blender/tree/main/intern/mantaflow), [Houdini liquids](https://www.sidefx.com/docs/houdini/fluid/liquids.html) and other production solvers at the relevant scale. |
| Modeling and procedural generation | Geometric modeling, reconstruction, synthesis, deformation and studies of the actual subject | Find generators for the same class of object. Study how they control proportions, connections, variation and fine structure. Examples include [MetaHuman](https://dev.epicgames.com/documentation/en-us/metahuman/metahuman-documentation) for people and [SpeedTree](https://docs.unity.com/en-us/speedtree-modeler/10/generator-types) for plants. |
| Rendering and materials | Physics and optics, measured material response, computer graphics papers on light transport, sampling and reconstruction | Compare the relevant stages in [Blender Cycles](https://github.com/blender/blender/tree/main/intern/cycles), Wētā FX, [Houdini](https://www.sidefx.com/docs/houdini/), [Cinema 4D with Redshift](https://help.maxon.net/c4d/en-us/Content/html/Intro%2Bto%2BAOVs.html) and [Unreal Engine](https://dev.epicgames.com/documentation/en-us/unreal-engine/path-tracer-in-unreal-engine). Trace which inputs, approximations and costs account for the result. |

Select the approach that fits the requested fidelity, scale and compute budget. Record the source links, the idea worth testing, its assumptions and one result that would disprove your explanation. Distinguish documented methods from guesses about proprietary tools. Reuse earlier research across iterations and look further when it no longer explains the evidence.

## 2. Build a reference set

- **Actively find and inspect real photographs.** For every simulation and modeling subject, start with [Wikimedia Commons media search](https://commons.wikimedia.org/wiki/Special:MediaSearch) and browse [quality images by subject](https://commons.wikimedia.org/wiki/Category:Quality_images_by_subject). Search alternate names, parts, materials, states and environments. Aim for dozens of independent, high-resolution examples when available. Supplement with museum collections, scientific archives, scans and other documented sources.
- **Cover variation.** Include whole subjects and details, several angles, scale cues, different lighting and both ordinary and extreme states. For motion, also collect real sequences with known timing or measured trajectories. For rendering, seek photographs in comparable light and a converged reference render of the same scene when possible. For invented subjects, study real analogues of the parts and preserve the intended style.
- **Separate tuning from verification.** Group by source, subject and event. Reserve entire groups for the final check, including unfamiliar conditions. Crops, adjacent frames and alternate edits of one capture belong together. Keep the source page, creator, [license](https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia) and known capture conditions with each reference. Keep reference files outside the repository.

## 3. Make the comparison measurable

Pick one visible fault or physical error. Predict which measurement should change, by how much given the references, and what should remain stable. Save the revision, settings, seed, units, camera, lighting, resolution, clock and warm-up needed to repeat it. Change one cause at a time.

**Generate and inspect a heatmap for each comparison.** Use existing diagnostics or a small OpenCV or NumPy analysis. Match viewpoint, scale, pose and time before subtracting corresponding samples. For different specimens or chaotic motion, compare distributions, regional statistics or time averages in equivalent coordinates. Never subtract unrelated photographs pixel by pixel.

Keep units, color scales, exposure and tone curves fixed across variants. Center signed errors on zero. Mask invalid or hidden samples and report how much was measured. Check a new diagnostic against an unchanged input and a known defect, such as a shift of three pixels. Show the worst region at original resolution alongside a typical one.

### Simulation

- **State.** Map a quantity such as density, velocity, strain, contact penetration or constraint error. Compare it with measurements or a known solution at the same simulated time. Check conservation where applicable, accounting for sources and sinks. For solver changes, refine the time step and spatial resolution separately to see which errors shrink.
- **Motion.** Compute [dense optical flow](https://docs.opencv.org/4.13.0/d4/dee/tutorial_optical_flow.html) between consecutive frames. Show direction as hue and speed as brightness with a fixed pixels-per-frame scale. Account for camera motion. Where features follow the material, project simulated displacement through the camera and heatmap the difference from observed flow.
- **Stability.** Warp one frame toward the next using flow. Map the remaining differences and inspect spikes in a strip of consecutive frames. Exclude occlusions and unreliable matches. Reflections, transparency and lighting changes can move independently of the material. Use solver state or tracked markers to verify physical motion.

### Modeling and textures

- **Form.** Compare aligned silhouettes from several angles. Color missing and excess areas differently. Use a [distance transform](https://docs.opencv.org/4.13.0/d7/d1b/group__imgproc__misc.html) to map distances between outlines in both directions. With corresponding 3D data, map surface distance in world units and normal error in degrees. Check gaps, intersections and attachments in depth or cross-section.
- **Surface.** Hold geometry fixed and swap materials, then inspect the shape under neutral shading that preserves cutouts. Map UV stretch, texel density, seams or roughness errors as appropriate. Follow the same detail from source maps through displacement, baking and filtering to the final image.
- **Variation.** Test multiple seeds, proportions, poses and viewing distances. Compare the spread of measurements across generated and real examples. Check moving joints for slip, separation or collapse.

### Rendering

- **Light.** Compare matched scene-linear images before display processing. Map signed luminance and color differences. Inspect depth, normals, albedo, direct and indirect light or individual contributions to locate the first pass where the error appears.
- **Volumes and transparent effects.** Compare density, transmittance and final brightness separately. Render the effect on and off with other inputs fixed. The signed difference also reveals its influence on nearby surfaces. Repeat noisy pairs and check that the change exceeds sampling noise.
- **Time.** Try a still camera, motion and a stop. Stack one scanline over time to expose jumps or trails. Compare sharp frames with the final filtering and shutter at matching instants.

## 4. Verify the change

Make one labeled sheet with the reference, baseline, revision, heatmap, crops and measured values. For motion include consecutive frames around the event and watch the clip at speed. Check the final output at its intended size. Inspect one revised sheet per hypothesis. After two rounds without visible or measurable progress, revisit the cause and research.

Run the relevant tests and check reserved cases without retuning. Accept the change when the target improves and the behaviors you meant to preserve hold. If the metric improves while the visible defect remains, revisit the metric. Report the sources, reference coverage, capture settings, before and after measurements, remaining defects and evidence paths. If a reference, diagnostic or final run was unavailable, say which claim remains unverified.
