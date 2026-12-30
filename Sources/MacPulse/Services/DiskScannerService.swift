import AppKit
import CryptoKit
import Darwin

actor DiskScannerService {
    typealias Trash = @Sendable (URL) throws -> URL
    typealias Installed = @Sendable (String) -> Bool

    private struct Stamp: Equatable {
        let device: Int32
        let inode: UInt64
        let size: Int64
        let seconds: Int
        let nanos: Int
        let directory: Bool
    }

    private struct Candidate {
        let item: StorageItem
        let stamp: Stamp
        var keeper: URL?
        var digest: SHA256.Digest?
    }

    private let home: URL
    private let trash: Trash
    private let installed: Installed
    private let files = FileManager.default
    private let largeThreshold: Int64
    private let folders = ["Downloads", "Documents", "Desktop", "Movies", "Music", "Pictures"]
    private let developers = [
        "Library/Developer/Xcode/DerivedData": "Xcode DerivedData",
        ".npm/_cacache": "npm cache",
        ".cache/pip": "pip cache",
        "Library/Caches/pip": "pip cache",
        "Library/Caches/Homebrew": "Homebrew cache"
    ]
    private var candidates: [String: Candidate] = [:]
    private var logURL: URL { home.appendingPathComponent("Library/Application Support/MacPulse/StorageUndo.json") }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         largeThreshold: Int64 = 100_000_000,
         installed: @escaping Installed = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
         trash: @escaping Trash = { url in
             var result: NSURL?
             try FileManager.default.trashItem(at: url, resultingItemURL: &result)
             guard let result else { throw StorageError.log }
             return result as URL
         }) {
        self.home = home.standardizedFileURL.resolvingSymlinksInPath()
        self.largeThreshold = largeThreshold
        self.installed = installed
        self.trash = trash
    }

    // Only descend from known user roots. Never follow a redirected parent into another tree.
    private func local(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path.hasPrefix(home.path + "/") && path == url.path
            && url.resolvingSymlinksInPath().path == path
    }

    private func stamp(_ url: URL) -> Stamp? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_uid == getuid(),
              info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | SF_DATALESS) == 0 else { return nil }
        let directory = info.st_mode & S_IFMT == S_IFDIR
        guard directory || (info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1) else { return nil }
        return Stamp(device: info.st_dev, inode: info.st_ino, size: info.st_size,
                     seconds: info.st_mtimespec.tv_sec, nanos: info.st_mtimespec.tv_nsec, directory: directory)
    }

    private func protected(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("com.apple.") || lower.hasPrefix("com.macpulse.")
            || ["apple", "macpulse", "system", "coreservices", "diagnosticreports", "crashreporter", "keychains"].contains(lower)
            || ProcessProtection.isProtected(name)
    }

    private func children(_ relative: String, skipped: inout Int) -> [URL] {
        let url = home.appendingPathComponent(relative)
        guard files.fileExists(atPath: url.path) else { return [] }
        guard local(url), stamp(url)?.directory == true,
              let contents = try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                            options: .skipsHiddenFiles) else {
            skipped += 1
            return []
        }
        return contents.filter { !protected($0.lastPathComponent) }.map(\.standardizedFileURL)
    }

    private func treeSize(_ url: URL, stamp root: Stamp) throws -> Int64 {
        if !root.directory { return root.size }
        var incomplete = false
        guard let walk = files.enumerator(at: url, includingPropertiesForKeys: nil,
                                          errorHandler: { _, _ in incomplete = true; return false }) else {
            throw StorageError.unavailable
        }
        var total: Int64 = 0
        for case let child as URL in walk {
            try Task.checkCancellation()
            // Trash moves the whole tree. Do not offer a parent if it would include
            // protected data, even when the parent itself has an innocuous name.
            guard !protected(child.lastPathComponent) else { throw StorageError.unavailable }
            guard let info = stamp(child) else {
                // A nested symlink moves as a link. Never count or follow its target.
                var link = stat()
                guard lstat(child.path, &link) == 0, link.st_mode & S_IFMT == S_IFLNK else {
                    throw StorageError.unavailable
                }
                walk.skipDescendants()
                continue
            }
            guard info.device == root.device else { throw StorageError.unavailable }
            if !info.directory { total += info.size }
        }
        guard !incomplete else { throw StorageError.unavailable }
        return total
    }

    private func appID(_ url: URL) -> String? {
        let id = url.pathExtension == "plist" ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        let parts = id.components(separatedBy: ".")
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }),
              id.allSatisfy({ $0.isLetter || $0.isNumber || ".-".contains($0) }),
              !protected(id) else { return nil }
        return id
    }

    private func digest(_ url: URL, expected: Stamp) throws -> SHA256.Digest {
        guard local(url), stamp(url) == expected else { throw StorageError.changed }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw StorageError.unavailable }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, opened.st_dev == expected.device, opened.st_ino == expected.inode,
              opened.st_mode & S_IFMT == S_IFREG else { throw StorageError.changed }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: Int(min(expected.size, 512 * 1024)))
        try buffer.withUnsafeMutableBytes { bytes in
            while true {
                try Task.checkCancellation()
                let count = Darwin.read(fd, bytes.baseAddress, bytes.count)
                if count == 0 { break }
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw StorageError.unavailable }
                hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[..<count]))
            }
        }
        guard stamp(url) == expected else { throw StorageError.changed }
        return hasher.finalize()
    }

    func scan() throws -> StorageReport {
        candidates.removeAll()
        var report = StorageReport()
        var found: [String: Candidate] = [:]
        func add(_ url: URL, _ category: StorageCategory, _ name: String? = nil) throws {
            try Task.checkCancellation()
            guard local(url), let info = stamp(url) else { report.skipped += 1; return }
            do {
                let bytes = try treeSize(url, stamp: info)
                let item = StorageItem(url: url, name: name ?? url.lastPathComponent, bytes: bytes, category: category)
                found[item.id] = Candidate(item: item, stamp: info)
            } catch is CancellationError { throw CancellationError() }
            catch { report.skipped += 1 }
        }

        for (relative, name) in developers {
            let url = home.appendingPathComponent(relative)
            if files.fileExists(atPath: url.path) { try add(url, .developer, name) }
        }
        for path in ["Library/Caches", "Library/Logs"] {
            for url in children(path, skipped: &report.skipped) where developers[path + "/" + url.lastPathComponent] == nil {
                try add(url, .caches)
            }
        }
        for path in ["Library/Preferences", "Library/Application Support"] {
            for url in children(path, skipped: &report.skipped) {
                try Task.checkCancellation()
                let preference = path == "Library/Preferences"
                guard let info = stamp(url),
                      preference ? (!info.directory && url.pathExtension == "plist") : info.directory else { continue }
                guard let id = appID(url), !installed(id) else { continue }
                try add(url, .leftovers)
            }
        }

        var sizes: [Int64: [URL]] = [:]
        for folder in folders {
            try Task.checkCancellation()
            let root = home.appendingPathComponent(folder)
            guard files.fileExists(atPath: root.path) else { continue }
            var failures = 0
            guard local(root), let folderInfo = stamp(root), folderInfo.directory,
                  let walk = files.enumerator(at: root, includingPropertiesForKeys: [.isPackageKey],
                                              options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                              errorHandler: { _, _ in failures += 1; return true }) else {
                report.skipped += 1
                continue
            }
            for case let entry as URL in walk {
                try Task.checkCancellation()
                let file = entry.standardizedFileURL
                guard let info = stamp(file), info.device == folderInfo.device, !protected(file.lastPathComponent) else {
                    walk.skipDescendants()
                    continue
                }
                guard !info.directory, info.size > 0 else { continue }
                sizes[info.size, default: []].append(file)
                if info.size >= largeThreshold {
                    let item = StorageItem(url: file, name: file.lastPathComponent, bytes: info.size, category: .large)
                    found[item.id] = Candidate(item: item, stamp: info)
                }
            }
            report.skipped += failures
        }

        for (size, urls) in sizes {
            try Task.checkCancellation()
            guard urls.count > 1 else { continue }
            var matches: [SHA256.Digest: [(URL, Stamp)]] = [:]
            for url in urls {
                guard let info = stamp(url), info.size == size, !info.directory else { continue }
                do {
                    let hash = try digest(url, expected: info)
                    matches[hash, default: []].append((url, info))
                } catch is CancellationError { throw CancellationError() }
                catch { report.skipped += 1 }
            }
            for (hash, copies) in matches where copies.count > 1 {
                report.duplicateGroups += 1
                report.extraCopies += copies.count - 1
                let sorted = copies.sorted { $0.0.path < $1.0.path }
                for (url, info) in sorted {
                    var item = StorageItem(url: url, name: url.lastPathComponent, bytes: size,
                                           category: size >= largeThreshold ? .large : .duplicates)
                    item.keeper = url == sorted[0].0
                    item.duplicateGroup = report.duplicateGroups
                    found[item.id] = Candidate(item: item, stamp: info, keeper: sorted[0].0, digest: hash)
                }
            }
        }
        try Task.checkCancellation()
        candidates = found
        report.items = found.values.map(\.item)
        return report
    }

    func sortedRows(_ report: StorageReport, category: StorageCategory,
                    order: [KeyPathComparator<StorageItem>]) -> [StorageItem] {
        let rows = report.rows(category)
        return rows.sorted { lhs, rhs in
            for comparator in order {
                let result = comparator.compare(lhs, rhs)
                if result != .orderedSame { return result == .orderedAscending }
            }
            if lhs.duplicateGroup != rhs.duplicateGroup {
                return (lhs.duplicateGroup ?? 0) < (rhs.duplicateGroup ?? 0)
            }
            return lhs.id < rhs.id
        }
    }

    func undoLog() throws -> [StorageUndo] {
        guard files.fileExists(atPath: logURL.path) else { return [] }
        guard local(logURL), stamp(logURL)?.directory == false else { throw StorageError.log }
        return try JSONDecoder().decode([StorageUndo].self, from: Data(contentsOf: logURL))
    }

    private func save(_ entries: [StorageUndo]) throws {
        let parent = logURL.deletingLastPathComponent()
        guard local(parent) else { throw StorageError.log }
        try files.createDirectory(at: parent, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        guard local(parent), stamp(parent)?.directory == true else { throw StorageError.log }
        try JSONEncoder().encode(entries).write(to: logURL, options: .atomic)
    }

    func moveToTrash(_ id: String) throws {
        guard let candidate = candidates[id], !candidate.item.keeper else { throw StorageError.unavailable }
        let url = candidate.item.url
        guard local(url), stamp(url) == candidate.stamp else { throw StorageError.changed }
        if candidate.stamp.directory {
            guard try treeSize(url, stamp: candidate.stamp) == candidate.item.bytes else {
                throw StorageError.changed
            }
        }
        if candidate.item.category == .leftovers {
            guard let bundle = appID(url), !installed(bundle) else { throw StorageError.changed }
        }
        if let keeper = candidate.keeper {
            guard let keeperInfo = candidates[keeper.path], let hash = candidate.digest,
                  try digest(url, expected: candidate.stamp) == hash,
                  try digest(keeper, expected: keeperInfo.stamp) == hash else { throw StorageError.changed }
        }
        var entries = try undoLog()
        try save(entries) // Check log writability before moving anything.
        guard local(url), stamp(url) == candidate.stamp else { throw StorageError.changed }
        if let keeper = candidate.keeper {
            guard local(keeper), let expected = candidates[keeper.path]?.stamp,
                  stamp(keeper) == expected else { throw StorageError.changed }
        }
        let destination = try trash(url).standardizedFileURL
        candidates[id] = nil
        let entry = StorageUndo(id: UUID(), original: url, trashed: destination, date: Date(),
                                device: candidate.stamp.device, inode: candidate.stamp.inode)
        entries.insert(entry, at: 0)
        do { try save(entries) } catch { throw StorageError.log }
    }

    func restore(_ id: UUID) throws {
        var entries = try undoLog()
        guard let entry = entries.first(where: { $0.id == id }),
              local(entry.trashed), entry.trashed.deletingLastPathComponent().path == home.path + "/.Trash",
              let current = stamp(entry.trashed), current.device == entry.device, current.inode == entry.inode,
              local(entry.original.deletingLastPathComponent()), local(entry.original),
              !protected(entry.original.lastPathComponent) else { throw StorageError.unavailable }
        let relative = String(entry.original.path.dropFirst(home.path.count + 1))
        let parent = (relative as NSString).deletingLastPathComponent
        guard developers[relative] != nil || folders.contains(where: { relative.hasPrefix($0 + "/") })
                || ["Library/Caches", "Library/Logs", "Library/Preferences", "Library/Application Support"].contains(parent)
        else { throw StorageError.unavailable }
        guard !files.fileExists(atPath: entry.original.path) else { throw StorageError.conflict }
        try files.moveItem(at: entry.trashed, to: entry.original)
        entries.removeAll { $0.id == id }
        try save(entries)
        candidates.removeAll()
    }
}
