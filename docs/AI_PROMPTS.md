# AI prompts

The prompts that drove this build, in order, with what each was for and whether the
output was kept. This file is a record created for this exercise only: no other chat
logs, no private messages, nothing from other work.

Where a prompt was a single instruction line, it is reproduced as written. The work was
one continuous session, so the agent's own intermediate steps are not reproduced; the
full transcript is available if you want it, and the scope of what gets shared is worth
agreeing before anything is handed over.

---

### 1. The brief

> Build the Manetho take-home. The full build plan is in the attached
> manetho_task_plan.md. Follow it. He will demo it live and be questioned for 45 minutes,
> so every design decision needs a one-line reason he can say out loud. Required: (1) the
> repo in exactly the structure the plan lays out: camera preview, frame stream,
> FrameCheck abstraction, four checks with thresholds as constants at the top of each
> check file, registry, isolate analyzer on a downscaled 320x240 grayscale ROI taken from
> the Y plane, dwell/hysteresis quality gate, per-metric chips. (2) Unit tests for the
> four metric functions using synthetic images (black, white, blurred, sharp, glare blob)
> and actually run them. If a test fails, fix the code, not the test. (3) docs/LOG.md
> written as a work log with timestamps, decisions, thresholds tried and why, and honest
> gaps. docs/AI_PROMPTS.md with the key prompts verbatim. docs/MEASUREMENTS.md with what
> you could measure, and clearly marked what needs the physical device. (4) A DEFENCE.md:
> for each major decision two lines he can say in the call, the five most likely questions
> with short answers, and the exact steps to add a fifth check live. (5) Zip the repo and
> send me the zip path plus a single command to run it on his phone. Be explicit about
> what is verified versus what needs his device. Never claim a device test you could not
> run.

Purpose: the whole assignment, including the plan document. Kept: it is the source of the
file layout, the four checks, the starting thresholds and the gate rule.

### 2. Toolchain and skeleton

> Install a Flutter SDK that can actually run tests in this environment, create the
> project as `manetho_frame_guard`, add camera, sensors_plus and path_provider. Read the
> installed package sources for the camera API rather than relying on memory.

Purpose: get `flutter test` and `flutter analyze` working, and get the current camera
plugin API right. Kept: Flutter 3.50.2 / Dart 3.14.2, camera 0.12.2, sensors_plus 7.1.1.
Reading the pub-cache source is what caught that the image-stream callback type and the
`Plane.bytesPerRow` stride had moved.

### 3. Analysis core

> Put all pixel maths in one pure Dart file with no Flutter imports: mean luma and
> clipped fractions, 4-neighbour Laplacian variance, clipped fraction plus longest row
> and column run, roll and pitch from a gravity vector, and a one-pole low pass. Then one
> check file per metric that only holds thresholds and the message, thresholds as
> constants at the top. Crop the centre 60% of the Y plane and box downscale to 320x240,
> honouring the row stride.

Purpose: the maths, separated so it can be tested and timed without a camera. Kept as
written, with one addition: `roi.dart` as its own file, so the crop is testable too.

### 4. Tests

> Write unit tests for the four metrics with synthetic frames: solid black, solid white,
> mid grey, a half-black half-bright frame, a sharp checkerboard, a smooth ramp, a
> box-blurred checkerboard, a small glare blob, a large glare blob, a one-pixel bright
> streak, and gravity vectors for level, 9 degrees and 90 degrees. Also test the crop
> against a padded stride and the gate against a fake clock. Run them for real and report
> the output.

Purpose: prove the metrics behave, and pin the thresholds. Kept: 42 tests, all passing on
the first run (52 after the review pass below, which added boundary and lifecycle cases). Two tests exist specifically to record limitations (a flat grey frame
fails blur; a missing sensor does not block capture) rather than to make the code look
better than it is.

### 5. Measurement before UI

> Write a benchmark that runs the real pipeline on 1440x1080 synthetic frames: cost per
> frame, and the `Isolate.run` round trip. Then sweep the Laplacian variance across
> subjects with different contrast, stroke width and blur radius, so the blur threshold
> is chosen from numbers.

Purpose: replace "it feels fast" and "90 sounds right" with measurements. Kept: 2.31 ms
per frame, 3.74 ms isolate round trip, and the sweep that showed a slightly defocused
frame measures 240 and passes the plan's starting threshold of 90.

### 6. UI and gate wiring

> Wire the camera preview to the frame stream: analyse every third frame, drop frames
> while an analysis is in flight, run it with `Isolate.run`, feed the results to the gate,
> render one chip per result plus the failing reasons, and enable capture only when the
> gate is open. Save the full-resolution still, not the ROI, and show the four metric
> values from the moment of capture.

Purpose: the app itself. Kept, including the fallback that pauses the image stream and
retries if the device refuses a still while streaming.

### 7. Platform config

> Add the camera permission and features to the Android manifest, lock the activity to
> portrait, add the iOS camera usage description.

Purpose: without the manifest permission the app crashes on the first frame. Kept.

### 8. Documentation

> Write the log from the notes taken as the work happened, append-only, with the
> decisions, the thresholds tried, and the honest gaps. Write MEASUREMENTS with the real
> numbers from this environment and the device table left empty. Write the defence notes
> with two lines per decision, five likely questions, and the exact steps to add a fifth
> check live. Keep the README short so it does not restate the log.

Purpose: the documents this file sits in. Kept.

### 9. Follow-up after the phone recording

> الـLevel: خليه ±3 درجات. 1.5 ضيق على إيد بتمسك موبايل، و3 لسه كفاية إن الصورة تبقى مستقيمة.\
> \
> الـGlare: سيبه زي ما هو. 0.9% عدّى و2.5% رفض، يعني العتبة حوالي 2%، ودي مش ضيقة أوي — الانعكاس بيفسد الصورة فعلاً.\
> \
> بقول للـagent يظبط الـLevel على 3 ويحدّث التستات والوثائق.

---

## What was thrown away

- The first blur threshold idea: normalise the variance by ROI edge energy to make it
  scale independent. Dropped because the sweep showed the plain variance already
  separates sharp from clearly-soft, and a second normalisation would have been a second
  number to defend with no data behind it.
- An image-based tilt estimate (projection profile on the text rows). Cut for time; it is
  written down in the log as the next thing to try, with the reason.
- A persistent worker isolate instead of `Isolate.run`. Measured the round trip first: at
  10 analyses per second it is under 4% of the wall clock, so the extra machinery would
  not have earned its keep in a three-hour build.
