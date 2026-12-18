import Darwin
import Foundation

/// A physical, metadata-only walk. Never changes the process working directory.
struct Scanner {
    static let largestLimit = 200
    private static let virtualRoots: Set<String> = [
        "/Volumes", "/System/Volumes", "/dev", "/net", "/home", "/Network", "/.vol"
    ]

    private var result = Scan()
    private var progress = Checkpoint()
    private var lastReport = ContinuousClock.now
    private var threshold: Int64 = 0

    mutating func run(_ paths: [String], report: (Checkpoint) -> Void = { _ in }) throws -> Scan {
        result = Scan()
        progress = Checkpoint()
        threshold = 0
        for path in paths {
            try Task.checkCancellation()
            do {
                try walk(path, report: report)
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && paths.count > 1 {
                note(path, Int32(error.code))
                result.totals.issues += 1
            }
        }
        guard !result.roots.isEmpty else { throw StorageFailure.empty }
        trimLargest()
        result.date = Date()
        return result
    }

    // Keep only eligible roots. The age test includes all nested files and folders.
    mutating func cleanup(_ plan: CleanupPlan, report: (Checkpoint) -> Void = { _ in }) throws -> Scan {
        result = Scan()
        progress = Checkpoint()
        threshold = 0
        for issue in plan.issues {
            note(issue.path, issue.code)
            result.totals.issues += 1
        }
        for path in plan.paths {
            try Task.checkCancellation()
            guard let suggestion = plan.items[path] else { continue }
            do {
                let meta = try Metadata.read(path)
                guard !meta.remote, meta.kind == .folder || meta.kind == .file else { continue }
                if let cutoff = suggestion.cutoff, meta.modified.timeIntervalSince1970 > Double(cutoff) { continue }
                if lastReport.duration(to: .now) > .milliseconds(150) {
                    lastReport = .now
                    report(Checkpoint(stats: result.totals, path: path))
                }
                if meta.kind == .folder {
                    let previous = result.totals
                    var nested = Scanner()
                    let part = try nested.run([path]) { step in
                        if self.lastReport.duration(to: .now) > .milliseconds(150) {
                            self.lastReport = .now
                            var current = step
                            current.stats += previous
                            report(current)
                        }
                    }
                    if let cutoff = suggestion.cutoff, part.totals.newest > cutoff { continue }
                    for issue in part.issues { note(issue.path, issue.code) }
                    guard part.totals.bytes > 0 || part.totals.issues > 0 else { continue }
                    result.folders.merge(part.folders) { old, _ in old }
                    result.hardlinks.merge(part.hardlinks) { old, _ in old }
                    result.excluded.formUnion(part.excluded)
                    result.largest.append(contentsOf: part.largest)
                    result.totals += part.totals
                    result.roots.append(contentsOf: part.roots)
                } else {
                    guard meta.bytes > 0, result.hardlinks[meta.id] == nil else { continue }
                    if meta.links > 1 { result.hardlinks[meta.id] = path }
                    let entry = result.entry(path, meta)
                    result.totals += entry.totals
                    result.roots.append(entry)
                    result.largest.append(entry)
                }
                result.suggestions[path] = suggestion
                if result.largest.count >= Self.largestLimit * 2 { trimLargest() }
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain {
                note(path, Int32(error.code))
                result.totals.issues += 1
            } catch StorageFailure.noFolder { continue }
        }
        trimLargest()
        result.date = Date()
        return result
    }

    private mutating func note(_ path: String, _ code: Int32) {
        if result.issues.count < 80 { result.issues.append(Issue(path: path, code: code)) }
        progress.stats.issues += 1
    }

    private mutating func trimLargest() {
        result.largest.sort { $0.totals.bytes > $1.totals.bytes }
        if result.largest.count >= Self.largestLimit {
            result.largest.removeSubrange(Self.largestLimit...)
            threshold = result.largest.last?.totals.bytes ?? 0
        }
    }

    private mutating func addFile(_ s: stat, _ rawPath: UnsafePointer<CChar>, _ totals: inout Totals) {
        totals.newest = max(totals.newest, Int64(s.st_mtimespec.tv_sec))
        if s.st_flags & UInt32(SF_DATALESS) != 0 {
            totals.offline += 1
            progress.stats.offline += 1
            return
        }
        if s.st_nlink > 1 {
            let id = FileID(s)
            if result.hardlinks[id] != nil { return }
            result.hardlinks[id] = String(cString: rawPath)
        }
        let size = s.st_blocks * 512
        totals.files += 1
        totals.bytes += size
        progress.stats.files += 1
        progress.stats.bytes += size
        if size > threshold {
            result.largest.append(DiskEntry(path: String(cString: rawPath), metadata: Metadata(s),
                                           totals: Totals(bytes: size, files: 1)))
            if result.largest.count >= Self.largestLimit * 2 { trimLargest() }
        }
    }

    private mutating func walk(_ root: String, report: (Checkpoint) -> Void) throws {
        let rootInfo = try Metadata.read(root)
        guard rootInfo.kind == .folder, !rootInfo.remote else { throw StorageFailure.noFolder }
        guard let start = strdup(root) else { throw storageError(root, ENOMEM) }
        defer { free(start) }
        var roots: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let stream = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            throw storageError(root, errno)
        }
        defer { fts_close(stream) }
        progress.path = root
        report(progress)
        var stack: [Totals] = []
        var iteration = 0
        var finished = false
        while true {
            errno = 0
            guard let cursor = fts_read(stream) else {
                if errno != 0 { throw storageError(root, errno) }
                break
            }
            iteration += 1
            if iteration & 127 == 0 {
                try Task.checkCancellation()
                if lastReport.duration(to: .now) > .milliseconds(150) {
                    lastReport = .now
                    progress.path = String(cString: cursor.pointee.fts_path)
                    report(progress)
                }
            }
            let node = cursor.pointee
            let depth = Int(node.fts_level)
            let event = Int32(node.fts_info)
            switch event {
            case FTS_D:
                let s = node.fts_statp.pointee
                stack.append(Totals(newest: depth == 0 ? 0 : Int64(s.st_mtimespec.tv_sec)))
                let virtual = depth <= 2 && Self.virtualRoots.contains(String(cString: node.fts_path))
                if depth > 0 && (virtual || s.st_dev != rootInfo.id.device || s.st_flags & UInt32(SF_DATALESS) != 0) {
                    stack[depth].special = true
                    result.excluded.insert(String(cString: node.fts_path))
                    if s.st_flags & UInt32(SF_DATALESS) != 0 {
                        stack[depth].offline += 1
                        progress.stats.offline += 1
                    }
                    fts_set(stream, cursor, FTS_SKIP)
                }
            case FTS_F:
                if depth == 0 { throw StorageFailure.changed }
                addFile(node.fts_statp.pointee, node.fts_path, &stack[depth - 1])
            case FTS_DP, FTS_DNR, FTS_ERR, FTS_NS, FTS_DC:
                let failed = event != FTS_DP
                let error = node.fts_errno == 0 ? EIO : node.fts_errno
                if failed {
                    if depth == 0 { throw storageError(root, error) }
                    note(String(cString: node.fts_path), error)
                }
                // A directory that cannot be opened gets DNR instead of its closing DP.
                var totals = stack.count > depth ? stack.removeLast() : Totals()
                if failed { totals.issues += 1 }
                if event == FTS_DP || event == FTS_DNR {
                    let id = FileID(node.fts_statp.pointee)
                    if depth == 0 && id != rootInfo.id { throw StorageFailure.changed }
                    result.folders[id] = totals
                }
                if depth > 0 {
                    stack[depth - 1] += totals
                } else {
                    finished = true
                    result.roots.append(DiskEntry(path: root, metadata: rootInfo, totals: totals))
                    result.totals += totals
                }
            case FTS_SL, FTS_SLNONE: break
            default:
                if !stack.isEmpty { stack[stack.count - 1].special = true }

            }
        }
        try Task.checkCancellation()
        guard finished else { throw StorageFailure.changed }
    }
}
