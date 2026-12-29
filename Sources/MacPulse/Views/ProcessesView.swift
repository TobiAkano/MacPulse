import SwiftUI

struct ProcessesView: View {
    private enum Mode: String, CaseIterable {
        case grouped = "Grouped Apps"
        case raw = "Raw Processes"
    }

    let sample: Bool
    let advisor: AIAdvisorService
    @State private var advising = false
    @State private var service = ProcessMonitorService()
    @State private var snapshot: ProcessSnapshot?
    @State private var mode = Mode.grouped
    @State private var query = ""
    @State private var selection: ProcessRecord.ID?
    @State private var showInspector = false
    @State private var sortOrder = [KeyPathComparator(\ProcessRow.cpu, order: .reverse)]
    @State private var failed = false

    private var rows: [ProcessRow] {
        guard let snapshot else { return [] }
        let source = mode == .grouped ? snapshot.grouped : snapshot.raw
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return source.filter { row in
            filter.isEmpty || row.name.localizedCaseInsensitiveContains(filter)
                || String(row.pid).contains(filter)
        }.sorted(using: sortOrder)
    }

    var body: some View {
        let visible = rows
        let current = visible.first { $0.id == selection }

        VStack(spacing: 0) {
            HStack {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                Spacer()
                Button { advising.toggle() } label: {
                    Label("Advisor", systemImage: "sparkles")
                }
                .help("Scenario advisor")
                .popover(isPresented: $advising) {
                    AdvisorPanel(advisor: advisor).padding(18).frame(width: 540)
                }
                Button {
                    showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .labelStyle(.iconOnly)
                .disabled(current == nil)
                .help("Toggle process inspector")
            }
            .padding(12)
            Divider()
            processTable(visible)
                .overlay {
                    if failed {
                        ContentUnavailableView("Process list unavailable", systemImage: "exclamationmark.triangle",
                            description: Text("Retrying in two seconds."))
                    } else if snapshot == nil {
                        ProgressView("Reading processes…")
                    } else if visible.isEmpty {
                        if query.isEmpty {
                            ContentUnavailableView("No running apps", systemImage: "square.stack")
                        } else {
                            ContentUnavailableView.search(text: query)
                        }
                    }
                }
            Divider()
            HStack {
                Text("\(visible.count) \(mode == .grouped ? "apps" : "processes")")
                Spacer()
                if snapshot != nil { SourceLabel(sample: sample) }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .searchable(text: $query, prompt: "Name or PID")
        .inspector(isPresented: $showInspector) {
            if let current {
                ProcessInspector(row: current, service: service, sample: sample) { member in
                    query = ""
                    mode = .raw
                    selection = member.id
                }
                .id(current.id)
                .inspectorColumnWidth(min: 230, ideal: 260, max: 350)
            }
        }
        .onChange(of: selection) { showInspector = selection != nil }
        .onChange(of: current?.id) {
            if current == nil { selection = nil }
        }
        .task(id: sample) { await monitor() }
    }

    private func processTable(_ visible: [ProcessRow]) -> some View {
        Table(visible, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 6) {
                    Image(systemName: row.app == nil ? "gearshape" : "app")
                        .foregroundStyle(.secondary)
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    if !row.members.isEmpty {
                        Text("\(row.members.count)").foregroundStyle(.secondary).font(.caption)
                    }
                    if row.isProtected {
                        Image(systemName: "lock.fill")
                            .accessibilityLabel("Protected system process")
                            .help("Protected system process")
                    }
                }
                .help(row.name)
            }
            .width(min: 100, ideal: 240)
            TableColumn("CPU", value: \.cpu) { row in
                Text(row.cpuLabel).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 62, ideal: 76)
            TableColumn("RAM", value: \.rss) { row in
                Text(row.ramLabel).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 78, ideal: 95)
            TableColumn("PID", value: \.pid) { row in
                Text(String(row.pid)).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 52, ideal: 62)
        }
        .monospacedDigit()
    }

    private func monitor() async {
        if sample {
            snapshot = .sample
            failed = false
            return
        }
        await service.monitor { reading in
            failed = reading == nil
            snapshot = reading
        }
    }
}

extension ProcessRow {
    var cpuLabel: String { String(format: "%.1f%%", cpu) }
    var ramLabel: String { ByteCountFormatter.string(fromByteCount: rss, countStyle: .memory) }
}
