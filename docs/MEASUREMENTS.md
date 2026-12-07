# Measurements

Two sections, kept apart on purpose: what was measured here (synthetic frames, desktop
CPU, Dart VM) and what only the phone can tell us. Nothing in the second section is
guessed; every cell is empty until it is filled on the device.

Device the app targets: Samsung S25 Ultra. Surfaces: engraved plaque / raised lettering,
and a coin held at 10-15 cm.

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

`flutter test`: 55 tests, 55 passed (`00:01 +55: All tests passed!`).
`flutter analyze`: no issues.

### Android build

`flutter build apk --debug --target-platform android-arm64`: **succeeded**, 61.5 s, once
JDK 17 and the Android SDK were installed in this environment.
`build/app/outputs/flutter-apk/app-debug.apk`, 83,755,661 bytes, arm64-v8a only. The
package contains `classes.dex` and `lib/arm64-v8a/libflutter.so`, so the Dart code, the
plugin registrations and the manifest all went through the Android toolchain, not only
the Dart analyzer.

### Release build: attempted, did not fit this machine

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

---

## 2. Needs the physical device (S25 Ultra)

Every row here is unverified. The app has not run on a phone.

### Frame rates

| what | how | value |
|---|---|---|
| preview fps, good light | on-screen debug line, 10 s steady | - |
| analysis fps, good light | same line | - |
| dropped frames over 30 s | same line | - |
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
| coin at 10-15 cm, room light | - | - | - | - |
| coin at 10-15 cm, lamp on it | - | - | - | - |
| raised lettering on a book cover | - | - | - | - |

The number that matters is the gap between a good frame and a bad one on the same
surface. If the coin's sharp variance sits far above 90 while its soft frames sit at
300, the threshold is wrong for close work and needs a separate constant (the plan's
section 5b calls this out).

### Open questions for the device

1. Does `takePicture` succeed while the image stream is running? The code tries, and on
   a `CameraException` pauses the stream, captures, and resumes. Which path the S25
   Ultra takes is unknown until it runs.
2. Does autofocus lock at 10-15 cm on the main lens, or does the preview never sharpen
   because the coin is inside the minimum focus distance? If so: ultra-wide, or 15-20 cm.
3. Does the portrait lock hold through the demo, and does the preview stay upright?
4. Does the camera stream run at 1080p without the preview stuttering (the plugin's own
   docs warn about `high` on weak devices)?
