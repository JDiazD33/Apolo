import Foundation

struct SimulatorInfo: Sendable {
    struct Runtime: Decodable, Identifiable, Sendable {
        let name: String
        let version: String
        let identifier: String
        let isAvailable: Bool
        var id: String { identifier }
    }

    struct Device: Decodable, Identifiable, Sendable {
        let name: String
        let udid: String
        let isAvailable: Bool
        let state: String
        let availabilityError: String?
        var id: String { udid }
    }

    private struct ListResponse: Decodable {
        let runtimes: [Runtime]
        let devices: [String: [Device]]
    }

    let runtimes: [Runtime]
    let devices: [String: [Device]]
    let byID: [String: Device]
    let unavailable: [Device]
    let versions: [String: String]

    init(data: Data) throws {
        let list = try JSONDecoder().decode(ListResponse.self, from: data)
        devices = list.devices
        runtimes = list.runtimes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        let all = list.devices.values.flatMap { $0 }
        byID = Dictionary(all.map { ($0.udid, $0) }, uniquingKeysWith: { a, _ in a })
        unavailable = all.filter { !$0.isAvailable }.sorted { $0.name < $1.name }
        var versions: [String: String] = [:]
        for (key, values) in list.devices {
            let version = list.runtimes.first { $0.identifier == key }?.name
                ?? String(key.split(separator: ".").last ?? "").replacingOccurrences(of: "-", with: " ")
            for value in values { versions[value.udid] = version }
        }
        self.versions = versions
    }

    static func load() throws -> Self {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "list", "--json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
            if process.isRunning { process.terminate() }
        }
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw StorageFailure.empty }
        return try SimulatorInfo(data: data)
    }
}

enum DeveloperStorage {
    static func paths(home: String = NSHomeDirectory()) -> [String] {
        let developer = home + "/Library/Developer"
        var paths: [String] = []
        let manager = FileManager.default
        for base in [developer, developer + "/Xcode", developer + "/CoreSimulator", "/Library/Developer"] {
            guard let files = try? manager.contentsOfDirectory(atPath: base) else { continue }
            for name in files {
                if base == developer && ["Xcode", "CoreSimulator"].contains(name) { continue }
                let path = base + "/" + name
                if (try? Metadata.read(path).kind) == .folder { paths.append(path) }
            }
        }
        paths += [home + "/Library/Caches/com.apple.dt.Xcode", home + "/Library/Caches/org.swift.swiftpm"]
            .filter { (try? Metadata.read($0).kind) == .folder }
        for name in (try? manager.contentsOfDirectory(atPath: "/Applications")) ?? [] {
            if name.hasPrefix("Xcode") && name.hasSuffix(".app") { paths.append("/Applications/" + name) }
        }
        return paths
    }
}
