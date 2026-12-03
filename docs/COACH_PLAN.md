# Coach (progressive overload) — Plan

Status: built 2026-12-03 (steps 1–5). Untested on device.

Where it lives: `Core/Coaching/ProgressionCoach.swift` (the rule, shared with
the watch), `CoachSupport.swift` (plan glue), the editor's REPS pill and the
⋯ › Weight Step menu, `ActiveWorkoutView` (coach line, Apply, goals, toast,
finish summary), `StackCountingView` (goal and colours), and the watch's
current-set card. Tests: `VitalsTests/ProgressionCoachTests.swift`.

## Idea

Each exercise in a workout can have a **rep range** (e.g. 5–8, 8–12). The app
acts as a coach: beat last time by one rep, and once you reach the top of the
range, go up in weight next workout and start again at the bottom.

## Decisions (2026-12-03)

- **Bump rule:** if **any one working set** reaches the top of the range,
  **every set** goes up by the exercise's weight step next workout, and the
  rep target drops to the bottom of the range.
- **Timing:** bumps apply **next workout**. Today's remaining sets stay as
  planned.
- **Boxes show last time's numbers.** The target is a separate badge, and
  tapping the badge fills in the target.
- **Weight step is set per exercise** (stacks and dumbbell racks jump
  differently). The default is 5 lb, or 2.5 kg in kg mode.

## The rule (pure function, shared with the watch)

Inputs: last time's working sets for the exercise (warmups excluded), the
range [low, high], and the weight step.

| Last time | Today's target (every set) | Badge |
|---|---|---|
| Any set reps ≥ high | weight + step, reps = low | ↑ +5 lb |
| Otherwise, per set | same weight, reps = clamp(last + 1, low…high) | +1 rep / goal 9 |
| No data (first time, reps 0) | same weight, reps = low | goal 8 |
| No weight logged (0) | reps target only; never suggests a bump | +1 rep |

"Last time" = the plan's numbers. After every workout the plan is already
rewritten with what you actually did (existing write-back), so the plan *is*
last time. Caveat: if "Update plan with today's numbers" was switched off on
the finish sheet, the coach compares against the older numbers. That's
consistent with what the boxes show.

No change to write-back. The plan keeps recording performance, and the coach
re-derives targets from it each workout.

## Data

- `TemplateItem.repRangeLow: Int?`, `repRangeHigh: Int?`. Set per exercise
  per workout (a heavy day and a light day can differ). Nil means no
  coaching. Optional fields, so the stored data migrates automatically.
- `Exercise.weightStepKg: Double?`. Set per exercise everywhere. Nil means
  the default (5 lb or 2.5 kg, depending on the units setting). Target
  weights snap to the step grid in display units, so you get 55 lb rather
  than 54.98.
- Sync: `SyncTemplateItem.repRangeLow/High` and `weightStepKg` (optional).
  The watch runs the same `ProgressionCoach` function.

## Workout editor

- The **REPS** column title becomes a tappable pill (like the rest-time
  pill): `8–12 ⌄`. Presets: 3–5, 5–8, 6–10, 8–12, 10–15, 15–20, Custom…, Off.
- ⋯ menu › **Weight step: 5 lb** (1 / 2.5 / 5 / 10 lb, or 1 / 1.25 / 2.5 /
  5 kg).

## Live workout (phone)

- **Exercise header coach line:**
  - "🎯 8–12 · one more rep each set", or
  - "↑ Top of range last time: go up 5 lb today" with an **Apply** button
    that fills every set with weight + step and reps = low.
- **Per set:** a small target under the reps box (e.g. `goal 9`). Tapping
  it fills the box with the target.
- **When a set is marked done:**
  - beat last time → green ✓ and "Beat last time";
  - reached the top of the range → "Top of range: weight goes up next time".
- **Finish sheet summary:** "Beat last time on 7 of 9 sets · Lat Pulldown
  and Incline DB Press go up next time."

## Rep counter screen (stack mode)

- Under the big count: **Goal 9 · Last 8**.
- The count turns **green** when it reaches the goal ("Beat last time!").
- At the top of the range: "Top of range: go up next time" (gold).
- On a bump day: "New weight: aim for 8+".

## Watch (later phase)

- The current-set card shows the goal ("goal 9" / "↑ new weight").
- Same top-of-range note after the set.

## Build order

1. `ProgressionCoach` (pure) and unit tests for the rule table above,
   including the bump rule, clamping, first time, zero weight, and
   lb/kg snapping.
2. Data fields, plus the editor range pill and weight-step menu.
3. Live workout: coach line, Apply, per-set goal, done feedback, finish
   summary.
4. Rep counter goal display.
5. Watch sync and display.

## Open questions

- Should **warmup sets** (flame swipe) be excluded from "any set hit the
  top"? Assumed yes.
- If you **did** go up in weight mid-workout and hit the bottom of the
  range, does that count as progress? Assumed yes: the next target uses
  the new weight.
