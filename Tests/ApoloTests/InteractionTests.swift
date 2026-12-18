import SwiftUI
import Testing
@testable import ApoloCore

@Test func diskImagesAreReversibleOnlyAndScoped() throws {
    let f = try Fixture()
    defer { try? f.cleanup() }
    let base = f.url.path + "/Library/Developer/DeveloperDiskImages"
    try f.create("Library/Developer/DeveloperDiskImages/iOS_DDI.dmg")
    let scan = try f.scan()
    let folder = scan.entry(base, try Metadata.read(base))
    let policy = RemovalPolicy(home: f.url.path)
    #expect(policy.access(to: folder) == .trashOnly)
    #expect(throws: StorageFailure.reviewRequired) { try policy.validate(folder, action: .trash) }
    try policy.validate(folder, action: .trash, confirmation: "MOVER")
    #expect(throws: StorageFailure.protected) {
        try policy.validate(folder, action: .permanent, confirmation: "ELIMINAR")
    }
    func pretend(_ path: String) -> DiskEntry {
        DiskEntry(path: path, metadata: folder.metadata, totals: folder.totals)
    }
    let root = RemovalPolicy.sharedImages
    #expect(policy.access(to: pretend(root)) == .trashOnly)
    #expect(policy.access(to: pretend(root + "/iOS_DDI")) == .trashOnly)
    #expect(policy.access(to: pretend(root + "/iOS_DDI/Restore")) == .locked)
    #expect(policy.access(to: pretend("/Library/Developer")) == .locked)
    #expect(policy.access(to: pretend(root + ".backup")) == .locked)
    #expect(policy.access(to: pretend("/Library/Developer/CommandLineTools")) == .locked)
    try f.create("Library/Developer/DeveloperDiskImages/new")
    #expect(throws: StorageFailure.changed) { try policy.validate(folder, action: .trash, confirmation: "MOVER") }
}

@Test func cleanupDescendantsStayInsideTheirMeasuredRoots() throws {
    let f = try Fixture()
    defer { try? f.cleanup() }
    let file = try f.create("Library/Caches/com.apple.Safari/WebKit/content")
    let sibling = try f.create("Library/Other/com.apple.Safari/WebKit/content")
    var discovery = CleanupDiscovery(home: f.url.path)
    var scanner = ApoloCore.Scanner()
    let scan = try scanner.cleanup(discovery.make(.caches))
    let entry = scan.entry(file.path, try Metadata.read(file.path))
    let candidate = try #require(scan.candidate(for: entry))
    let policy = RemovalPolicy(home: f.url.path)
    #expect(policy.eligible(entry, candidate: candidate))
    #expect(throws: StorageFailure.activeOwner) {
        try policy.validateCleanup(entry, candidate: candidate, temp: f.url.path, activeIDs: ["com.apple.Safari"])
    }
    try policy.validateCleanup(entry, candidate: candidate, temp: f.url.path, activeIDs: [])
    let other = scan.entry(sibling.path, try Metadata.read(sibling.path))
    #expect(scan.candidate(for: other) == nil)
    #expect(!policy.eligible(other, candidate: candidate))
}

@MainActor
private func appTable(in container: NSView) -> NSTableView? {
    if let table = container as? NSTableView { return table }
    for child in container.subviews {
        if let table = appTable(in: child) { return table }
    }
    return nil
}

@Test @MainActor func windowAndTableStayStillAcrossScopes() async throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { try? fixture.cleanup() }
    let file = try fixture.create("entry")
    let info = try Metadata.read(file.path)
    let model = Workspace()
    let rect = NSRect(x: 0, y: 0, width: 925, height: 620)
    let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let host = NSHostingView(rootView: WorkspaceLayout(model: model))
    window.contentView = host
    let frame = window.frame
    let entries = (0..<1000).map { i in
        DiskEntry(path: "/Users/test/Library/Caches/" + String(repeating: "very-long.", count: 20) + "\(i)",
                  metadata: info, totals: Totals(bytes: 2048, files: 1))
    }
    let scopes: [Scope] = CleanupSection.allCases.map { .cleanup($0) } + [.location(.developer)]
    for scope in scopes {
        model.home = false
        model.pendingScope = scope
        model.progress = Checkpoint()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(24))
        #expect(window.frame == frame)
        var snapshot = Scan()
        snapshot.roots = entries
        snapshot.totals = Totals(bytes: 2048000, files: 1000)
        for entry in entries {
            snapshot.suggestions[entry.path] = Candidate(path: entry.path, label: entry.name,
                                                       detail: String(repeating: "Texto de prueba. ", count: 30))
        }
        model.scope = scope
        model.lastScope = scope
        model.pendingScope = nil
        model.scan = snapshot
        model.progress = nil
        model.list()
        try await Task.sleep(for: .milliseconds(90))
        host.layoutSubtreeIfNeeded()
        let table = try #require(appTable(in: host))
        let scroll = try #require(table.enclosingScrollView)
        let before = scroll.convert(scroll.bounds, to: host)
        #expect(before.minX >= WorkspaceLayout.sidebarWidth)
        #expect(before.maxY <= host.bounds.height)
        #expect(before.height > 150)
        #expect(table.numberOfRows == 1000)
        table.scrollRowToVisible(510)
        let y = scroll.contentView.bounds.minY
        table.selectRowIndexes(IndexSet(integer: 510), byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(38))
        host.layoutSubtreeIfNeeded()
        #expect(model.selected?.path == entries[510].path)
        #expect(scroll.convert(scroll.bounds, to: host) == before)
        #expect(scroll.contentView.bounds.minY == y)
        #expect(window.frame == frame)
        table.scrollRowToVisible(950)
        #expect(scroll.contentView.bounds.minY > y)
        table.scrollRowToVisible(0)
        #expect(scroll.contentView.bounds.minY < y)
    }
}
