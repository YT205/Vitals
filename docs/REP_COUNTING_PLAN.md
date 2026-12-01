# Automatic Rep Counting — Plan

Status: planning. Branch: `feature/rep-counting`.

## Goal

Press play at the start of a set on the watch → reps are counted
automatically → the live count shows on the watch → at set end the count
pre-fills the set, and reps and weight stay editable on the watch.

## Decisions

- Watch is worn on the **left wrist**.
- The rep count is shown **on the watch only**. The phone's own
  active-workout screen is unchanged.
- **Incline dumbbell press** is the main wrist-counted exercise. Both arms
  move together, so the left wrist sees every rep.
- **Everything else uses the phone on the weight stack.**
- Stack travel differs per exercise (range of motion, 2:1 cable ratios), so
  stack counting is **calibrated per exercise** and also adapts within each
  set. There is no global threshold.

## Counting modes (per exercise)

| Mode | Sensor | Setup | Notes |
|---|---|---|---|
| Off | — | — | Manual entry, as today |
| Wrist | Watch motion (50 Hz) | Train once on the watch (5–10 demo reps) | Motion fingerprint (below) |
| Stack | iPhone motion on the top plate | Calibrate once on the phone (3 reps) | Measures vertical travel; MagSafe sticks to steel plates |

Stored on `Exercise` (optional fields, so SwiftData migrates without extra
code): `repCountingModeRaw: String?`, `motionProfile: Data?`. Templates
refer to exercises by name, so one training session covers every template
that uses the exercise.

## Wrist counting (incline dumbbell press)

Training on the watch: "Do N reps" → record → you confirm the count →

1. Convert the samples to a gravity-referenced frame, so how the watch sits
   on the wrist doesn't matter.
