import SwiftUI

struct ProcessInspector: View {
    let row: ProcessRow
    let service: ProcessMonitorService
    let sample: Bool
    let inspect: (ProcessRecord) -> Void
    @State private var confirming = false
    @State private var status: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(row.name).font(.title2.bold()).textSelection(.enabled)
                LabeledContent("CPU", value: row.cpuLabel)
                LabeledContent("RAM", value: row.ramLabel)
                Text("CPU is per core. RAM is resident memory and may include shared pages.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                LabeledContent(row.members.isEmpty ? "PID" : "Main PID", value: String(row.pid))
                LabeledContent("Parent PID", value: String(row.process.parent))
                LabeledContent("User ID", value: String(row.process.uid))
                detail("Started", row.process.id.started)
                if let identifier = row.app?.bundleID { detail("Bundle ID", identifier) }
                detail("Executable", row.process.path)
                Divider()
                actions
                if !row.members.isEmpty {
                    Divider()
                    Text("Processes (\(row.members.count))").font(.headline)
                    ForEach(row.members) { member in
                        Button {
                            inspect(member)
                        } label: {
                            HStack {
                                Text(member.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(String(member.pid))
                                Image(systemName: "chevron.right").font(.caption)
                            }
                        }
                        .buttonStyle(.link)
                        .help("Show in Raw Processes")
                    }
                }
            }
            .padding(16)
        }
        .monospacedDigit()
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).font(.callout)
        }
    }

    @ViewBuilder private var actions: some View {
        if row.isProtected {
            Label("Protected system process", systemImage: "lock.fill")
        } else if sample || !row.canQuit {
            Label(sample ? "Sample data" : "Read only", systemImage: "lock")
                .foregroundStyle(.secondary)
        } else {
            Button("Quit App…") { confirming = true }
                .confirmationDialog("Quit \(row.name)?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Quit App", role: .destructive) {
                        Task {
                            do {
                                try await service.requestQuit(row)
                                status = "Quit requested."
                            } catch {
                                status = error.localizedDescription
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("MacPulse will ask the app to quit normally. It may prompt you to save changes.")
                }
            if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
        }
    }
}
