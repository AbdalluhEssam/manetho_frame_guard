# Defence notes

Two lines per decision for the call, the five questions most likely to come, and the
exact steps for adding a fifth check live.

---

## Decisions, two lines each

**60% centre crop, box downscaled to 320x240.**
Constant cost no matter what resolution the camera streams at, and the crop follows the
subject. A fixed 320x240 crop would be 2% of a 1080p frame, i.e. the middle of the coin.

**Grayscale only, from the Y plane.**
All four failure modes are visible in luma, and the Y plane is already there in the
stream, so there is no colour conversion on the hot path. Cost: a colour cast is invisible.

**Brightness = mean luma plus clipped fractions.**
The mean describes the crop; the clipped fractions catch what the mean hides, e.g. half
the frame black and half blown averages to a comfortable 100. There is a test for exactly
that frame.

**Blur = variance of the 4-neighbour Laplacian, integer maths.**
The cheapest real sharpness measure, and one number you can quote. It is scale
dependent, so it is only valid on this exact 320x240 pipeline, and it cannot tell a
smooth surface from a soft one.

**Glare = clipped fraction plus the longest unbroken run.**
A lamp reflection is one blob; stone grain is scattered. The run-length test is what
separates them, and a 1-pixel-wide 120-pixel streak fails on run length alone.

**Tilt from the accelerometer, not from the image.**
Exact and free for the phone's attitude; an edge-orientation estimate for the subject's
baseline costs most of the time budget. Cost: if the phone is level but the plaque is
crooked, this check says nothing.

**Roll = atan2(x, sqrt(y²+z²)); pitch only while upright.**
That form is the angle of the device's x axis away from horizontal, so it works on a
wall and flat over a coin. Pitch means nothing over a coin, so it is skipped there and
the chip says so.

**Gate: 8 clean analysed frames AND 500 ms to open, 3 bad frames to close.**
Asymmetric on purpose: slow to open stops the button flickering on a lucky frame, slower
to close means one noisy frame does not kill a good shot. About 0.8 s at 10 analyses per
second, which is roughly how long a person holds still anyway.

**Analysis in a background isolate, every third frame, dropped not queued.**
The preview thread never does pixel maths, and a slow frame costs one dropped analysis
instead of a growing backlog. Measured 2.3 ms of maths and 3.7 ms round trip on a
desktop, so there is an order of magnitude of headroom.

**The registry list is the only registration point.**
A fifth check is one new file, one import, one list entry. The analyzer loops the list,
the overlay renders one chip per result, the gate ANDs the booleans.

---

## Five questions they will probably ask

**1. Why not on-device ML or AR?**
These four failure modes are geometric and photometric, so a learned model would be a
heavier way to get the same answer, and it would need labelled frames from the actual
surfaces. If false alarms stay high after tuning, a small quality classifier is the next
step, trained on frames this app already logs.

**2. Why 90 for the blur threshold?**
From a sweep through the real pipeline: sharp high contrast 2637, sharp low contrast 251,
clearly defocused 84, slightly defocused 240. 90 rejects visible defocus and still passes
low-contrast stone; higher would reject the grey inscription under room light. It is a
floor to be set properly from device frames, and the sweep is in MEASUREMENTS.md.

**3. What if the plaque is crooked but the phone is level?**
Not caught, and I would say so plainly: the tilt check measures the phone, not the
subject. The fix is a baseline estimate from the image, e.g. a Hough or projection
profile on the text rows, which is the first thing I would add with more time.

**4. Why a dwell gate instead of just a threshold?**
A threshold alone makes the button flicker at 10 analyses per second, which reads as
broken. Requiring 8 clean frames and half a second makes it feel deliberate, and closing
after three bad frames keeps it responsive when the light actually goes away.

**5. What breaks on a coin at 10-15 cm?**
Three things: magnification raises the Laplacian variance, so a slightly soft close-up
passes; metal is specular, so glare is normal rather than an error; and autofocus may sit
inside the minimum focus distance. The crop and the run-length glare test help; the real
answer is a separate close-work threshold, and that needs device numbers.

**If asked "what is the weakest part?"** The blur threshold's calibration, and the fact
that tilt knows nothing about the subject. Both are in the log with the numbers.

---

## Adding a fifth check live

Say this while doing it. Three edits, and nothing in the gate, the analyzer or the UI
changes, because all three work from the registry.

**1. New file, `lib/analysis/checks/edge_energy_check.dart`** (or whatever the new check
is). This example fails when the subject is too small in frame: it reuses the existing
`measureBlur` maths, so it needs no new pixel code.

```dart
import '../frame_check.dart';
import '../frame_metrics.dart';

// Threshold as a constant at the top, so a tune is a one-line diff.
const double kMinEdgeEnergy = 4.0;

class EdgeEnergyCheck extends FrameCheck {
  const EdgeEnergyCheck();

  @override
  String get id => 'edge_energy';

  @override
  String get label => 'Subject';

  @override
  int get severity => 4; // after tilt, so it never outranks the four existing reasons

  @override
  CheckResult evaluate(FrameSample sample) {
    final stats = measureBlur(sample.gray, sample.width, sample.height);
    final passed = stats.meanAbsLaplacian >= kMinEdgeEnergy;
    return CheckResult(
      id: id,
      label: label,
      passed: passed,
      value: stats.meanAbsLaplacian,
      unit: '',
      message: passed ? 'Subject fills the frame' : 'Move closer: too little detail',
      severity: severity,
      detail: 'mean |L| ${stats.meanAbsLaplacian.toStringAsFixed(2)}',
    );
  }
}
```

**2. Register it.** Two lines in `lib/analysis/check_registry.dart`:

```dart
import 'checks/edge_energy_check.dart';
// ...
const List<FrameCheck> kFrameChecks = <FrameCheck>[
  BrightnessCheck(),
  BlurCheck(),
  GlareCheck(),
  TiltCheck(),
  EdgeEnergyCheck(), // <- the new one
];
```

**3. Run it.** `flutter test` (the registry test asserts the count and the ids, so it
will fail until the new check is added to the expectation too, which is the guard
working), then `flutter run`. The new chip appears in the overlay, the gate ANDs it, and
the capture dialog lists it.

**If the new check needs data the sample does not carry** (a timestamp, the previous
frame, a second sensor): add the field to `FrameSample` in `frame_check.dart` and to
`YPlaneFrame` plus the call in `analyzeYPlaneFrame` in `frame_analyzer.dart`. Three small
edits, and the isolate boundary stays explicit.

**If the new metric should be informational and not block capture:** return
`passed: true` with the message carrying the warning. The chip still turns amber-able
by message, and the gate ignores it. One line, no structural change.

**If they change the gate instead** (e.g. "only the new check needs to pass"): that is
`quality_gate.dart`, one condition inside `update`. The per-check results are already
there, so it is `report.resultFor('edge_energy')!.passed` in the condition.
