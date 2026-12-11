# lenore-scene

Most of what a renderer decides each frame is arithmetic, not graphics: where the camera is, which boxes are in view, in what order blended surfaces must be drawn, where the sun's shadow maps stand, what colour the sky is at this hour, how bright the frame should be exposed. Inside a renderer, that arithmetic can only be tested by rendering and looking. `lenore-scene` holds it apart from any graphics API, so every piece of it is tested on the host against hand-worked cases. Where a shader carries the same arithmetic, the host version is the reference the shader is checked against.

It is part of [Lenore](https://github.com/lenore-engine/lenore). It has no device, no handles and no graphics API. Its one sibling is `lenore-resources`, and its one other dependency is zmath.

---

## What a frame asks it

| Question | Answer |
| --- | --- |
| Where is the view taken from? | `Camera`: an authored pose and a projection. The matrices are recomputed each frame and never cached, so nothing can go stale |
| What can it see? | `Frustum`, `worldAabb`, culling over placed bounds |
| In what order are draws recorded? | `orderDraws`: blended surfaces back to front over the opaque ones, as compositing requires. Stable, in place, with no allocator |
| Which draws share one call? | `DrawBatches`: adjacent draws with identical GPU state coalesce. Visible batches form a prefix, so a pass records that prefix |
| What is under the pointer? | `picking`: a ray built on the CPU from the pointer, never read back from depth |
| Where do the shadows go? | sun cascades around the camera, the perspective views of point and spot light shadows, and which lights get layers when there are fewer layers than lights |
| How bright is the frame? | `Photocell` decides which part of the picture votes, `Iris` how fast the exposure follows |

Picking is a good example of why the CPU answer is preferred. A depth readback needs transfer usage on the depth image, a staging copy and a fence wait. It answers for a frame that has already been presented, not the one under the cursor, and it still cannot say which object a pixel belongs to without a second target of identifiers. A ray against placed boxes has none of those problems.

---

## Sky and time of day

`DayLight` resolves the time of day on the CPU once a frame, from where the sun and the moon stand. The result is the one directional light that shades and casts shadows, the two colours of the ambient hemisphere, the sky's gradient and the fog. The frame reads a handful of colours and does no time-of-day work of its own.

Behind it are the host halves of the sky:

- **Atmosphere**: Hillaire's technique (EGSR 2020), ported from Epic's MIT reference. It gives the sun's colour at the ground and the sky's radiance and irradiance, and it is the reference a device test holds the GPU's sky cube against.
- **Clouds**: the low layer's weather and noise maps after Schneider's *Horizon Zero Dawn* cloudscapes, and the high sheet.
- **Stars and the moon**: the star field and the moon's glow baked into tables once, instead of summed per pixel.

---

## Host halves of GPU techniques

Several modules are the CPU side of something a shader does. They hold what the shader needs as input, and the same arithmetic the shader performs as a reference for testing:

| File | Technique |
| --- | --- |
| `ambient_occlusion` | screen-space AO; reconstruction constants read off the projection matrix the frame actually draws with |
| `screen_shadow` | Bend Studio's screen-space shadows dispatch builder (Apache-2.0) |
| `probe_grid` | indirect-light probes: placement, ray directions, second-order spherical harmonics and octahedral distance maps |
| `split_sum` | the split-sum BRDF table, built once instead of shipped |
| `jitter` | the Halton (2, 3) sub-pixel sequence for temporal passes |
| `texel_snap` | an orthographic camera held on its texel grid, so pixel art does not crawl when the camera pans |
| `fog_volume` | local fog boxes; a room without one costs nothing |

The conventions are stated once and kept everywhere: zmath's row vectors, so clip space is `mul(position, view_proj)`, and Vulkan's depth range of 0 to 1.

---

## Building

Zig 0.17.1. No C dependency.

```sh
zig build test
```

As a dependency:

```sh
zig fetch --save git+https://github.com/lenore-engine/lenore-scene
```

```zig
const scene = b.dependency("lenore_scene", .{ .target = target, .optimize = optimize });
module.addImport("lenore-scene", scene.module("lenore-scene"));
```

## Licence

BSD-3-Clause; see [`LICENSE`](LICENSE). The screen-space shadow dispatch builder is a port of Bend Studio's code under Apache-2.0 ([`LICENSE-APACHE-2.0`](LICENSE-APACHE-2.0)), and the atmosphere a port of Epic Games' reference under MIT; see [`NOTICE.md`](NOTICE.md).
