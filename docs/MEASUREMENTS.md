# Measurements

The first section covers synthetic frames and desktop builds. The second records
observations from phone runs and tracks the remaining tests on real surfaces.

Target surfaces include engraved plaques, raised lettering, and a coin held at
10–15 cm. The supplied brief accepts any physical phone. The connected test device
was a PAX A920Pro running Android 8.1.0 (API 27, `armeabi-v7a`).

---

## 1. Measured in this environment

Environment: Linux, 1 vCPU, Dart 3.14.2 (Flutter 3.50.2 stable), Dart VM, no camera, no
phone. Frames are synthetic 1440x1080 Y planes with a padded row stride of 64 bytes, so
the code path exercised is the real one: crop to 60%, box downscale to 320x240, run the
four checks.

### Cost of one frame (crop + downscale + four checks)

`dart run tool/benchmark_analysis.dart`, 60 timed runs after 20 warm-up runs:

| metric | value |
|---|---|
| mean | 1.68 ms |
| median | 1.65 ms |
| p95 | 1.81 ms |
| max | 2.23 ms |
| headroom at 10 analyses/s | 59.6x |

Run-to-run spread on this machine, same code, same 60 runs: an earlier run measured
2.31 ms mean and 2.49 ms p95. The box is a shared vCPU, so read these as "a couple of
milliseconds" rather than a fixed figure; what carries over to the phone is the ratio
to the 100 ms frame budget.

### Isolate round trip (`Isolate.run`: spawn + copy + analyse)

| metric | value |
|---|---|
| runs | 15 |
| median | 2.72 ms |
| max | 7.24 ms |

An earlier run on the same machine: 3.74 ms median, 9.60 ms max.

Read this as: the spawn is the expensive part, not the maths. At 10 analyses per second
the round trip uses under 4% of the wall clock. A phone CPU will be slower; the ratio
between the maths and the spawn is what carries over.

### Laplacian variance across subjects (the blur threshold)

`dart run tool/threshold_sweep.dart`, same pipeline:

| synthetic subject | variance | mean abs L | verdict at threshold 90 |
|---|---|---|---|
| high contrast, sharp | 2637 | 25.6 | pass |
| high contrast, blur r=4 | 240 | 10.0 | pass |
| high contrast, blur r=8 | 84 | 6.3 | fail |
| high contrast, blur r=14 | 21 | 3.4 | fail |
| low contrast, sharp | 251 | 7.9 | pass |
| low contrast, blur r=8 | 9 | 2.1 | fail |
| fine strokes, sharp | 7899 | 62.7 | pass |
| fine strokes, blur r=8 | 168 | 10.0 | pass |
| high contrast, sharp + noise 12 | 2785 | 32.4 | pass |
| blank surface (no edges) | 0 | 0.0 | fail |

What this says: 90 rejects visible defocus (r=8 and worse) and keeps low-contrast sharp
subjects at 251. It does not reject slight defocus (r=4 at 240). Raising the threshold
to catch r=4 would reject low-contrast stone, which is the more common real case, so 90
stays as the floor until device frames say otherwise.

### Metric values on the reference fixtures

From `dart run tool/benchmark_analysis.dart`:

| fixture | brightness | blur | glare | tilt |
|---|---|---|---|---|
| sharp, in focus | mean 106.6 | 2637 | 0.00% | 0.0 deg |
| out of focus | mean 106.5 | 132 | 0.00% | 0.0 deg |
| dark (25% exposure) | mean 27.0 | 158 | 0.00% | 0.0 deg |
| lamp glare blob | mean 113.5 | 2637 | 4.42%, run 65 px | 0.0 deg |
| tilted 9 deg | mean 106.6 | 2637 | 0.00% | 9.0 deg |

The glare blob is 90 px in radius on a 1440x1080 frame: it is caught on both signals
(4.42% of the ROI above 250, and a 65 px unbroken run, against limits of 2.5% and 58 px
across / 43 px down; a run passes when it is no longer than the limit, so 58 px across
passes and 59 px fails).

### Tests

The current suite contains 60 tests.
The original Linux run passed its 55 tests (`00:01 +55: All tests passed!`).

### Android build

`flutter build apk --debug --target-platform android-arm64`: **succeeded**, 61.5 s, once
JDK 17 and the Android SDK were installed in this environment.
`build/app/outputs/flutter-apk/app-debug.apk`, 83,755,661 bytes, arm64-v8a only. The
package contains `classes.dex` and `lib/arm64-v8a/libflutter.so`, so the Dart code, the
plugin registrations and the manifest all went through the Android toolchain, not only
the Dart analyzer.

