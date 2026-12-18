import Foundation
import Testing
@testable import ApoloCore

struct Fixture {
    let manager = FileManager.default
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("apolo-test-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func cleanup() throws { try manager.removeItem(at: url) }
    @discardableResult func create(_ path: String, count: Int = 4_096) throws -> URL {
        let file = url.appendingPathComponent(path)
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: count).write(to: file)
        return file
    }
    func scan() throws -> Scan {
        var scanner = ApoloCore.Scanner()
        return try scanner.run([url.path])
    }
}

@Test func nestedFoldersAndLinks() throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    let file = try folder.create("Ciclo 7/Archivos de Luna/video.mov", count: 70_000)
    let notes = try folder.create("Ciclo 5/.notas")
    try folder.manager.linkItem(at: file, to: folder.url.appendingPathComponent("copia"))
    try folder.manager.createSymbolicLink(at: folder.url.appendingPathComponent("circular"), withDestinationURL: folder.url)
    let result = try folder.scan()
    #expect(result.totals.files == 2)
    #expect(result.totals.issues == 0)
    let bytes = try Metadata.read(file.path).bytes + Metadata.read(notes.path).bytes
    #expect(result.totals.bytes == bytes)
    let children = try result.children(of: #require(result.roots.first))
    #expect(children.count == 4)
    #expect(children.map { $0.totals.bytes }.reduce(0, +) == bytes)
    let cycle = try #require(children.first { $0.name == "Ciclo 7" })
    let nested = try result.children(of: cycle)
    #expect(nested.first?.name == "Archivos de Luna")
    #expect(children.first { $0.name == "circular" }?.metadata.kind == .link)
}

@Test func limitsLargestAndUsesBlocks() throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    for i in 0..<413 { try folder.create("file-\(i)") }
    let file = try folder.create("sparse", count: 1)
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: 1_000_000_000)
    try handle.close()
    let result = try folder.scan()
    #expect(result.totals.files == 414)
    #expect(result.largest.count == 200)
    #expect(result.totals.bytes < 1_000_000_000)
}

@Test func permanentRequiresConsentAndRevalidation() throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    let file = try folder.create("carta")
    let policy = RemovalPolicy(home: folder.url.path)
    let scan = try folder.scan()
    let item = try #require(scan.largest.first)
    #expect(throws: StorageFailure.incorrectConfirmation) {
        try policy.remove(item, action: .permanent, confirmation: "")
    }
    try Data([1, 2, 3]).write(to: file)
    #expect(throws: StorageFailure.changed) {
        try policy.remove(item, action: .permanent, confirmation: "ELIMINAR")
    }
    let current = try #require(try folder.scan().largest.first)
    try policy.remove(current, action: .permanent, confirmation: "ELIMINAR")
    #expect(!folder.manager.fileExists(atPath: file.path))
}

@Test func libraryAndAncestorsAreProtected() throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    try folder.create("Library/Messages/chat.db")
    try folder.create("Documents/archivo.txt")
    try folder.create("Pictures/Luna.photoslibrary/data")
    try folder.create("Library/Developer/Xcode/DerivedData/app/index")
    let policy = RemovalPolicy(home: folder.url.path)
    let scan = try folder.scan()
    #expect(policy.access(to: try #require(scan.roots.first)) == .locked)
    for child in try scan.children(of: #require(scan.roots.first)) {
        #expect(policy.access(to: child) == .locked)
    }
    for file in scan.largest {
        switch file.name {
        case "index": #expect(policy.access(to: file) == .trashOnly)
        case "archivo.txt": #expect(policy.access(to: file) == .personal)
        default: #expect(policy.access(to: file) == .locked)
        }
    }
}

@Test func redirectCannotDelete() throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    try folder.create("original/ejemplo")
    let policy = RemovalPolicy(home: folder.url.path)
    let old = folder.url.appendingPathComponent("original")
    let new = folder.url.appendingPathComponent("otra")
    let item = try #require(try folder.scan().largest.first)
    try folder.manager.moveItem(at: old, to: new)
    try folder.manager.createSymbolicLink(at: old, withDestinationURL: new)
    #expect(throws: StorageFailure.changed) {
        try policy.validate(item, action: .trash)
    }
}

@Test func devicesDistinguishMissingRuntimeFromUnused() throws {
    let json = """
    {"runtimes":[{"identifier":"v2","isAvailable":true,"name":"iOS 2","version":"2"}],
    "devices":{"v1":[{"udid":"abc","name":"iPhone","state":"Shutdown","isAvailable":false}]}}
    """
    let report = try SimulatorInfo(data: Data(json.utf8))
    #expect(report.unavailable.count == 1)
    #expect(report.devices[report.runtimes[0].id] == nil)
    #expect(report.byID["abc"]?.name == "iPhone")
}

@Test func cancelStopsScan() async throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    let path = folder.url.path
    let task = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        var scanner = ApoloCore.Scanner()
        return try scanner.run([path])
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func inaccessibleFolderDoesNotLookEmpty() throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    let sub = try folder.create("privado/item").deletingLastPathComponent()
    try folder.manager.setAttributes([.posixPermissions: 0], ofItemAtPath: sub.path)
    defer { try? folder.manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sub.path) }
    let result = try folder.scan()
    #expect(result.totals.issues == 1)
    #expect(result.issues.first?.path == sub.path)
    let root = try #require(result.roots.first)
    let child = try #require(try result.children(of: root).first)
    #expect(child.totals.issues == 1)
}

@Test func emptyAndMultipleRoots() throws {
    let folder = try Fixture()
    defer { try? folder.cleanup() }
    #expect(try folder.scan().totals == Totals())
    let a = try folder.create("A/first").deletingLastPathComponent()
    let b = try folder.create("B/second").deletingLastPathComponent()
    var scanner = ApoloCore.Scanner()
    let report = try scanner.run([a.path, b.path])
    #expect(report.roots.count == 2)
    #expect(report.totals.files == 2)
}
