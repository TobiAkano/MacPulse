import SwiftUI

@MainActor @Observable
final class StorageController {
    private let scanner = DiskScannerService()
    private(set) var report: StorageReport?
    private(set) var undo: [StorageUndo] = []
    private(set) var message: String?
    private(set) var working = false
    private(set) var scanTask: Task<Void, Never>?
    private(set) var rows: [StorageItem] = []
    var selected: [String: StorageItem] = [:]
    var order = [KeyPathComparator(\StorageItem.bytes, order: .reverse)] {
        didSet { updateRows() }
    }
    private var sorting: Task<Void, Never>?

    private func updateRows() {
        sorting?.cancel()
        guard let report else { return }
        let current = category
        let comparators = order
        sorting = Task {
            let sorted = await scanner.sortedRows(report, category: current, order: comparators)
            guard !Task.isCancelled else { return }
            rows = sorted
            sorting = nil
        }
    }

    private func clearResults() {
        sorting?.cancel()
        sorting = nil
        rows = []
        report = nil
        selected.removeAll()
    }

    var category = StorageCategory.caches {
        didSet { rows = []; selected.removeAll(); updateRows() }
    }

    func scan() {
        guard !working, scanTask == nil else { return }
        clearResults()
        message = nil
        scanTask = Task(priority: .utility) {
            defer { scanTask = nil }
            do {
                let results = try await scanner.scan()
                try Task.checkCancellation()
                report = results
                updateRows()
            } catch is CancellationError {
                message = "Scan cancelled. No files were moved."
            } catch { message = error.localizedDescription }
        }
    }

    func loadUndo() async {
        do { undo = try await scanner.undoLog() }
        catch { message = error.localizedDescription }
    }

    func trashSelection() async {
        guard !working, scanTask == nil, !selected.isEmpty else { return }
        working = true
        defer { working = false }
        let ids = Array(selected.keys)
        selected.removeAll()
        var moved = 0
        var failure: String?
        for id in ids {
            do {
                try await scanner.moveToTrash(id)
                moved += 1
            } catch {
                failure = error.localizedDescription
                break
            }
        }
        clearResults()
        message = "Moved \(moved) of \(ids.count) to Trash. " + (failure ?? "Use Undo Log to restore.")
        await loadUndo()
    }

    func restore(_ entry: StorageUndo) async {
        guard !working, scanTask == nil else { return }
        working = true
        defer { working = false }
        do {
            try await scanner.restore(entry.id)
            clearResults()
            message = "Restored \(entry.original.lastPathComponent)."
        } catch { message = error.localizedDescription }
        await loadUndo()
    }
}

struct StorageView: View {
    @Bindable var model: StorageController
    let sample: Bool
    @State private var confirming = false
    @State private var showUndo = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                if let task = model.scanTask {
                    ProgressView().controlSize(.small)
                    Text("Scanning and comparing files…")
                    Spacer()
                    Button("Cancel") { task.cancel() }
                } else {
                    Button(model.report == nil ? "Scan Storage" : "Scan Again") { model.scan() }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Undo Log (\(model.undo.count))") { showUndo = true }
                }
            }
            .disabled(sample || model.working)
            if sample {
                Text("Turn off sample data in Settings to scan your files.")
            } else {
                if let message = model.message { Text(message).foregroundStyle(.secondary) }
                if let report = model.report {
                    results(report)
                } else {
                    ContentUnavailableView("Storage scan", systemImage: "internaldrive",
                        description: Text("Checks user caches, logs, developer data and possible app leftovers. Looks for large files and duplicates in Desktop, Documents, Downloads, Movies, Music and Pictures. Nothing is selected automatically."))
                }
            }
            if model.working { ProgressView() }
            Spacer(minLength: 0)
        }
        .padding(16)
        .monospacedDigit()
        .task { if !sample { await model.loadUndo() } }
        .sheet(isPresented: $showUndo) { undoSheet }
    }

    private func results(_ report: StorageReport) -> some View {
        let rows = model.rows
        let chosen = Array(model.selected.values)
        let total = chosen.reduce(Int64(0)) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 10) {
            Picker("Category", selection: $model.category) {
                ForEach(StorageCategory.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("Dry run · \(report.duplicateGroups) duplicate groups · \(report.extraCopies) extra copies")
                .font(.callout.weight(.medium))
            Text(hint).font(.callout).foregroundStyle(.secondary)
            Table(rows, sortOrder: $model.order) {
                TableColumn("Pick") { item in
                    Toggle("Select \(item.name)", isOn: Binding(
                        get: { model.selected[item.id] != nil },
                        set: { checked in
                            model.selected[item.id] = checked ? item : nil
                        }
                    ))
                    .labelsHidden()
                    .disabled(item.keeper)
                }.width(32)
                TableColumn("Name", value: \.name) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).lineLimit(1)
                        Text(item.id).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }.help(item.id)
                }
                TableColumn("Size", value: \.bytes) { item in
                    Text(StorageItem.size(item.bytes))
                }.width(84)
                TableColumn("Review") { item in
                    VStack(alignment: .leading) {
                        Text(item.safety).font(.callout)
                        if let group = item.duplicateGroup { Text("Group \(group)").font(.caption) }
                    }
                }.width(112)
                TableColumn("") { item in
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(.borderless)
                    .help("Reveal in Finder")
                    .accessibilityLabel("Reveal in Finder")
                }.width(28)
            }
            .overlay { if rows.isEmpty { Text("No matches").foregroundStyle(.secondary) } }
            HStack {
                Text("\(rows.count) items · \(chosen.count) selected · \(StorageItem.size(total))")
                Spacer()
                Button("Move to Trash…") { confirming = true }
                    .disabled(chosen.isEmpty)
            }
            if report.skipped > 0 {
                Text("\(report.skipped) inaccessible or incomplete entries skipped. Sizes are estimates.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(model.working)
        .sheet(isPresented: $confirming) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Move \(chosen.count) items to Trash?").font(.title3.bold())
                Text("Estimated size \(StorageItem.size(total)). Folders include all their contents. Quit affected apps first.")
                List(chosen) { item in Text(item.id).textSelection(.enabled) }
                HStack {
                    Spacer()
                    Button("Cancel") { confirming = false }
                    Button("Move to Trash", role: .destructive) {
                        confirming = false
                        Task { await model.trashSelection() }
                    }
                }
            }.padding(20).frame(width: 500, height: 330)
        }
    }

    private var hint: String {
        switch model.category {
        case .caches: "Caches can be rebuilt. Review logs before moving them to Trash."
        case .developer: "Estimated cache sizes. Tools may rebuild or download these files again."
        case .large: "Files of 100 MB or more. Click a column heading to sort."
        case .duplicates: "Matched by size and SHA-256. One copy per group is locked in both file lists."
        case .leftovers: "Possible leftovers only. No installed app matched these IDs. Review for saved settings or user data."
        }
    }

    private var undoSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Undo Log").font(.title2.bold())
            Text("Restore items while they remain in Trash. Existing files won’t be overwritten.")
            if let message = model.message { Text(message).foregroundStyle(.secondary) }
            List(model.undo) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.original.path).textSelection(.enabled)
                        Text(entry.date.formatted()).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restore") { Task { await model.restore(entry) } }
                        .disabled(model.working)
                }
            }
            Button("Done") { showUndo = false }.keyboardShortcut(.defaultAction)
        }.padding(20).frame(width: 550, height: 380)
    }
}
