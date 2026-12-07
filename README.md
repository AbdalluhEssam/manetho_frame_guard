# Frame Guard

A Flutter camera screen that checks the frame in front of it before you take the photo:
too dark or washed out, soft, glared, tilted. The capture button only unlocks once the
frame has been good long enough to be worth taking, and the still it saves is the full
camera frame, not the small grayscale crop the checks run on.

Built for photographing carved and engraved surfaces and coins, where a shot cannot be
retaken once you have left the object.

## What it does

- Live preview with a centring guide, a banner that names the most urgent problem, and
  one chip per check: `Brightness`, `Sharpness`, `Glare`, `Level`.
- Each analysed frame is the centre 60% of the camera frame, box downscaled to 320x240
  grayscale, taken from the camera's Y plane.
- The capture button stays disabled until every check has passed for long enough, and it
  says why it is disabled while you wait.
- Capture saves a full-resolution JPEG, keeps the app's own copy, and adds the photo to
  the system library: `Pictures/Frame Guard` through MediaStore on Android 10 and later,
  an add-only Photos entry on iOS. If the library write is refused, the photo is still
  saved and the confirmation offers a retry.
- The confirmation shows the captured frame and the four readings from the moment of
  capture, so the numbers travel with the photo.
- Going to the background stops the camera stream and closes the gate, so a verdict from
  before the app was hidden can never leave the button unlocked.

## The four checks

Every threshold is a `const` at the top of its own file in `lib/analysis/checks/`. The
percentages are of the 320x240 analysis region.

| Check | Measures | Fails when | Constants |
|---|---|---|---|
| Brightness | mean luma, plus the share of pixels clipped black or white | mean below 55, or more than 25% of the region at or below 12; mean above 195, or more than 15% at or above 243 | `kDarkMeanLuma = 55`, `kBrightMeanLuma = 195`, `kDarkClipLevel = 12`, `kBrightClipLevel = 243`, `kMaxDarkClippedFraction = 0.25`, `kMaxBrightClippedFraction = 0.15` |
| Sharpness | variance of the 4-neighbour Laplacian, `L = 4*centre - (up + down + left + right)`, in integer arithmetic | variance below 90 | `kMinLaplacianVariance = 90` |
| Glare | share of pixels above 250, and the longest unbroken run of them in a row or a column | above 2.5%, or a run longer than 58 px across or 43 px down | `kGlareClipLevel = 250`, `kMaxGlareClippedFraction = 0.025`, `kMaxGlareRunFraction = 0.18` |
| Level | roll and pitch from the accelerometer, low-pass filtered | roll beyond 6.0 degrees; pitch beyond 20.0 degrees, only while the phone is upright | `kMaxRollDegrees = 6.0`, `kMaxPitchDegrees = 20.0` |

Two details that matter when reading the numbers:

- Roll is `atan2(x, sqrt(y*y + z*z))`, which is the device's x axis away from horizontal,
  so it means the same thing held against a wall or flat over a coin. Pitch is
  `atan2(z, sqrt(x*x + y*y))` and is only enforced when `isRoughlyUpright(x, y, z)`, that
  is `y.abs() > z.abs()`. Flat over a coin, the Level chip says `Level (pitch not
  checked)` and only roll is enforced.
- The Level chip prints the roll value (`N.N° roll`) and turns red for either failure. A
  pitch failure shows `Leaning N deg: hold the phone square` as the banner line.

## The quality gate

`lib/analysis/quality_gate.dart` decides the button. It is asymmetric on purpose.

- **Opens** when every check has passed for `kDefaultOpenAfterCleanFrames = 8`
  consecutive analysed frames **and** at least `kDefaultDwell = 500 ms` has passed since
  the first clean frame of that streak. At roughly 10 analyses per second that is about
  0.8 seconds of a good frame; whichever condition is longer decides.
- **One failing frame** resets both the streak and the dwell clock.
- **Closes** after `kDefaultCloseAfterBadFrames = 3` consecutive failing frames, so a
  single noisy verdict does not kill a good shot.

