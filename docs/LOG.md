# Work log - Frame Guard take-home

Append-only. Every entry is what I did, what I expected, what actually happened.
Times are Cairo time (EET), 7 December 2026. One working session, ~3 hours
budgeted, and the entries below are in the order they happened.

---

## 13:08 - read the brief
Tried: read the build plan end to end before writing any code.
Expected: a fixed file list, four checks with starting thresholds, and the gate rules.
Happened: the plan is specific about structure and loose in exactly the two places
that decide the numbers: the crop geometry (a fixed 320x240 crop in section 4, a
60%-then-downscale crop in section 5b) and the tilt posture (section 4 says roll is
meaningless with the phone flat, section 5b says roll is still meaningful there and
pitch is not). Both were settled by measurement or by a form of the formula that is
valid in both postures; both are logged below.
Next: get a toolchain that can actually run the tests.

## 13:09 - toolchain
Tried: install Flutter 3.50.2 stable (Dart 3.14.2) and create the project.
Expected: `flutter test` and `flutter analyze` runnable without an Android SDK.
Happened: both run. Two things worth recording. (1) `flutter analyze` on 3.50 reports
`package:flutter/material.dart` as deprecated in favour of `package:material_ui`; I
stayed on material.dart, because material_ui would raise the minimum Flutter version
for this repo and buy nothing here, and suppressed the info on those three imports
with the reason inline. (2) No Android SDK and only JDK 11 in this environment, so
"compiles for Android" cannot be verified here; that is in MEASUREMENTS.md as an
open item, not as a claim.
Next: skeleton and the analysis core, tests first.

