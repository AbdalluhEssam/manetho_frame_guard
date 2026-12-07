# Frame Guard

A Flutter camera screen that diagnoses the frame in front of it while you point the
phone: too dark, washed out, blurred, glared, tilted. A capture button unlocks only when
the frame has been good long enough to be worth taking, and the still it saves is full
resolution, not the analysed crop.

Built as a take-home exercise for Manetho. Four checks, one grayscale ROI, one quality
gate, unit tested against synthetic frames.

## What it does

- Live viewfinder with a centring guide and one reading per check: brightness,
  sharpness, glare and level. Icons and text carry the verdict alongside colour.
- Each sampled frame is cropped to the centre 60%, box downscaled to 320×240 grayscale,
  and analysed in a background isolate.
- The capture button unlocks after 8 consecutive clean analysed frames and 500 ms of
  clean frames. It stays enabled through one or two failing reports and locks on
  the third consecutive failure. A clean report resets the failure count.
- The banner gives the most urgent adjustment, and each reading exposes its own details.
  Level accepts roll from −6° to +6°, inclusive. Upright pitch allows up to ±20°.
- Capture adds the full-resolution JPEG to the Frame Guard album in Android Gallery
  or to the Photos library on iOS. The app retains its own copy and shows the image
  and readings from capture. If access is denied, the confirmation lets you retry.
- Going to the background stops the camera stream and closes the gate, so the button can
  never be unlocked by a verdict from before the app was hidden.
- A debug line under the chips shows preview fps, analysis fps, cost per frame and how
  many frames were dropped.

## Run it

```bash
cd manetho_frame_guard && flutter pub get && flutter run --release
```

Run this with an Android phone connected and USB debugging enabled. The project targets
Flutter 3.47.2 / Dart 3.13.2. Android uses JDK 17 and the SDK's NDK and CMake. The iOS
project uses Swift Package Manager for its Flutter plugins.

Platform build commands:

```bash
flutter build apk --release               # release mode using the debug keystore
flutter build ios --debug --simulator     # iOS Simulator build
flutter build ios --release --no-codesign # iOS device build without signing
```

If the preview stutters on your device, change `ResolutionPreset.high` to
`ResolutionPreset.medium` in `lib/camera/camera_screen.dart`. The analysis cost does not
change either way, because it always reads a downscaled ROI.

Tests and static analysis:

```bash
flutter test      # 60 tests
flutter analyze   # no issues
```

Benchmarks (desktop, no phone needed):

```bash
dart run tool/benchmark_analysis.dart   # cost per frame, isolate round trip
dart run tool/threshold_sweep.dart      # Laplacian variance across subjects
```

## Verification

The 60 tests cover the metrics, ROI maths, gate timing, and photo library bridge.
The Android release has run on a physical PAX A920Pro. See `docs/MEASUREMENTS.md` for
observations from the phone, the supplied recording and the synthetic benchmarks.

Structured tests on engraved or embossed surfaces still need measurements for
gate timing, false alarms and close-range autofocus.

## Layout

```
lib/
  main.dart
  camera/camera_screen.dart     preview, banner, chips, capture
  camera/frame_stream.dart      image stream + accelerometer, throttle, back-pressure
  analysis/frame_check.dart     FrameCheck + FrameSample + CheckResult
  analysis/frame_metrics.dart   the maths: brightness, blur, glare, roll/pitch
  analysis/roi.dart             centre crop + box downscale from the Y plane
  analysis/checks/              one file per check, thresholds as constants at the top
  analysis/check_registry.dart  the ordered list; the only registration point
  analysis/frame_analyzer.dart  registry loop + the isolate entry point
  analysis/quality_gate.dart    dwell and hysteresis over the result list
  ui/metric_chip.dart           one row per check
test/                           synthetic frames, metric tests, gate tests
tool/                           benchmark and threshold sweep
docs/                           LOG.md, MEASUREMENTS.md, AI_PROMPTS.md, DEFENCE.md
```

## Adding a check

One new file in `lib/analysis/checks/`, one import and one list entry in
`check_registry.dart`. The analyzer, the gate and the overlay all read the registry, so
none of them change. `docs/DEFENCE.md` has the exact steps with a working template.

## Docs

- `docs/LOG.md` - the work log: what was tried, what happened, what was measured, what is
  still broken.
- `docs/MEASUREMENTS.md` - measured numbers here, and the table of what the phone has to
  fill in.
- `docs/DEFENCE.md` - the reasoning in two lines per decision, likely questions, and the
  live procedure for adding a fifth check.
- `docs/AI_PROMPTS.md` - the prompts that drove the build, and what was kept from each.