The locked button reads `Capture unlocks when all 4 checks pass` and shows the progress
as `(n/8 clean frames)`.

## The analysis loop

- `kDefaultAnalyseEveryNthFrame = 3`: one preview frame in three is analysed, which is
  about 10 analyses per second on the phone that was tested.
- The maths runs in `Isolate.run`, off the UI thread, so the preview never does pixel
  work. If the previous analysis has not finished, the new frame is dropped, not queued.
- `kAnalysisTimeout = Duration(seconds: 2)`: an analysis slower than that has its result
  abandoned and the next frame is analysed instead, so the stream cannot wedge.
- `kOrientationLowPassAlpha = 0.2`: the accelerometer is filtered before roll and pitch
  are computed, so the Level chip does not flicker.

The ROI constants are `kRoiWidth = 320`, `kRoiHeight = 240` and
`kDefaultCropFraction = 0.6`. Every threshold above is calibrated for exactly that
pipeline: change the crop or the analysis size and all four checks need recalibrating.

## Run it

```bash
flutter pub get
flutter test
flutter run --release        # with an Android phone connected and USB debugging on
```

`pubspec.yaml` requires Dart `^3.13.2`. The tests and the analyzer were run on Flutter
3.50.2 / Dart 3.14.2 stable; the Android release APK and the iOS builds were produced on
Flutter 3.47.2 / Dart 3.13.2. Android builds need JDK 17 plus the SDK's NDK and CMake.
The iOS project uses Swift Package Manager for its plugins.

Build commands:

```bash
flutter build apk --release               # release APK, signed with the debug keystore
flutter build ios --debug --simulator     # iOS Simulator build
flutter build ios --release --no-codesign # iOS device build without signing
```

If the preview stutters on your device, change `ResolutionPreset.high` to
`ResolutionPreset.medium` in `lib/camera/camera_screen.dart`. The analysis cost does not
change, because it always reads the downscaled ROI.

## Tests and analysis

```bash
flutter test      # 60 tests
flutter analyze   # clean
```

The 60 tests cover the metric functions against synthetic frames, the ROI maths, the
gate timing (including the exact 8-frame and 500 ms boundaries), the tilt boundaries at
19.9/20.0/20.1 degrees of pitch and 5.8/6.0/6.1 degrees of roll, lifecycle handling, and
the photo-library bridge.

Benchmarks, no phone needed:

```bash
dart run tool/benchmark_analysis.dart   # cost per frame, isolate round trip
dart run tool/threshold_sweep.dart      # Laplacian variance across synthetic subjects
```

Measured on a desktop Dart VM: 1.68 ms mean per frame for crop, downscale and all four
checks, and a 2.72 ms median isolate round trip. In the phone recording read for
`docs/MEASUREMENTS.md` the on-screen debug line showed preview 25-30 fps, analysis
7.9-10.7 fps, 2.4-6.2 ms per analysed frame and 0 dropped over 30 seconds.

## Demos

Two recordings of this build, both in `docs/`:

- `docs/demo_coin_13s.mp4` (13 s, 4.9 MB): a coin at close range. Sharpness fails at 19
  while the phone settles, the gate then opens on the coin at Sharpness 536, Glare 0.0%
  and Level 1.4 degrees of roll, and the capture is saved with Brightness 140,
  Sharpness 2885, Glare 0.3% and Level 1.8 degrees recorded at capture.
- `docs/demo_32s.mp4` (32 s, 11.2 MB): the desk surface. A tilt failure at 6.4 degrees of
  roll holds the button locked at `(0/8 clean frames)`; the gate later opens at
  Brightness 67, Sharpness 627, Glare 0.2% and Level 0.5 degrees of roll.

## What is verified, and where

Verified here, on this commit:

- `flutter test`: 60 of 60 pass. `flutter analyze`: no issues.
- Android debug APK builds (arm64), and the Dart, plugin and manifest paths all go
  through the Android toolchain rather than only the Dart analyzer.
