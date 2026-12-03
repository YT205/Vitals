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
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: counting.count)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel("\(counting.count) reps")

                if active.plannedReps > 0 {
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
}