2. Find the dominant movement direction and project the motion onto it.
3. Band-pass filter around the rep frequency found by autocorrelation.
4. Save the fingerprint: direction, filter band, rep duration range,
   minimum peak size (a fraction of the demo's), and the average waveform
   of one rep.
5. Replay the demo through the counter and show "counted 9/10". If the
   fingerprint is weak, ask for more reps.

Live counting uses peak detection with hysteresis plus a duration gate. Each
candidate rep is checked against the average waveform (correlation or DTW,
a stretch-tolerant waveform comparison), which rejects unracking, fidgeting
and walking.

## Stack counting (all other exercises)

The top plate always travels the full range, whatever pin is selected, so
travel depends on the exercise and machine, not the weight.

- Signal: vertical acceleration in a gravity-referenced frame, high-pass
  filtered, integrated to velocity and then displacement, reset at each
  turnaround (zero velocity). This removes drift from integration.
- **Calibration** (in the phone workout editor, phone on the stack, 3 reps):
  stores typical travel and rep duration for that exercise.
- **Live threshold** = about 45% of calibrated travel, with hysteresis.
  After the first 2 reps of a set it adapts toward that set's own measured
  travel, which handles fatigue, partial reps and a slightly different
  machine.
- Uncalibrated fallback: the threshold comes from the largest movement seen
  so far in the set, and the first rep is counted afterwards.

### Watch ↔ phone flow during a set

1. You open the phone app and leave it on the stack. When a watch workout
   with stack exercises is running, the phone shows a dim, always-awake
   "On Stack" screen. The phone app has to stay open: iOS doesn't allow
   background motion counting.
2. Watch `startSet()` → live message to the phone: start counting, with
   the exercise name and calibration.
3. The phone sends each rep count back as it happens, and the watch shows
   it. The watch shows a "Phone ✓" indicator. If the phone can't be
   reached, that set falls back to manual entry.
4. Watch `endSet()` → phone stops and sends its final count.

## Watch UI changes

- `CurrentSetPage`: large live rep number during the set, with a light
  wrist tap per rep (optional).
- At set end, the counted reps fill the set row. The existing
  `EditSetSheet` corrects reps and weight.
- Training screen (wrist mode): launched from the phone editor's
  **Train** button (the phone opens the watch app via Apple Health's
  watch-app launch call), or directly from the watch.

## Phone UI changes

- `TemplateEditorView`, per exercise: counting-mode picker and a
  **Train** (wrist) or **Calibrate** (stack) button, plus a status badge
  such as "Trained · 9/10".
- New "On Stack" counting screen and calibration screen.

## Sync changes (`WorkoutSyncModels.swift`), all new fields optional

- `SyncTemplateItem.repCountingMode`, plus a fingerprint/calibration list
  keyed by exercise name, sent with the template library.
- `SyncPerformedSet.countedReps`, so you can see how often the count was
  corrected and use that for tuning.
- New live messages: `stackStart`, `stackRep`, `stackStop`.
- Raw motion recordings → phone via `transferFile` (for tuning).

## Shared code

`Vitals/Core/Motion/` is pure Swift with no UI, shared by the watch and the
phone through the per-file list in `project.yml`:
`MotionRecording` (Codable samples), `MotionRecorder` (CMMotionManager),
`RepCounter` (wrist), `StackRepCounter`, `MotionProfile`.

## Build order

0. ✅ Baseline: builds clean on Xcode 27.2.
1. ✅ (built, untested on device) **Recording mode (de-risk).** The watch records raw motion per set
   during workouts; the phone records stack sets from a simple screen.
   Recordings sync to the phone and show up in the Files app. Collect
   incline dumbbell and 4–5 stack exercises over one or two sessions.
2. **Counting engines + replay tests.** First test target: recordings with
   known rep counts → assert counted == actual. All tuning happens here.
   The simulator has no motion sensors.
3. ✅ (partly) Per-exercise mode picker: a Manual / Wrist / Stack pill on each
   exercise header in the workout editor, stored on `Exercise`, synced to the
   watch (`SyncTemplateItem.repCountingModeRaw`) and shown under the exercise
   name on the watch. **Stack calibration: skipped for now**. The stack
   counter adapts per set, and calibration gets added only if replay tests
   show a machine that needs it. Still to do: the wrist Train flow.
   Original step: Training and calibration flows, profile storage, and sync.
4. Live wrist counting in watch workouts, pre-fill, edit, and logging of
   the counted reps.
5. Live stack counting (On Stack screen and watch messaging).
6. Polish: auto-detect when a set ends, re-train, accuracy per exercise,
   battery check (sensors only run during sets).

## Built so far (2026-11-30)

- `StackRepCounter` (adaptive, see the file header) with `VitalsTests`
  replay tests on synthetic stack motion. Needs re-tuning on real
  recordings.
- **Phone workout, Stack exercises:** pressing play on a set opens a
  full-screen live count (`StackCountingView`). **Done** writes the count
  into the set's reps (still editable) and starts rest. **Count Manually**
  closes it. Each counted set is saved as a recording with `countedReps`,
  and `actualReps` is filled in when the workout finishes.
- **Watch:** double tap (`handGestureShortcut(.primaryAction)`) starts a
  set, from idle or from rest.
- Not yet: live counting during *watch* workouts (phone sends counts to the
  watch), and the wrist counter.

## Step 1 — what's built

- Watch: every set started with **Start Set** records left-wrist motion at
  50 Hz (toggle: "Record motion" at the bottom of the workout list; a red
  REC shows during the set). Files are written when the workout ends, using
  the final reps/weight, so **correct the reps on the watch before Finish**.
  They go to the phone with `transferFile`.
- Phone: Settings › Rep Counting Lab › **Stack Recorder**. While open (the
  screen stays awake), watch sets start and stop it automatically and the
  watch shows a green "iPhone" badge. The confirmed reps are copied in
  when the watch file arrives. Manual Start/Stop plus a reps prompt works
  without the watch.
- Files: `Documents/MotionRecordings/*.json` (Files › On My iPhone ›
  Vitals), or export from the Lab. Format: `Vitals/Core/Motion/MotionRecording.swift`
  (column arrays, about 370 KB per minute).

### Gym session checklist

1. Phone in Stack Recorder, on the top plate (MagSafe mount if possible).
2. Start each set on the watch, do the reps, End Set; fix the reps on the
   watch if they differ from the plan.
3. Include a few awkward sets on purpose: a partial last rep, a pause
   mid-set, a re-grip.
4. Finish the workout on the watch, then check the Lab: watch and iPhone
   counts, and "Missing rep count" should be 0.

## Risks

- Unracking and picking up the dumbbells may count as a rep. Mitigations:
  the waveform match, ignoring motion before the first full rep, and
  editing after the set.
- The phone sliding on the plate. Use a MagSafe mount or ring, which sticks
  to steel.
- The phone must stay open and reachable for stack mode. The fallback is
  manual entry.
- Testing needs real devices, so each tuning round needs a gym session.
  Recordings plus replay tests keep that to a minimum.