- Android release APK builds on an arm64 Mac with 16 GiB of RAM: 50,200,407 bytes,
  `arm64-v8a`, `armeabi-v7a` and `x86_64`, R8 without custom keep rules, signature
  verified with `apksigner`. iOS builds unsigned for device, and launches in the
  Simulator (where it correctly reports no camera).

Verified on a physical device, a PAX A920Pro running Android 8.1.0 (API 27,
`armeabi-v7a`), over ADB:

- The release APK installs and runs; the preview is live and the checks react.
- A dark scene shows the brightness warning, a disabled button and `(0/8 clean frames)`.
- A capture saves a JPEG and MediaStore indexes it into the Frame Guard album; the
  gallery copy's SHA-256 matched the app-private original.

`docs/MEASUREMENTS.md` holds the numbers and says, row by row, which of them came from
the device, which from the supplied recording, and which from synthetic frames.

## Limits, stated plainly

- The release build was not produced on the Linux box this was developed on: it has 2 GB
  of RAM and R8 was killed by the out-of-memory killer five times. The release APK above
  was built on the Mac instead. Nothing suggests the code is the problem, but the Linux
  release path is unproven.
- Release builds are signed with the debug keystore. Fine for testing, not for
  distribution.
- Thresholds were calibrated on synthetic frames, then checked against one 29.7 s phone
  recording. There are no structured measurements yet on an engraved plaque, on raised
  lettering, or on a coin at 10-15 cm: no false-alarm counts, no gate-timing stopwatch
  runs, no close-range autofocus results.
- Level measures the phone, not the subject. A level phone pointed at a crooked plaque
  passes.
- A smooth, featureless surface fails Sharpness by design, because it has no edges to
  measure. Metal is specular, so glare on a coin is normal rather than an error.
- Slight defocus still passes: synthetic blur at radius 4 reads 240 against the floor of
  90. Raising the floor would reject low-contrast stone, which is the more common case.
- Whether `takePicture` works while the image stream is running varies by device; the
  code pauses the stream and resumes it if the plugin refuses, but that path has only
  been exercised on the device above.

## Layout

```
lib/
  main.dart                     app entry, theme, title
  camera/camera_screen.dart     preview, banner, chips, capture, save dialog
  camera/frame_stream.dart      image stream + accelerometer, throttle, back-pressure
  camera/lifecycle_policy.dart  which app states stop the stream
  camera/photo_library.dart     the gallery/Photos bridge
  analysis/frame_check.dart     FrameCheck, FrameSample, CheckResult
  analysis/frame_metrics.dart   the maths: brightness, blur, glare, roll/pitch
  analysis/roi.dart             centre crop and box downscale from the Y plane
  analysis/checks/              one file per check, thresholds at the top
  analysis/check_registry.dart  the ordered list, the only registration point
  analysis/frame_analyzer.dart  registry loop and the isolate entry point
  analysis/quality_gate.dart    dwell and hysteresis over the results
  ui/                           metric chip and palette
test/                           synthetic frames, metrics, gate, lifecycle, photo library
tool/                           benchmark and threshold sweep
docs/                           LOG.md, MEASUREMENTS.md, AI_PROMPTS.md, DEFENCE.md, demos
```

## Adding a check

One new file in `lib/analysis/checks/`, one import and one list entry in
`check_registry.dart`. The analyzer, the gate and the chips all read that list, so none
of them change. `docs/DEFENCE.md` has the template and the exact steps.

## Docs

- `docs/LOG.md`: what was tried in order, what happened, what was measured, what is still
  broken, and a provenance label per entry.
- `docs/MEASUREMENTS.md`: the numbers, and the table of what only the device can fill in.
- `docs/DEFENCE.md`: the reasoning in two lines per decision, likely questions, and the
  live procedure for adding a fifth check.
- `docs/AI_PROMPTS.md`: the prompts that drove the build and what was kept from each.
