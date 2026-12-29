import Foundation

enum StorageCategory: String, CaseIterable, Sendable {
    case caches = "Caches & Logs"
    case developer = "Developer"
    case large = "Large Files"
    case duplicates = "Duplicates"
    case leftovers = "Leftovers"
}

struct StorageItem: Identifiable, Sendable {
    let url: URL
    let name: String
    let bytes: Int64
    let category: StorageCategory
    var duplicateGroup: Int?
    var keeper = false
    var id: String { url.path }
    var safety: String {
        if keeper { return "Keep one copy" }
        return category == .developer || (category == .caches && url.deletingLastPathComponent().lastPathComponent == "Caches")
            ? "Safe to Clean" : "Review First"
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct StorageReport: Sendable {
    var items: [StorageItem] = []
    var skipped = 0
    var duplicateGroups = 0
    var extraCopies = 0

    func rows(_ category: StorageCategory) -> [StorageItem] {
        items.filter { category == .duplicates ? $0.duplicateGroup != nil : $0.category == category }
    }
}

struct StorageUndo: Identifiable, Codable, Sendable {
    let id: UUID
    let original: URL
    let trashed: URL
    let date: Date
    let device: Int32
    let inode: UInt64
}

enum StorageError: LocalizedError {
    case changed, unavailable, conflict, log
    var errorDescription: String? {
        switch self {
        case .changed: "The item or its retained copy changed. Scan again."
        case .unavailable: "The item is protected or unavailable."
        case .conflict: "The original path is occupied. Move the conflicting item before restoring."
        case .log: "Couldn’t save the undo log. Check Trash in Finder."
        }
    }
}