### Release build on the Linux box (superseded below)

`flutter build apk --release --target-platform android-arm64` was attempted five times and
did not produce an artefact here. The failure is the machine, not the code:

- With the template's `org.gradle.jvmargs=-Xmx8G`, the kernel killed the Gradle JVM:
  `Out of memory: Killed process (java) total-vm:2902880kB, anon-rss:1120388kB`. This box
  has 2 GB of RAM and one vCPU.
- With the heap capped (`-Xmx896m`, `-Xmx1100m`, `kotlin.daemon.jvmargs=-Xmx512m`,
  `org.gradle.workers.max=1`) it either hit the same OOM kill or was still inside
  `:app:minifyReleaseWithR8` when the 100 s command window closed. R8 is the single long
  task, and every retry restarts it.
- Everything before R8 succeeds: Dart kernel compile, the AOT snapshot, Kotlin compile,
  `mergeReleaseStartupProfile`, `extractProguardFiles`, `mergeReleaseGeneratedProguardFiles`.
  Nothing suggests a keep-rule is missing; the run never reached the point where a missing
  class would be reported.
- Not attempted: `flutter build appbundle` (same R8 step, plus bundletool, on the same
  box), and full-mode R8, which is the AGP default and needs more memory than this
  sandbox has.

So: the release path is unproven here. Run it on a machine with at least 8 GB of RAM and
it should be a `flutter build apk --release` away. If R8 does complain there, the likely
candidates are the CameraX and `jni` classes; `android/app/proguard-rules.pro` exists for
exactly that and is currently empty.

Signing: the template signs release builds with the debug keystore
(`signingConfig = signingConfigs.getByName("debug")` in `android/app/build.gradle.kts`),
which is fine for a build test and not fine for distribution. Nothing here was signed for
release.

Not covered by the debug build above: other ABIs, and anything at runtime on a phone.
The release build has its own section above, and it did not get built here. One environment requirement it exposed: the `:jni` module (from
`path_provider_android`, via `jni` and `jni_flutter`) builds native code with CMake, so a
machine without CMake stops with `[CXX1416] Could not find Ninja on PATH or in SDK CMake
bin folders`. Install CMake from SDK Manager and it builds.

### Local macOS build verification (7 December 2026)

Toolchain runs on an arm64 Mac with 16 GiB of RAM, Flutter 3.47.2, Dart 3.13.2,
JDK 17, and Xcode 27.2. The successful Android release build supersedes the earlier
Linux release result above. This build session ran the earlier 55-test suite.

```text
00:05 +55: All tests passed!
No issues found! (ran in 51.1s)
Running Gradle task 'assembleRelease'...                          670.5s
✓ Built build/app/outputs/flutter-apk/app-release.apk (50.2MB)
✓ Built build/ios/iphonesimulator/Runner.app
✓ Built build/ios/iphoneos/Runner.app (16.6MB)
```

`flutter build apk --release` produced a 50,200,407-byte APK with `arm64-v8a`,
`armeabi-v7a`, and `x86_64`. R8 9.1.31 generated the release mapping without custom keep
rules. `apksigner verify` verified the APK's Android Debug certificate. The iOS device
app was built with `--no-codesign`. The debug app launched on the iPhone 17 Pro Max
simulator and displayed `No camera on this device.`

---

## 2. Physical-device observations

### Supplied 29.7-second recording, earlier Android build

The subject is a desk with a keyboard and screens. The phone model cannot be
identified from the recording alone. It shows the shutter locking for glare, unlocking
when the scene clears, and a saved JPEG. Two observations transcribed from the overlay:

| video position | preview callbacks/s | analyses/s | analysis ms | cumulative drops | glare reading and verdict |
|---|---:|---:|---:|---:|---|
| 00:16.0 | 30 | 9.9 | 18.9 | 0 | 2.5%, failed |
| 00:25.5 | 30 | 9.7 | 5.3 | 0 | 0.9%, passed |

The displayed glare percentage is rounded. A frame also fails if a clipped run is
too long, so these observations cannot locate the percentage cutoff. The current
glare check still uses a 2.5% clipping limit and an 18% run-length limit. The 60 fps
video file reports the recorder's frame rate. The table uses the application's overlay.

#### Tilt readings from the same recording

These readings were transcribed from the earlier Android build's overlay in the
supplied recording.

