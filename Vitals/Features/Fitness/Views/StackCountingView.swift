import SwiftUI

/// Full-screen live rep count while the phone sits on the weight stack.
/// Big enough to read from the bench; Done fills the set with the count.
struct StackCountingView: View {
    private var counting: StackCountingService { .shared }

    var body: some View {
        VStack(spacing: 12) {
            if let active = counting.active {
                HStack {
                    Label("Stack", systemImage: "square.stack.3d.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    TimelineView(.periodic(from: active.startedAt, by: 1)) { context in
                        let elapsed = max(0, Int(context.date.timeIntervalSince(active.startedAt)))
                        Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Text(active.exerciseName)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text("Set \(active.setNumber)")
                    .foregroundStyle(.secondary)

                Text("\(counting.count)")
                    .font(.system(size: 180, weight: .bold, design: .rounded))
                    .foregroundStyle(countColor(active.coach))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: counting.count)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel("\(counting.count) reps")

                if let coach = active.coach {
                    coachLines(coach)
                } else if active.plannedReps > 0 {
                    Text("of \(active.plannedReps) planned")
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    counting.stopForFinish()
                } label: {
                    Text("Done")
                        .font(.title3.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)

                HStack {
                    // Play pressed by mistake: back to not started.
                    Button("Cancel Set", role: .destructive) {
                        counting.cancelSet()
                    }
                    .foregroundStyle(.red)

                    Spacer()

                    // Keep the set running, just without counting.
                    Button("Count Manually") {
                        counting.cancel()
                    }
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    // MARK: - Coach

    /// White until the goal, green at the goal (beat last time), gold at
    /// the top of the range (weight goes up next time).
    private func countColor(_ coach: StackCountingService.CoachGoal?) -> Color {
        guard let coach else { return .white }
        if counting.count >= coach.topOfRange { return .yellow }
        if counting.count >= coach.goalReps { return .green }
        return .white
    }

    @ViewBuilder
    private func coachLines(_ coach: StackCountingService.CoachGoal) -> some View {
        VStack(spacing: 6) {
            Text(coach.lastReps > 0 && !coach.bump
                 ? "Goal \(coach.goalReps) · Last \(coach.lastReps)"
                 : "Goal \(coach.goalReps)")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)

            Group {
                if counting.count >= coach.topOfRange {
                    Label("Top of range · go up next time", systemImage: "arrow.up.circle.fill")
                        .foregroundStyle(.yellow)
                } else if counting.count >= coach.goalReps {
                    Label(coach.bump ? "Goal hit at the new weight" : "Beat last time!", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                } else if coach.bump {
                    Label("New weight · aim for \(coach.goalReps)+", systemImage: "arrow.up.circle")
                        .foregroundStyle(.orange)
                } else {
                    let left = coach.goalReps - counting.count
                    Text("\(left) more to beat last time")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.headline)
            .animation(.snappy, value: counting.count)
        }
        .multilineTextAlignment(.center)
    }
}
