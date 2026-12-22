# Local Liquid Glass shader patch

Based on liquid_glass_widgets 1.23.0 (license retained in LICENSE).

The root `pubspec.yaml` overrides the hosted package with this copy
(`dependency_overrides: liquid_glass_widgets: path:
third_party/liquid_glass_widgets`). The version is the one in this folder's
`pubspec.yaml` (1.23.0, unchanged). `example/` and `skills/` from the
published package are left out.

## Patches

### Clear glass and smooth refraction

In `liquid_glass_render_object.dart`, write the screen bounds to the
selected shader on paint. Stationary glass otherwise has no geometry
coordinates until its parent moves.

In `liquid_glass_render.glsl`, ease displacement into the existing reach
limit on narrow bars. Skip adaptive saturation and the diffuse face lift
for transparent clear bodies with neutral saturation. Keep rim lighting.

### Blended geometry shader compile time

`shaders/liquid_glass_geometry_blended.frag` calls `sceneSDF` five times (the
centre and four finite-difference taps), and upstream `sceneSDF` in
`shaders/sdf.glsl` wrote out one gradient call per shape slot. impellerc
inlines all of it, so the GLES 3 source in the compiled bundle was 930 KB
(14,671 lines). On an Adreno 610 (Redmi 23129RA5FL, driver V@0615.91) the
driver's compiler then held its global lock for about a minute on every
launch. `LiquidGlassWidgets.initialize` precompiles this program on the IO
thread, and HWUI's RenderThread and the main thread waited behind the same
lock, which MIUI reported as a hang and then as an ANR. The compiled program
exceeds the 64 KB per-entry limit of Android's single-file EGL blob cache,
so it was never stored and the compile repeated at every launch.

- `sceneSDF` walks slots 1 to `SCENE_SDF_SLOTS - 1` in a loop, with the same
  `TRACK_NEAR2` fold in the same order and the same early stop at `n`
  shapes. `SCENE_SDF_SLOTS` is 8 under `LGR_OPENGLES_CAP_SHAPES` and 16
  otherwise, matching upstream's slot caps. Indices are built from the loop
  counter, which GLSL ES 1.0 Appendix A allows for uniform arrays, and SkSL
  and glslang accept.
- The four taps in `main` share one loop body. `fragCoord + vec2(-d, 0.0)`
  equals upstream's `fragCoord - vec2(d, 0.0)` exactly in IEEE arithmetic.

The GLES 3 source is now 116 KB (2,022 lines) and the bundle 329 KB instead
of 2.85 MB. On the Redmi the IO thread no longer runs the compiler for
seconds at launch, and a screenshot of the glass tab bar matches one taken
with the upstream shader pixel for pixel.

### One program per shader asset

`FragmentProgram.fromAsset` caches a program only after it has been built.
`LiquidGlassWidgets.initialize` precaches the two premium shaders while the
first `MultiShaderBuilder`s mount and load them too, so every launch built
three programs each for `liquid_glass_render.frag` and
`liquid_glass_geometry_blended.frag`. Impeller keys a program's pipelines by
its asset, and registering a later program drops the earlier one's pipelines.
On OpenGL ES, render passes that already recorded those pipelines are encoded
later. When one of those passes reached a dropped pipeline, the raster thread
aborted with "Color attachment is too complicated for a legacy renderer". On
the Redmi, release builds crashed this way in about two of three launches,
within the first scroll.

`lib/src/engine/fragment_program_loader.dart` shares one in-flight load per
asset key. Every package call site of `FragmentProgram.fromAsset` now goes
through it.

### Offstage backdrop group membership

An `Offstage` subtree stays attached, so hiding premium glass does not call its
render object's `detach`. The backdrop group now removes offstage members and
their retained Pass-1 hoists before painting or resolving a sibling's sharing.
A deferred repaint lets the same retained render object rejoin when shown.

Host regression tests cover hiding, restoration and a visible sibling. On the
Adreno 610, settled full and compact production chrome at clarity 0.6 and 1.0
matches the baseline pixel for pixel. The matched performance run did not
establish an FPS improvement; no shader, blur, optical or animation parameter
was changed. See `docs/maintenance/liquid-glass-performance-2026-12-13.md` in the
application repository for measurements and limitations.