| Approx. video position | Displayed pitch warning | Displayed roll | Level verdict |
|---|---:|---:|---|
| 00:00.1 | 19° | 2.4° | Failed on pitch |
| 00:01.3 | 13° | 1.5° | Failed on pitch |
| 00:01.8 | 12° | 2.3° | Failed on pitch |
| 00:11.8 | — | 5.8° | Passed Level |
| 00:29.3 | — | 7.6° | Failed on roll |

The earlier build rounded its pitch warning to whole degrees. A displayed 12°
can reflect a reading slightly above the old inclusive 12.0° limit. Glare was
still blocking capture when Level passed at 5.8°. Synthetic tests pin the new
upright pitch limit at 20.0° inclusive and check 12°, 13°, and 19° of pitch with
roll held at 2.3° for each case.

### PAX A920Pro smoke test, 7 December 2026

Installed and launched the updated release APK through ADB on Android 8.1.0.
The camera showed live image data and current readings. During the UI pass, glare
from an object near the desk read 7.4%, the banner asked for an adjustment, and the
shutter was locked. The final release saved a JPEG of a monitor and displayed the
photo with the following capture values: brightness 147, sharpness 4311, glare 0.0%,
roll 0.0°.

| observed scene and build | preview callbacks/s | analyses/s | analysis ms | cumulative drops |
|---|---:|---:|---:|---:|
| reflective desk scene, UI pass | 10 | 3.7 | 61.1 | 44 |
| monitor, final release while saving | 22 | 6.7 | 66.4 | 37 |

These are spot readings. The callbacks measure the image stream and the drops count
callbacks skipped by back-pressure. The test did not measure rendered display
frame rate, a repeatable unlock time, or false-alarm rates.

### Gallery save on the PAX A920Pro, 7 December 2026

The Android 8.1 device indexed a camera capture as an `image/jpeg` in the
**Frame Guard** album under `Pictures/Frame Guard`. MediaStore reported a
720 × 1280 image and 408,116 bytes. The app's original JPEG and the Gallery
copy had identical SHA-256 hashes.

### Structured surface tests still to run

### Frame rates

| what | how | value |
|---|---|---|
| preview fps, good light | on-screen debug line, 10 s steady | 29-30 (read off `docs/demo_coin_13s.mp4` and `docs/demo_32s.mp4`) |
| analysis fps, good light | same line | 9.7-10.0 (read off the same two recordings) |
| dropped frames over 30 s | same line | 0 (both recordings; 5.2-10.9 ms per analysed frame) |
| preview fps at `ResolutionPreset.medium` | one-line change, same line | - |

Target from the plan: preview 30 fps, analysis 10-15 fps, no dropped preview frames.

### Gate behaviour

| what | how | value |
|---|---|---|
| time from pointing at a good frame to the button unlocking | stopwatch, 10 tries | - |
| wrong verdicts on 10 frames that should fail dark | count | - |
| wrong verdicts on 10 frames that should fail blur | count | - |
| wrong verdicts on 10 frames that should fail glare | count | - |
| wrong verdicts on 10 frames that should fail tilt | count | - |
| false "not good" on 10 frames that should pass | count | - |

### Thresholds on real surfaces

| surface | mean luma | Laplacian variance | glare % | notes |
|---|---|---|---|---|
| engraved plaque, arm's length, room light | - | - | - | - |
| same, with a desk lamp angled at it | - | - | - | - |
| same, moving the phone | - | - | - | - |
| coin at 10-15 cm, room light | 124-140 | 536 on the frame that unlocked, 2885 at capture; soft frames 19-24 | 0.0-0.3 | read off `docs/demo_coin_13s.mp4` |
| coin at 10-15 cm, lamp on it | - | - | - | - |
| raised lettering on a book cover | - | - | - | - |

The number that matters is the gap between a good frame and a bad one on the same
surface. If the coin's sharp variance sits far above 90 while its soft frames sit at
300, the threshold is wrong for close work and needs a separate constant (the plan's
section 5b calls this out).

### Open questions for the device

1. Which `takePicture` path was used? The code tries while streaming, and on a
   `CameraException` pauses the stream, captures, and resumes. A saved-file dialog
   proves capture succeeded and does not identify the path.
2. Does autofocus lock at 10-15 cm on the main lens, or does the preview never sharpen
   because the coin is inside the minimum focus distance? If so: ultra-wide, or 15-20 cm.
   The coin recording shows focus reaching 536 and then 2885 on a coin at that distance on
   that device, which answers it in practice but is not a measured autofocus test.
3. Does the portrait lock hold through the demo, and does the preview stay upright?
4. Does the camera stream run at 1080p without the preview stuttering (the plugin's own
   docs warn about `high` on weak devices)?
