import SwiftUI

struct GamingModeView: View {
    let manager: GamingModeManager
    let sample: Bool
    @State private var entry = ""

    var body: some View {
        Form {
            Section {
                GamingControls(manager: manager, sample: sample)
                    .padding(.vertical, 6)
            }
            if let session = manager.session {
                Section("Session snapshot · \(session.date.formatted())") {
                    ForEach(session.apps) { app in
                        LabeledContent(app.name, value: app.status.rawValue)
                    }
                }
            }
            Section {
                HStack {
                    TextField("App name or bundle identifier", text: $entry)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(GamingApp.key(entry).isEmpty)
                }
                ForEach(manager.allowlist, id: \.self) { item in
                    HStack {
                        Text(item)
                        Spacer()
                        Button { manager.remove(item) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove \(item) from allowlist")
                    }
                }
            } header: {
                Text("Allowlist")
            } footer: {
                Text("These apps stay open. Changes apply to the next review. Protected macOS processes always stay locked.")
            }
            .disabled(manager.busy)
        }
        .formStyle(.grouped)
        .monospacedDigit()
    }

    private func add() {
        manager.add(entry)
        entry = ""
    }
}

struct GamingControls: View {
    let manager: GamingModeManager
    let sample: Bool
    @State private var confirmDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Gaming Mode", systemImage: "gamecontroller.fill").font(.headline)
                Spacer()
                if manager.busy {
                    ProgressView().controlSize(.small)
                } else if manager.session?.active == true {
                    Text("Active").foregroundStyle(.green)
                }
            }
            if sample {
                Text("Turn off sample data in Settings to use Gaming Mode.")
            } else if manager.busy {
                Text("Updating session…")
            } else if let session = manager.session {
                if !session.pending.isEmpty {
                    Text("Restore exits Gaming Mode and reopens missing apps. Unsaved work and windows may not return.")
                    Button("Restore Previous Apps") { Task { await manager.restore() } }
                        .buttonStyle(.borderedProminent)
                }
                if session.active {
                    Button("Exit Gaming Mode") { manager.exit() }
                        .help("Exit now and restore apps later")
                } else {
                    if session.apps.contains(where: { $0.status == .failed }) {
                        Text("Some apps couldn’t reopen. Retry or check their installation.")
                    }
                    Button("Discard Snapshot…") { confirmDiscard = true }
                        .confirmationDialog("Discard the saved list of apps?", isPresented: $confirmDiscard,
                                            titleVisibility: .visible) {
                            Button("Discard Snapshot", role: .destructive) { manager.discard() }
                        }
                }
            } else if manager.review != nil {
                let apps = manager.candidates
                if apps.isEmpty {
                    Text("No eligible apps to quit.")
                } else {
                    Text("Ask \(apps.count) apps to quit? Save your work first. Apps that don’t quit will stay open.")
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(apps) { app in
                                HStack {
                                    Text(app.name).help(app.path)
                                    Spacer()
                                    Button("Keep") { manager.add(app.name) }
                                        .help("Add to allowlist and reset review")
                                }
                            }
                        }
                    }
                    .frame(height: min(150, CGFloat(apps.count) * 32))
                }
                HStack {
                    Button("Start Gaming Mode") { Task { await manager.start() } }
                        .buttonStyle(.borderedProminent)
                    Button("Cancel") { manager.cancel() }
                }
            } else {
                if let message = manager.message { Text(message) }
                Text("Review which apps to quit before playing. MacPulse won’t force quit apps.")
                Button("Review Apps…") { Task { await manager.prepare() } }
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}
