import AppKit
import Testing
@testable import ApoloCore

private func old(_ urls: URL...) throws {
    for url in urls {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -45 * 86400)],
                                              ofItemAtPath: url.path)
    }
}

@Test func accessProbeDistinguishesDeniedFromMissing() throws {
    let f = try Fixture()
    defer { try? f.cleanup() }
    let messages = try f.create("Library/Messages/test").deletingLastPathComponent()
    let check = AccessCheck.check(home: f.url.path)
    #expect(check[0].result == .readable)
    #expect(check[1].result == .missing)
    try f.manager.setAttributes([.posixPermissions: 0], ofItemAtPath: messages.path)
    defer { try? f.manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: messages.path) }
    #expect(AccessCheck.probe(messages.path) == .denied)
}

@Test func onlyStaleTempAndLogs() throws {
    let f = try Fixture()
    defer { try? f.cleanup() }
    let aged = try f.create("temp/antiguo.tmp")
    let recent = try f.create("temp/nuevo.tmp")
    let directory = try f.create("temp/oldFolder/fresh.dat").deletingLastPathComponent()
    let system = try f.create("temp/com.apple.system")
    let logs = try f.create("Library/Logs/Historial/errores.log")
    let doc = try f.create("Library/Logs/notes.txt")
    let newLog = try f.create("Library/Logs/other.log")
    try old(aged, directory, system, logs, doc)
    var discovery = CleanupDiscovery(home: f.url.path, temp: recent.deletingLastPathComponent().path)
    var scanner = ApoloCore.Scanner()
    let files = try scanner.cleanup(discovery.make(.temporary))
    #expect(files.roots.map(\.path) == [aged.path])
    let junk = try scanner.cleanup(discovery.make(.junk))
    #expect(junk.roots.map(\.path) == [logs.path])
    #expect(f.manager.fileExists(atPath: newLog.path))
}

@Test func cachePlanProtectsSafariDataAndRequiresClosedBrowser() throws {
    let f = try Fixture()
    defer { try? f.cleanup() }
    let cache = try f.create("Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari/WebKit.bin")
    let history = try f.create("Library/Containers/com.apple.Safari/Data/Library/Safari/History.db")
    try f.create("Library/Caches/com.apple.Safari/WebKit")
    var discovery = CleanupDiscovery(home: f.url.path)
    var scanner = ApoloCore.Scanner()
    let scan = try scanner.cleanup(discovery.make(.caches))
    #expect(scan.roots.count == 2)
    #expect(scan.largest.allSatisfy { $0.path != history.path })
    let directory = cache.deletingLastPathComponent().path
    let entry = try #require(scan.roots.first { $0.path == directory })
    let candidate = try #require(scan.suggestions[directory])
    let policy = RemovalPolicy(home: f.url.path)
    #expect(throws: StorageFailure.activeOwner) {
        try policy.validateCleanup(entry, candidate: candidate, temp: "", activeIDs: ["com.apple.Safari"])
    }
    try policy.validateCleanup(entry, candidate: candidate, temp: "", activeIDs: [])
    try Data(repeating: 1, count: 45000).write(to: cache)
    #expect(throws: StorageFailure.changed) {
        try policy.validateCleanup(entry, candidate: candidate, temp: "", activeIDs: [])
    }
}

@Test func registryAndProjectBoundaries() throws {
    let f = try Fixture()
    defer { try? f.cleanup() }
    for name in [".npm/_cacache/item",".npm/_npx/item","Library/Caches/Homebrew/downloads/archive", ".cache/node/corepack/archive",
                 ".nvm/.cache/node", ".npmrc", ".nvm/versions/node/bin/node", "work/test/node_modules/package/a",
                 "work/test/package.json", "work/test/package-lock.json","work/other/node_modules/project/a"] {
        try f.create(name)
    }
    var discovery = CleanupDiscovery(home: f.url.path)
    let packages = try discovery.make(.packages)
    #expect(packages.items.count == 5)
    #expect(!packages.paths.contains { $0.contains(".npmrc") || $0.contains("versions") })
    let projects = try discovery.make(.packages, project: f.url.path + "/work")
    #expect(projects.items.count == 2)
    #expect(projects.items[f.url.path + "/work/test/node_modules"]?.mayTrash == true)
    #expect(projects.items[f.url.path + "/work/other/node_modules"]?.mayTrash == false)
}

@Test func orphanPreferencesRequireExtraConfirmation() throws {
    let f = try Fixture()
    defer { try? f.cleanup() }
    let orphan = try f.create("Library/Caches/org.tests.gone")
    let active = try f.create("Library/Caches/org.tests.exists")
    let prefs = try f.create("Library/Preferences/org.tests.gone.plist")
    let sys = try f.create("Library/Caches/com.apple.something")
    try old(orphan, active, prefs, sys)
    var discovery = CleanupDiscovery(home: f.url.path)
    let plan = try discovery.make(.orphans, installed: { $0 == "org.tests.exists" })
    #expect(plan.items.count == 2)
    let candidate = try #require(plan.items[prefs.path])
    var scanner = ApoloCore.Scanner()
    let report = try scanner.cleanup(plan)
    let pref = try #require(report.roots.first { $0.path == prefs.path })
    let policy = RemovalPolicy(home: f.url.path)
    #expect(policy.eligible(pref, candidate: candidate))
    #expect(throws: StorageFailure.reviewRequired) {
        try policy.validateCleanup(pref, candidate: candidate, temp: "", activeIDs: [])
    }
    try policy.validateCleanup(pref, candidate: candidate, temp: "", activeIDs: [], confirmation: "MOVER")
    #expect(plan.items[orphan.path]?.orphan == true)
}

@Test @MainActor func appKitSelectionDoesNotRebuildOrResetScroll() throws {
    _ = NSApplication.shared
    let f = try Fixture()
    defer { try? f.cleanup() }
    let file = try f.create("dummy")
    let info = try Metadata.read(file.path)
    let entries = (0..<10000).map { DiskEntry(path: "/Xcode/DerivedData/test-\($0)", metadata: info, totals: Totals(bytes: 8192)) }
    let model = Workspace()
    model.scope = .location(.developer)
    model.rows = entries
    model.rowLookup = [entries[5000].path: 5000]
    let coordinator = FileTable.Coordinator(model: model)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 360))
    let table = NSTableView(frame: scroll.bounds)
    table.addTableColumn(NSTableColumn(identifier: .init("item")))
    table.usesAutomaticRowHeights = false
    table.rowHeight = 40
    table.delegate = coordinator
    table.dataSource = coordinator
    coordinator.table = table
    scroll.documentView = table
    coordinator.apply(entries, total: 81920000, revision: 1, selection: nil)
    table.scrollRowToVisible(5000)
    let offset = scroll.contentView.bounds.minY
    #expect(offset > 0)
    table.selectRowIndexes(IndexSet(integer: 5000), byExtendingSelection: false)
    #expect(model.selected?.path == entries[5000].path)
    coordinator.apply(entries, total: 81920000, revision: 1, selection: model.selection)
    #expect(scroll.contentView.bounds.minY == offset)
    table.scrollRowToVisible(9000)
    #expect(scroll.contentView.bounds.minY > offset)
    table.scrollRowToVisible(10)
    #expect(scroll.contentView.bounds.minY < offset)
    #expect(table.selectedRow == 5000)
}
