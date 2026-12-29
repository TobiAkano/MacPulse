import SwiftUI

struct StartupAgentsView: View {
    let sample: Bool
    @State private var service = StartupManagerService()
    @State private var report = StartupReport()
    @State private var busy = false
    @State private var failure: String?
    @State private var pending: StartupItem?

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("At next login", systemImage: "power")
                        .font(.headline)
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await refresh() }
                    }
                    .disabled(busy || sample)
                }
                Text("Changes apply at your next login. Running apps and loaded agents stay untouched. MacPulse saves a local backup before disabling an item.")
                    .foregroundStyle(.secondary)
                if sample {
                    Text("Turn off sample data in Settings to inspect startup items.")
                } else {
                    if let failure { Text(failure).foregroundStyle(.orange) }
                    ForEach(report.notices, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
            }
            if !sample {
                items(.login)
                items(.agent)
            }
        }
        .formStyle(.grouped)
        .task(id: sample) { if !sample { await refresh() } }
        .confirmationDialog(pending?.enabled == true ? "Disable at next login?" : "Enable at next login?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { item in
            Button(item.enabled == true ? "Disable" : "Enable") {
                Task { await refresh(changing: item) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("\(item.label)\n\(item.executable)")
        }
    }

    private func items(_ kind: StartupItem.Kind) -> some View {
        let rows = report.items.filter { $0.kind == kind }
        return Section {
            if rows.isEmpty && !busy {
                Text("No items to show").foregroundStyle(.secondary)
            }
            ForEach(rows) { item in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.label).font(.headline)
                        if !item.executable.isEmpty { Text(item.executable).textSelection(.enabled) }
                        if let plist = item.plist { Text(plist.path).textSelection(.enabled) }
                        HStack {
                            Text(item.status)
                            if let lock = item.lock { Label(lock, systemImage: "lock.fill") }
                        }
                        .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    Spacer()
                    Toggle(item.label, isOn: Binding(get: { item.enabled == true }, set: { _ in pending = item }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(busy || item.lock != nil || item.enabled == nil)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("\(kind.rawValue) (\(rows.count))").monospacedDigit()
        } footer: {
            if kind == .login {
                Text("Shows Login Items available through System Events and items disabled here. Manage other background items in System Settings.")
            } else {
                Text("Only user plists in ~/Library/LaunchAgents are shown. Loaded means registered with launchd in this session.")
            }
        }
    }

    private func refresh(changing item: StartupItem? = nil) async {
        guard !busy, !sample else { return }
        busy = true
        defer { busy = false }
        failure = nil
        if let item, let enabled = item.enabled {
            do { try await service.setEnabled(!enabled, for: item) }
            catch { failure = error.localizedDescription }
        }
        report = await service.scan()
    }
}