## 13:10 - project skeleton
Tried: `flutter create` with the plan's directory layout, then `flutter pub add camera
sensors_plus path_provider`.
Expected: camera 0.11-ish API from memory.
Happened: camera 0.12.2. `startImageStream` still takes an `onLatestImageAvailable`
callback, but the callback receives `CameraImage` with a `format.group` and `Plane`
objects whose `bytesPerRow` is the row stride. I read the installed package source in
the pub cache instead of guessing from memory, which is how the Y-plane stride and the
BGRA fallback got written correctly the first time.
Next: the maths, as pure functions, so it can be tested without a camera.

## 13:11 - analysis core
Tried: put all pixel maths in `lib/analysis/frame_metrics.dart` (pure Dart, no Flutter
imports) and keep each check as a thin policy layer with its thresholds as constants at
the top of its own file.
Expected: a clean split between maths and thresholds.
Happened: that split is also what makes the tests possible: the metrics take a
`Uint8List` and two ints, so a synthetic frame is three lines of test code. Added
`lib/analysis/roi.dart` (centre crop + box downscale, stride aware) and
`frame_analyzer.dart` (registry loop + the isolate entry point) beyond the plan's file
list; the plan's structure had no home for testable pixel maths, and a test that needs
a camera is not a test.
Next: write the tests and run them.

## 13:12 - first analyze pass
Tried: `flutter analyze lib` on the analysis layer.
Expected: clean.
Happened: two issues, both real: an unused import in `tilt_check.dart` (tilt reads the
angle off the sample, it does not call the maths itself) and a lint on a string
interpolation. Fixed both, then analyze was clean.
Next: the test suite.

## 13:13 - tests
Tried: 42 tests: synthetic black / white / mid-grey / half-black frames for brightness,
sharp checkerboard / smooth ramp / box-blurred checkerboard for blur, small and large
glare blobs plus a 1 px streak for glare, gravity vectors for roll and pitch, padded
stride and crop geometry for the ROI, and a fake clock for the gate.
Expected: most pass, some threshold surprises.
Happened: 42 of 42 passed on the first run (`flutter test`: `00:01 +42: All tests
passed!`). The one that was not obvious: a flat mid-grey frame fails the blur check,
because a blank wall has no edges and the Laplacian variance is 0. That is a real
limitation, not a test bug, so the test asserts the limitation and it is written down
here and in MEASUREMENTS.md rather than tuned away.
Next: measure the cost of one frame before touching the UI.

## 13:13 - cost of one frame
Tried: `dart run tool/benchmark_analysis.dart` on 1440x1080 synthetic frames: crop to
60%, box downscale to 320x240, run all four checks.
Expected: a few milliseconds, comfortably inside a 10 fps analysis budget.
Happened: mean 2.31 ms, median 2.28 ms, p95 2.49 ms, max 2.91 ms over 60 runs on this
desktop CPU. `Isolate.run` round trip (spawn + copy + analyse) median 3.74 ms, max
9.60 ms. That is 43x headroom at 10 analyses per second on a desktop; a phone is
slower, but not 40x slower, so the design has room. Numbers are in MEASUREMENTS.md,
clearly labelled as desktop, not phone.
Next: check the thresholds against the real downscale path, not just against
hand-made 320x240 fixtures.

## 13:14 - threshold sweep, and the first number that was wrong
Tried: `dart run tool/threshold_sweep.dart`, ten synthetic subjects through the real
pipeline, reading the Laplacian variance.
Expected: the plan's 90 would sit well below every sharp case and above every soft one.
Happened: it does not sit cleanly. Sharp high-contrast 2637, sharp low-contrast 251,
sharp fine strokes 7899, and a mildly defocused (r=4) frame measures 240, which passes
90. A more realistic r=8 blur measures 84 and fails. So 90 rejects a visibly soft frame
but not a slightly soft one, and raising it to catch r=4 (say 350) would reject
low-contrast sharp stone at 251, which is a worse failure for this task: a grey
inscription under room light is the normal case, not the edge case.
Decision: keep 90. It is the floor that still passes low-contrast sharp subjects, and
the honest statement on the call is "90 is the conservative floor; it catches visible
defocus and misses slight defocus; the device pass sets the real number."
Next: the UI and the gate wiring.

## 13:14 - UI layer
Tried: `frame_stream.dart` (image stream + accelerometer + back-pressure + fps
counters), `camera_screen.dart` (preview, banner, chips, capture), `metric_chip.dart`,
`main.dart`.
Expected: the preview never does pixel work.
Happened: the analyzer runs in `Isolate.run` and a `_busy` flag drops frames instead of
queueing them, so a slow frame costs one dropped analysis, never a growing backlog.
Analysis runs on every 3rd frame *and* only when the previous analysis finished; both
guards are cheap and the second one is the one that matters. Resolution is `high`
(1080p) so the still is a real photo; the plugin's own docs warn that `high` can cost
preview frame rate on weak devices, so `medium` is the one-line fallback and it is
noted in the README.
Next: Android manifest, permissions, and a clean analyze.

## 13:14 - platform config
Tried: add the CAMERA permission and the camera features to the Android manifest, lock
the activity to portrait, add `NSCameraUsageDescription` for iOS.
Expected: nothing surprising.
Happened: the camera plugin does not declare the permission for you, so without this
the app would have crashed on first frame on the device. Locking portrait removes a
class of preview-rotation surprises in a live demo; the cost is that a landscape
plaque gets a portrait preview, which is a fair trade for a 45-minute call.
Next: docs.

## 13:15 - analyze clean
Tried: `flutter analyze` on the whole project.
Happened: `No issues found!` The three `material.dart` deprecations are suppressed at
the import with the reason, not by loosening the lint config.

## 13:16 - docs
Tried: write this log from the notes taken as the work happened, plus MEASUREMENTS,
AI_PROMPTS, DEFENCE and the README.
Happened: the log is the long version; the README only says what the app does and how
to run it, so the two do not restate each other.
Next: commit, zip, and hand over.

---

# What I measured

All numbers below are from this machine, on synthetic frames, in the Dart VM. None of
them are phone numbers. The full table is in MEASUREMENTS.md.

- One frame, crop + downscale + four checks: 2.31 ms mean, 2.49 ms p95.
- `Isolate.run` round trip: 3.74 ms median.
- Laplacian variance: 2637 sharp high contrast, 251 sharp low contrast, 240 slightly
  soft, 84 clearly soft, 0 blank surface.
- 42 unit tests pass.

# Decisions and what each one cost

| Decision | Why | What it gives up |
|---|---|---|
| 60% centre crop, downscaled to 320x240, box averaged | Constant cost at any camera resolution; the crop follows the subject instead of analysing 2% of a 1080p frame | Box averaging low-passes the image, so every threshold is tied to this pipeline and cannot be compared with numbers measured elsewhere |
| One grayscale ROI, four checks, no colour | The four failure modes are all visible in luma; the Y plane is free in the stream | A colour cast (yellow lamp) is invisible to this app |
| Brightness = mean + clipped fractions | The mean hides half-black/half-blown; clipping catches it (test proves it) | A frame that is evenly dim but detailed still fails on the mean, which is the intended behaviour but is a judgement call |
| Blur = variance of the 4-neighbour Laplacian | Cheapest real sharpness measure, integer maths, one number to report | Scale dependent, and a smooth low-contrast surface reads as soft (documented, tested) |
| Glare = clipped fraction + longest run | A lamp is one blob; run length separates it from scattered grain highlights (test proves the 1 px streak case) | A small bright highlight dead centre still passes, which is right for a shiny coin and arguable for a plaque |
| Tilt from the accelerometer, not the image | An edge-orientation estimate is the right answer for a tilted inscription and costs most of the time budget; the accelerometer is exact and free | Blind to the subject being crooked when the phone is level. This is the first thing I would add with more time |
| Roll = atan2(x, sqrt(y^2+z^2)), pitch only when upright | Valid both on a wall and flat over a coin, which the plan's two sections disagree about | Pitch is not enforced at all in the flat/coin posture, by design |
| Gate: 8 clean frames AND 500 ms to open, 3 bad to close | Asymmetric on purpose: slow to open stops button flicker, slower to close ignores one noisy frame | About 0.8 s of good holding before capture unlocks, which is felt on the call |
| Analysis in an isolate, every 3rd frame, drop instead of queue | The preview thread never does pixel work; a slow frame costs one analysis, never a backlog | One more moving part, and `Isolate.run` spawns per call: measured 3.74 ms round trip, fine at 10 fps, a persistent isolate is the next step if it ever shows |
| Registry list as the only registration point | A fifth check is one file, one import, one list entry; nothing in the gate, analyzer or UI changes | Checks cannot be reordered per screen without touching the list, which is fine for one screen |

# Where a suggestion or a doc was wrong

1. **The plan's blur starting point (90) against the real pipeline.** The plan says
   sharp engraved edges "land well above 150" at this scale, which is true, and that 90
   is therefore safe. Measured: a mildly defocused frame lands at 240, so 90 passes it.
   Found by running the sweep through the actual crop-and-downscale path instead of
   trusting 320x240 fixtures. Kept 90 anyway, for the reason above, and wrote the
   trade-off down instead of hiding it.
2. **The plan's tilt sections contradict each other.** Section 4: "if the phone is held
   flat over a coin, roll is meaningless". Section 5b: "roll is still meaningful
   (left-right), pitch is not". Both are half right: a rotation about the optical axis
   is invisible to an accelerometer, but a sideways lean is visible in both postures.
   Using `atan2(x, sqrt(y^2+z^2))` (the plan's own formula) makes roll the angle of the
   device's x axis away from horizontal, which is meaningful upright *and* flat, and
   gating pitch on "roughly upright" keeps the coin case sane.
3. **A fixed 320x240 centre crop (section 4)** is about 2% of a 1080p frame. Section 5b
   has the better answer (crop 60%, then downscale) and that is what shipped.
4. **`package:flutter/material.dart` on Flutter 3.50.2** is deprecated in favour of
   `package:material_ui`. Following that advice would raise the minimum Flutter version
   for no functional gain, so the deprecation is suppressed at the import with the
   reason written next to it.

# What still does not work, and what I would try next

- **Nothing has run on a phone yet.** Every device number in MEASUREMENTS.md is a blank
  to fill, not a guess: preview fps, analysis fps, gate open time, false alarms on stone
  and on a coin, and whether `takePicture` works while the image stream is running on
  the S25 Ultra (the code pauses the stream and retries if it throws, which is the
  documented fallback, not a tested path).
- **Slight defocus passes.** See the sweep. The fix is device data, not code: ten sharp
  and ten defocused frames per surface, then set the constant from the numbers.
- **A smooth, low-contrast surface reads as soft.** No edge energy, no sharpness score.
  Mitigation would be to gate blur on "enough edge energy to judge" and warn instead of
  failing, which is a bigger change than the demo needs.
- **Subject tilt is not detected.** Image-based baseline detection is the next check.
- **Close-up mode.** The plan's 5b suggests disabling glare for coins; the code does not
  do that yet. The glare check does run inside the ROI only, which helps, and the
  run-length test tolerates small highlights on metal.
- **No lifecycle handling.** Backgrounding the app does not stop the stream. Ten lines
  with `WidgetsBindingObserver`, left undone on purpose to keep the diff reviewable.
  (Superseded at 14:35: it is implemented, see the entry at the end of this log.)

# Reused code

None. Every file in `lib/` and `test/` was written in this session; the structure
follows the plan. The only third-party code is `camera`, `sensors_plus` and
`path_provider` from pub.dev, and the Flutter SDK itself.

# How this was built (assistance, stated plainly)

This was built with an AI coding agent working from the plan, in one session, with the
agent writing the code and running the tests and benchmarks. The split of work:

- **The agent wrote** every file in `lib/`, `test/`, `tool/` and the docs, and ran
  `flutter test`, `flutter analyze`, the frame-cost benchmark and the threshold sweep.
  The numbers in MEASUREMENTS.md are its real output, pasted, not estimated.
- **Decisions taken from the plan**, not invented: the four checks and their starting
  thresholds, the gate rule (8 frames / 500 ms / 3 bad), the isolate + 320x240 design,
  the file layout.
- **Decisions taken against the plan, with the reason recorded above**: the 60% crop,
  the roll/pitch split, keeping 90 after the sweep, portrait lock.
- **Not done by the agent, because it cannot be**: anything on a physical phone. No
  device test, no device fps, no real-surface thresholds, no screen recording.

## 13:41 - Android build verified (supersedes the note at 13:09)

Tried: build a debug APK in this environment, which the 13:09 entry said could not be
done. The first attempts failed for environment reasons, not code reasons: no Android SDK
at all, then `[CXX1416] Could not find Ninja on PATH or in SDK CMake bin folders` from the
`:jni` module.
Expected: either a compile error in my code or a clean build.
Happened: after installing JDK 17, the Android SDK (platforms 36 and 35, build-tools
36.0.0, NDK r28c) and CMake 3.22.1, which ships ninja, the build succeeded:
`build/app/outputs/flutter-apk/app-debug.apk`, 83,755,661 bytes, arm64-v8a only, 61.5 s.
The package contains `classes.dex` and `lib/arm64-v8a/libflutter.so`, so the Dart code,
plugin registration and manifest all went through the Android toolchain.
Next: the `:jni` module comes from `path_provider_android` 2.3.1 (`jni` and `jni_flutter`
build native code with CMake). On a machine without CMake the build stops with CXX1416 and
the fix is SDK Manager -> CMake. That is now in MEASUREMENTS.md, and it is worth saying
before anyone builds this.

What this does not change: nothing has run on a phone. The device table in
MEASUREMENTS.md is still empty, and a debug arm64 build is not a release build.

## 13:50 - self-review pass before hand-off

Tried: read every file in `lib/` and `test/` as a reviewer rather than as the author,
looking for lifecycle and boundary defects rather than for style. Then ran
`flutter test`, `flutter analyze`, `dart run tool/threshold_sweep.dart` and
`dart run tool/benchmark_analysis.dart` again.

Expected: a few real bugs in the camera plumbing, and the four judgement values
(`kMinLaplacianVariance`, `kDefaultCropFraction`, the roll formula, the portrait lock)
either confirmed or contradicted by fresh numbers.

Happened: four real defects, all in the camera layer or in one message string, none in
the metric maths or the gate.

1. `FrameStream._onImage` had no timeout on the analysis future. One hung isolate would
   leave the busy flag set forever, so analysis would stop silently, possibly with the
   gate already open. It is now bounded by `kAnalysisTimeout` (2 s): the frame is counted
   as dropped and the next one runs.
2. `FrameStream.start()` left the accelerometer subscription alive when
   `startImageStream` threw, so a retry stacked a second subscription. It now cancels and
   rethrows. `resume()` had the same shape and is fixed the same way.
3. `CameraScreen.dispose()` fired `stream.stop()` and `controller.dispose()` in parallel.
   `stopImageStream()` on an already disposed controller throws; the two are now
   sequenced in `_shutdown()`. A failed `stream.start()` disposed the controller but left
   the field pointing at it, which would have made a retry fail with "camera in use".
4. `_takeStill` swallowed a failed `resume()` in a `finally`, which left the preview
   stream dead and the gate open on a frame nothing was checking any more. That failure
   now resets the gate, says so in a snack bar, and disables capture.

Also fixed, smaller: permission denial (`CameraAccessDenied*`, `CameraAccessRestricted`)
now says to turn the camera on in Settings instead of printing a plugin error code; a
JPEG frame, or a plane too short to hold the image, is skipped instead of analysed as if
it were luma; the banner reads the frame target from the gate instead of a hard-coded
`/8`; and the glare message no longer says "in the top" (it says "at the top").

Left alone on purpose: `QualityGate` (8 frames / 500 ms / 3 bad, and the `_cleanSince`
semantics, are correct at the boundary, and are now tested at exactly 499 ms and exactly
500 ms), `extractRoiFromYPlane` (the bounds hold on odd frame sizes with padded strides,
now tested at 801x601 and 641x481), and all four threshold constants.

Tests: 42 -> 52, all passing. The new ones cover the gate boundary, a bad frame
restarting both conditions, hysteresis at two bad frames, odd-dimension ROI crops, a frame
smaller than the ROI, and the glare side wording.

Fresh benchmark: 1.68 ms mean per frame and a 2.72 ms isolate median, so the MEASUREMENTS
tables were updated and the earlier run is recorded next to them rather than deleted. The
threshold sweep is unchanged (2637 / 251 / 240 / 84 / 0), so the blur floor of 90 stands.

Next: nothing here changes what the phone has to answer. The device table in
MEASUREMENTS.md is still empty.
## 14:35 - lifecycle handling, and the release build attempt

Tried: implement the lifecycle handling that the earlier entry left out, then build a
release APK to see whether R8 breaks anything.

Expected: the lifecycle work to be small, and the release build to be the interesting
part.

Happened, lifecycle: done, and smaller than the ten lines it was described as.
`lib/camera/lifecycle_policy.dart` maps `AppLifecycleState` to an action (resume, suspend,
or nothing) so the mapping is unit testable without a camera; `inactive`, `hidden`,
`paused` and `detached` all suspend, which is what the camera plugin's own example does.
The screen is now a `WidgetsBindingObserver`: on suspend it resets the gate, clears the
last report and stops the frame stream, so the capture button cannot stay unlocked on a
verdict from before the app was hidden; on resume it calls `FrameStream.start()` rather
than `resume()`, because `stop()` cancels the accelerometer subscription and only
`start()` subscribes again. If the app comes back before the controller has finished
opening, `_start()` sees the suspend flag and leaves the stream stopped, and the next
resume starts it. `_capture` refuses to run while suspended.

Happened, release build: it did not get built here, and the reason is this machine.
`flutter build apk --release --target-platform android-arm64` was tried five times. With
the template's `-Xmx8G` the kernel killed the Gradle JVM (`Out of memory: Killed process
(java) total-vm:2902880kB, anon-rss:1120388kB`), and with the heap capped at 896m or
1100m it either OOM-killed the same way or was still inside `:app:minifyReleaseWithR8`
when the 100 s command window closed. Every retry restarts R8, so it never converged.
Everything before R8 succeeds: kernel compile, AOT snapshot, Kotlin compile,
`mergeReleaseStartupProfile`, `extractProguardFiles`. Nothing points at a missing keep
rule; the run never reached the stage that reports missing classes.
`flutter build appbundle` was not attempted for the same reason, and full-mode R8 (the AGP
default) needs more memory than this box has.

Next: run the release build on a machine with 8 GB or more. If R8 does complain there, the
likely candidates are the CameraX and `jni` classes, and `android/app/proguard-rules.pro`
is there and empty for exactly that. Release signing is the template's debug keystore, so
a successful build there is still not a signed release.

Tests: 52 -> 55 (three for the lifecycle mapping: resumed resumes, every
not-in-front state suspends, and no state is left unmapped).

## 15:31 EET, 7 December 2026 - local Flutter compatibility and platform builds

Read README, LOG, MEASUREMENTS, and DEFENCE before changes. Initial `flutter test` and
`flutter analyze` both stopped during dependency resolution. The installed Dart was
3.13.2 and the project required `^3.14.2`.

Ran `flutter clean` and `flutter pub get` after aligning the SDK requirement and Android
Gradle versions with the local Flutter 3.47.2 template. Removed the unused `material_ui`
dependency. The camera, sensor, and path provider package versions stayed the same.
Enabled Swift Package Manager for this project and added the iOS motion permission
description.

`flutter test --no-pub --reporter expanded` ended with `00:05 +55: All tests passed!`.
`flutter analyze --no-pub` ended with `No issues found! (ran in 51.1s)`.

Android release built in 670.5 s with R8 enabled and produced a 50,200,407-byte APK
signed with the debug key. This supersedes the release build result at 14:35. Xcode
built both the iOS Simulator app and the unsigned iOS device app. The simulator
displayed `No camera on this device.` after launch.

ADB listed no physical Android device. S25 Ultra FPS, gate unlock times, and image
quality measurements are still pending. The interface review highlighted overlapping
ready and failing feedback during the gate's close delay. Design changes are pending
the device-validation step in the brief.

## 17:05 EET, 7 December 2026 - phone recording, Level and release test (superseded at 17:09)

Reviewed the original hiring brief and the supplied 29.7 s recording. The recording
shows glare feedback, a locked shutter, an unlock and a saved JPEG. It shows a desk
and monitors. The carved or embossed surface trial requested by the brief remains
open. Transcribed two readouts into MEASUREMENTS. The displayed 2.5% glare value
does not establish a 2% cutoff because the value is rounded and the run-length
condition can independently fail the frame.

Applied the requested ±3° inclusive roll limit. The upright pitch limit is ±12°.
The Level tile labels its reading as roll and the banner gives the appropriate
instruction when pitch fails. The new boundary tests cover both signs. The glare
rules, blur threshold, analysis crop and gate state machine stayed as before.

Reworked the camera screen so the highest-priority adjustment is readable above
the live image and the centred guide marks the analysis area. Placed the diagnostics
on a solid surface and gave the launcher a custom mark on Android and iOS. A known
failure now locks the shutter immediately. A good report restores it if the gate
still has not closed. This favours frame quality at the cost of a brief lock during
an isolated noisy verdict. A PAX screenshot showed the narrow first version of the
preview, so the final layout enlarges the preview 1.35× while keeping the central
60% visible. The analysis and saved JPEG use the original camera data.

`flutter test` ended with `00:00 +56: All tests passed!`. `flutter analyze`
reported `No issues found! (ran in 2.4s)`. Built and verified the 50,328,683-byte
release APK using the existing debug signing key. Xcode's asset compiler accepted
the new iOS app icon.

ADB identified the physical device as PAX A920Pro, Android 8.1.0, armv7. Installed
the final release without removing the installed app's data, saw the live preview
and confirmed a saved JPEG with its four readings. MEASUREMENTS records the
spot readings and the capture values. This supersedes the no-device status at
15:31. The older terminal analysed fewer frames per second than the phone in the
supplied video. The next useful trial is a short recording and measured pass/fail
cases using a coin or raised lettering.

## 17:09 EET, 7 December 2026 - recalibrate the handheld tilt check

Reviewed the supplied phone recording. Its overlay shows pitch warnings at
displayed 12°, 13°, and 19° during handheld framing, with roll at 2.3°, 1.5°, and
2.4° respectively. Level passed at 5.8° roll and failed at 7.6°. Section 2 of
MEASUREMENTS records the timestamps and verdicts from the earlier build.

Raised the upright pitch limit from 12.0° to 20.0° to tolerate ordinary lean while
framing by hand. Restored the committed 6.0° roll limit so the observed 5.8° still
passes. This supersedes the 3.0° roll and 12.0° pitch limits recorded in the 17:05
entry. Tests cover both signs at 19.9°, 20.0°, and 20.1° of pitch and 5.8°, 6.0°,
and 6.1° of roll. Device readings came from the recording. Verification of the
new limits used synthetic input.

```text
00:00 +58: All tests passed!
No issues found! (ran in 2.6s)
```

## 17:13 EET, 7 December 2026 - pin the handheld pitch cases

The upright pitch limit was raised from 12° to 20° after the handheld recording
showed lean warnings displayed at 12°, 13°, and 19° during normal framing. Level
passed at 5.8° of roll in the same recording, which the 6.0° roll limit preserves.
The angles in MEASUREMENTS section 2 were transcribed from the video overlay.

Added a synthetic regression case that holds roll at 2.3° and verifies that all
three pitch inputs pass. Grouped the existing 19.9°, 20.0°, and 20.1° assertions
in one boundary test. The roll tests cover 5.8° and the inclusive 6.0° limit.

```text
00:00 +58: All tests passed!
No issues found! (ran in 2.8s)
```

## 17:25 EET, 7 December 2026 - make the shutter follow the tuning spec

The shutter had been locking on the first failing report even when the quality
gate was still open. The shutter now follows the gate, which opens after eight
clean analyses and 500 ms and closes on the third consecutive failure. This
supersedes the immediate shutter lock described in the 17:05 entry. The locked
button explains that all four checks must pass and shows the clean-frame count.

Stopping the image stream clears the gate, and reports from a stopped or paused
stream are discarded. The tuning constants and public analysis types match the
spec. All 58 tests passed, and Flutter Analyze reported no issues.

Built the Android release and installed it on the physical PAX A920Pro. In a dark
scene the app showed a live preview, the brightness warning, the disabled shutter
and `(0/8 clean frames)`. The three-failure sequence was verified by the gate
tests.

## 17:34 EET, 7 December 2026 - publish captures to the system gallery

Kept the app-private original and added automatic gallery publishing to the
capture flow. Android places the JPEG in Pictures/Frame Guard using MediaStore on
Android 10 and above. Older versions use their storage permission and media scan
flow. iOS requests Photos add-only access. The confirmation names the save
location and offers a retry if publishing fails.

On the physical PAX A920Pro, MediaStore indexed a camera capture in the Frame Guard
album. Its SHA-256 matched the app-private original. A temporary test build also
published a synthetic JPEG through the same bridge. Xcode built the unsigned iOS
device app. Flutter ran 60 tests successfully and the analyzer reported no issues.

## 20:00 EET, 7 December 2026 - coin recording

Recorded the app on a real coin, 13.4 s, handheld at 10-15 cm with the light to one side. The frame opened soft (Sharpness 19-24) and the button stayed locked at (0/8 clean frames). Tilting away from the glare and tapping to focus brought the coin into a clean streak, the counter filled and Capture unlocked. The capture saved, and the dialog confirmed the gallery copy with the values at capture: Brightness 140, Sharpness 2885, Glare 0.3%, Level 1.8 deg roll. No analysis constant changed for this session; it is the close-range coin evidence the limits section previously listed as missing.

## Entry provenance

The labels below identify the work and evidence for each dated entry. The supplied
phone recording and the connected-device checks over ADB are identified separately.
The undated summaries describe the original Linux build. The 17:05, 17:25, and
17:34 entries record the later physical-device checks.

| Entry | Provenance |
|---|---|
| 13:08 · Read the brief | AI-assisted build prep. The agent reviewed the plan. |
| 13:09 · Toolchain | AI-assisted build. SDK setup and tool checks. |
| 13:10 · Project skeleton | AI-assisted build. Project setup and dependency review. |
| 13:11 · Analysis core | AI-assisted build. Implementation of metrics and ROI. |
| 13:12 · First analyze pass | AI-assisted build. Static analysis and lint fixes. |
| 13:13 · Tests | AI-assisted build. Unit tests with synthetic frames. |
| 13:13 · Cost of one frame | AI-assisted build. Desktop benchmark with synthetic frames. |
| 13:14 · Threshold sweep | AI-assisted build. Synthetic blur calibration. |
| 13:14 · UI layer | AI-assisted build. Camera and interface implementation. |
| 13:14 · Platform config | AI-assisted build. Android and iOS configuration. |
| 13:15 · Analyze clean | AI-assisted build. Static analysis. |
| 13:16 · Docs | AI-assisted build. Initial documentation. |
| 13:41 · Android build verified | AI-assisted build. Local debug APK build. |
| 13:50 · Self-review pass | AI-assisted build. Code review, synthetic tests and desktop benchmarks. |
| 14:35 · Lifecycle and release attempt | AI-assisted build. Lifecycle changes, tests and local Android build attempts. |
| 15:31 · Local Flutter and platform builds | AI-assisted follow-up. Local builds and an iOS Simulator launch. |
| 17:05 · Phone recording, Level and release test | Phone evidence from Abdalluh's supplied recording. The agent reviewed it, applied tuning and UI changes, and checked the physical PAX A920Pro over ADB. |
| 17:09 · Handheld tilt recalibration | AI-assisted follow-up implementing Abdalluh's tuning request. Evidence came from the supplied phone recording. The changed limits were tested with synthetic input. |
| 17:13 · Handheld pitch cases | AI-assisted follow-up. Synthetic regression tests based on angles transcribed from the supplied recording. |
| 17:25 · Shutter follows the tuning spec | AI-assisted follow-up implementing Abdalluh's spec. The agent checked the locked state on the physical PAX A920Pro over ADB. |
| 17:34 · System gallery save | AI-assisted follow-up. The agent verified indexing and the JPEG checksum on the physical PAX A920Pro over ADB. |
| 20:00 · Coin recording | Phone evidence from Abdalluh's recording. No code change. |