### Render shader variants for glass at rest

Adreno GPUs reserve registers for the most expensive branch of a program, taken
or not. `shaders/liquid_glass_render.frag` is now a wrapper around
`shaders/liquid_glass_render.glsl`, which two further assets compile without the
branches that plain glass never takes: `liquid_glass_render_rest.frag` (no
frost) and `liquid_glass_render_rest_frost.frag`. Formulas and the 27-uniform
layout are the same. `LiquidGlassRenderObject.restsAtFixedUniforms` picks the
variant on each paint and has to list every uniform fixed under `LGR_RESTING`.
Glass with a touch highlight, rim light, chromatic aberration, a lens warp or
another lens model draws with the full shader.

### Backdrop strip

Impeller copies the whole current render pass for each backdrop read. Glass over
a page is in the root pass, so a bottom bar copied the full screen each time.
`lib/src/renderer/glass_backdrop_strip.dart` draws the bar in a pass of its own,
as large as the bar, and starts it by drawing the page's retained layers again.

- Android only: partial repaint on other platforms cannot follow a layer that is
  drawn twice.
- Where a backdrop filter, image filter, shader mask or platform view of the page
  reaches into the strip, and always in debug builds, the strip starts from one
  read of the enclosing pass instead (`canReplayBackdrop`).
- Impeller merges equal blurs on a shared backdrop and crops them in screen
  coordinates, which is wrong in a pass with an origin of its own. Group members
  inside a strip therefore differ by 0.0025 in sigma, just above the engine's
  tolerance of 0.001 (`sigmaOffset` in `liquid_glass_layer.dart`).

## Changed Files

Compared against the pub.dev 1.23.0 package in the local pub cache:

- `shaders/sdf.glsl`
- `shaders/liquid_glass_geometry_blended.frag`
- `shaders/liquid_glass_render.frag`
- `shaders/liquid_glass_render.glsl` (new)
- `shaders/liquid_glass_render_rest.frag` (new)
- `shaders/liquid_glass_render_rest_frost.frag` (new)
- `pubspec.yaml`
- `lib/liquid_glass_setup.dart`
- `lib/liquid_glass_widgets.dart`
- `lib/src/engine/shaders.dart`
- `lib/src/engine/rendering/liquid_glass_render_object.dart`
- `lib/src/renderer/glass_backdrop_strip.dart` (new)
- `lib/src/engine/fragment_program_loader.dart` (new)
- `lib/src/engine/multi_shader_builder.dart`
- `lib/src/widgets/surfaces/lens_content_warp.dart`
- `lib/widgets/effects/progressive_blur.dart`
- `lib/widgets/shared/glass_effect.dart`
- `lib/widgets/shared/lightweight_liquid_glass.dart`
- `lib/src/engine/liquid_glass_layer.dart`
- `lib/src/renderer/glass_backdrop_group_boundary.dart`

## Upgrading

1. Record the local patch:
   `diff -ru ~/.pub-cache/hosted/pub.dev/liquid_glass_widgets-1.23.0/shaders third_party/liquid_glass_widgets/shaders`.
2. Replace the sources with the new upstream files and re-apply both shader
   changes if upstream still writes `sceneSDF` and the taps out per slot.
   Route every new `FragmentProgram.fromAsset` call through
   `loadFragmentProgram`.
3. Compile the shader with the engine's `impellerc` (the flags are in
   flutter_tools' `shader_compiler.dart`) and check the size of the
   `#version 300 es` source in the bundle.
4. On an Adreno 6xx phone with Impeller, check that the `1.io` thread is not
   busy for seconds after launch and that the glass matches the upstream
   shader.
5. Port changes of upstream's `liquid_glass_render.frag` to
   `liquid_glass_render.glsl`, and check new uniforms against
   `restsAtFixedUniforms`. Compare settled glass on and off the strip.
6. Run `flutter pub get` and update this file.
