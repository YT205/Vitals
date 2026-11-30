import SwiftUI
import UIKit

/// Full-screen, always-awake recorder for the phone sitting on the weight
/// stack. Watch sets start and stop it automatically; manual controls work
/// without the watch.
struct StackRecorderView: View {
    private var recorder: StackRecorder { .shared }

    @State private var manualExercise = ""
    @State private var manualSetNumber = 1
    @State private var manualReps = 10

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            status
            Spacer()
            manualControls
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .navigationTitle("Stack Recorder")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            recorder.arm()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            recorder.disarm()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: recorder.lastExerciseName) { _, name in
            if !name.isEmpty { manualExercise = name }
        }
        .sheet(isPresented: Binding(
            get: { recorder.awaitingReps != nil },
            set: { if !$0 && recorder.awaitingReps != nil { recorder.discardManual() } }
        )) {
            repsSheet
        }
    }

    // MARK: - Status

    @ViewBuilder
    private var status: some View {
        if !recorder.isAvailable {
            Label("Motion sensors unavailable", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        } else if let set = recorder.active {
            VStack(spacing: 10) {
                Label("Recording", systemImage: "circle.fill")
                    .font(.headline)
                    .foregroundStyle(.red)
                Text(set.exerciseName)
                    .font(.title.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text("Set \(set.setNumber)" + (set.fromWatch ? " · from watch" : ""))
                    .foregroundStyle(.secondary)
                TimelineView(.periodic(from: set.startedAt, by: 0.5)) { context in
                    let elapsed = Int(context.date.timeIntervalSince(set.startedAt))
                    VStack(spacing: 4) {
                        Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                            .font(.system(size: 56, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text("\(recorder.sampleCount) samples")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("Waiting for a watch set")
                    .font(.title3.weight(.medium))
                if let last = recorder.lastStatus {
                    Text(last)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    // MARK: - Manual

    @ViewBuilder
    private var manualControls: some View {
        let manualActive = recorder.active.map { !$0.fromWatch } ?? false
        VStack(spacing: 12) {
            if recorder.active == nil {
                TextField("Exercise", text: $manualExercise)
                    .textFieldStyle(.roundedBorder)
                    .foregroundStyle(.primary)
                Stepper("Set \(manualSetNumber)", value: $manualSetNumber, in: 1...20)
            }

            if recorder.active == nil {
                Button {
                    recorder.startManual(exerciseName: manualExercise, setNumber: manualSetNumber)
                } label: {
                    Label("Start Manually", systemImage: "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!recorder.isAvailable)
            } else if manualActive {
                Button {
                    recorder.stopManual()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
    }

    private var repsSheet: some View {
        NavigationStack {
            Form {
                Stepper("\(manualReps) reps", value: $manualReps, in: 0...100)
            }
            .navigationTitle("Reps Done")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard", role: .destructive) { recorder.discardManual() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        recorder.saveManual(reps: manualReps)
                        manualSetNumber += 1
                    }
                }
            }
        }
        .presentationDetents([.height(200)])
    }
}

#Preview {
    NavigationStack {
        StackRecorderView()
    }
}
