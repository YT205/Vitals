import SwiftUI

/// Data collection for automatic rep counting: opens the stack recorder and
/// lists every recording (watch wrist + phone stack) with export.
struct RepLabView: View {
    @Environment(AppSettings.self) private var settings

    private var store: MotionRecordingStore { .shared }

    @State private var confirmDeleteAll = false
    @AppStorage(PhoneSyncService.recordWristMotionKey) private var recordWristMotion = true

    private var watchCount: Int { store.entries.filter { $0.header.source == .watch }.count }
    private var phoneCount: Int { store.entries.filter { $0.header.source == .phone }.count }
    private var missingReps: Int { store.entries.filter { $0.header.actualReps == nil }.count }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    StackRecorderView()
                } label: {
                    Label("Stack Recorder", systemImage: "square.stack.3d.up")
                }
                Toggle(isOn: $recordWristMotion) {
                    Label("Record Wrist Motion on Watch", systemImage: "applewatch")
                }
                .onChange(of: recordWristMotion) {
                    PhoneSyncService.shared.pushTemplates(settings: settings)
                }
            } footer: {
                Text("Saves wrist motion during watch sets, for tuning the wrist rep counter.")
            }

            Section {
                LabeledContent("Watch (wrist)", value: "\(watchCount)")
                LabeledContent("iPhone (stack)", value: "\(phoneCount)")
                if missingReps > 0 {
                    LabeledContent("Missing rep count", value: "\(missingReps)")
                        .foregroundStyle(.orange)
                }
                if !store.entries.isEmpty {
                    ShareLink(items: store.urls) {
                        Label("Export All", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("Recordings")
            } footer: {
                Text("Files › On My iPhone › Vitals › MotionRecordings")
            }

            if !store.entries.isEmpty {
                Section {
                    ForEach(store.entries) { entry in
                        row(entry.header)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            store.delete(store.entries[index])
                        }
                    }

                    Button("Delete All", role: .destructive) {
                        confirmDeleteAll = true
                    }
                }
            }
        }
        .navigationTitle("Rep Counting Lab")
        .onAppear { store.refresh() }
        .refreshable { store.refresh() }
        .confirmationDialog(
            "Delete all \(store.entries.count) recordings?",
            isPresented: $confirmDeleteAll,
            titleVisibility: .visible
        ) {
            Button("Delete All", role: .destructive) { store.deleteAll() }
        }
    }

    private func row(_ header: MotionRecordingHeader) -> some View {
        HStack(spacing: 10) {
            Image(systemName: header.source == .watch ? "applewatch" : "iphone")
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(header.exerciseName)
                    .font(.subheadline.weight(.medium))
                Text(header.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("Set \(header.setNumber)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let reps = header.actualReps {
                    Text("\(reps) reps")
                        .font(.subheadline.monospacedDigit())
                } else {
                    Text("reps ?")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        RepLabView()
            .environment(AppSettings())
    }
}
