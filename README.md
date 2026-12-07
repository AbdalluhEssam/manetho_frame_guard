# Frame Guard

A Flutter camera screen that diagnoses the frame in front of it while you point the
phone: too dark, washed out, blurred, glared, tilted. A capture button unlocks only when
the frame has been good long enough to be worth taking, and the still it saves is full
resolution, not the analysed crop.

Built as a take-home exercise for Manetho. Four checks, one grayscale ROI, one quality
gate, unit tested against synthetic frames.

## What it does

- Live preview with a chip per check: brightness, sharpness, glare, level. Green/red plus
  the number behind it, so nothing depends on colour alone.
- Every frame is cropped to the centre 60%, box downscaled to 320x240 grayscale, and
  analysed on a background isolate. The preview thread never does pixel maths.
- The capture button unlocks after 8 consecutive clean analysed frames and 500 ms of
  clean frames, and re-locks after 3 consecutive failing frames.
- One line per failing check, most urgent first: "Too dark: add light", "Hold steady:
  frame is soft", "Glare on the left: tilt the phone away", "Tilted 9 deg: level the
  phone".
- Capture saves the full-resolution JPEG to the app documents directory and shows the
  four metric values from the moment of capture.
- Going to the background stops the camera stream and closes the gate, so the button can
  never be unlocked by a verdict from before the app was hidden.
- A debug line under the chips shows preview fps, analysis fps, cost per frame and how
  many frames were dropped.

## Run it

```bash
cd manetho_frame_guard && flutter pub get && flutter run --release
```

With a phone plugged in and USB debugging on. Tested toolchain: Flutter 3.50.2 / Dart
3.14.2. Any Flutter 3.x should work; the only deprecation on 3.50 is
`package:flutter/material.dart`, deliberately kept so the repo does not require a newer
SDK.

If the preview stutters on your device, change `ResolutionPreset.high` to
`ResolutionPreset.medium` in `lib/camera/camera_screen.dart`. The analysis cost does not
change either way, because it always reads a downscaled ROI.

Tests and static analysis:

```bash
flutter test      # 55 tests
flutter analyze   # no issues
```

Benchmarks (desktop, no phone needed):

```bash
dart run tool/benchmark_analysis.dart   # cost per frame, isolate round trip
dart run tool/threshold_sweep.dart      # Laplacian variance across subjects
```

## What is verified, and what is not

Verified here: the four metric functions and the ROI maths against synthetic frames (55
tests), the gate state machine against a fake clock, the cost of one frame, and the
variance numbers the blur threshold is based on.

Not verified, because it needs the physical phone: frame rates on the S25 Ultra, the
gate's open time in practice, false alarms on real stone and on a coin, whether
autofocus locks at 10-15 cm, and whether a still can be taken while the image stream is
running. `docs/MEASUREMENTS.md` has a table for each of those, empty on purpose.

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
