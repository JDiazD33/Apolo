import AppKit
import SwiftUI

enum Location: String, CaseIterable, Identifiable, Sendable {
    case mac = "Mi Mac", documents = "Documentos", downloads = "Descargas", desktop = "Escritorio"
    case apps = "Aplicaciones", photos = "Fotos", cloud = "iCloud Drive", messages = "Mensajes"
    case developer = "Xcode y simuladores", trash = "Papelera"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .mac: "internaldrive"
        case .documents: "doc.text"
        case .downloads: "arrow.down.circle"
        case .desktop: "desktopcomputer"
        case .apps: "app.dashed"
        case .photos: "photo.on.rectangle.angled"
        case .cloud: "icloud"
        case .messages: "message"
        case .developer: "hammer"
        case .trash: "trash"
        }
    }

    var path: String {
        let home = NSHomeDirectory()
        switch self {
        case .mac: return "/"
        case .documents: return home + "/Documents"
        case .downloads: return home + "/Downloads"
        case .desktop: return home + "/Desktop"
        case .apps: return "/Applications"
        case .photos: return home + "/Pictures"
        case .cloud: return home + "/Library/Mobile Documents/com~apple~CloudDocs"
        case .messages: return home + "/Library/Messages"
        case .developer: return home + "/Library/Developer"
        case .trash: return home + "/.Trash"
        }
    }
}

enum Scope: Equatable, Sendable {
    case location(Location)
    case folder(String)
    case cleanup(CleanupSection, project: String? = nil)
    var section: CleanupSection? {
        if case let .cleanup(section, _) = self { return section }
        return nil
    }
    var grouped: Bool { section != nil || self == .location(.developer) }
    var title: String {
        switch self {
        case .cleanup(let section, let project): project == nil ? section.rawValue : "Dependencias node_modules"
        case .location(let place): place.rawValue
        case .folder(let path): path == "/" ? "Mi Mac" : (path as NSString).lastPathComponent
        }
    }

    var paths: [String] {
        switch self {
        case .cleanup: []
        case .location(.developer): DeveloperStorage.paths()
        case .location(let place): [place.path]
        case .folder(let path): [path]
        }
    }
}

struct Capacity {
    var name = "Disco interno"
    var total: Int64 = 0
    var free: Int64 = 0
    var used: Int64 { max(total - free, 0) }
    var ratio: Double { total == 0 ? 0 : Double(used) / Double(total) }

    init() {
        let volume = URL(fileURLWithPath: "/", isDirectory: true)
        if let info = try? volume.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]) {
            name = info.volumeName ?? name
            total = Int64(info.volumeTotalCapacity ?? 0)
            free = Int64(info.volumeAvailableCapacity ?? 0)
        }
    }
}

func bytes(_ count: Int64) -> String {
    guard count > 0 else { return "0 B" }
    let units = ["B", "KB", "MB", "GB", "TB", "PB"]
    var size = Double(count)
    var index = 0
    while size >= 1000 && index < units.count - 1 {
        size /= 1000
        index += 1
    }
    return size.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "es_PE"))) + " " + units[index]
}

func shortPath(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

enum ListingMode: String, CaseIterable {
    case browser = "Explorador", locations = "Ubicaciones", big = "Archivos grandes", simulators = "Simuladores"
}

enum Sort: String, CaseIterable {
    case size = "Mayor tamaño", name = "Nombre", recent = "Modificación"
}

struct Intent: Identifiable {
    let item: DiskEntry
    let action: Removal
    var id: String { item.id }
}

@MainActor
@Observable
final class Workspace {
    var home = true
    var capacity = Capacity()
    var scope = Scope.location(.mac)
    var scan: Scan?
    var progress: Checkpoint?
    var pendingScope: Scope?
    var trail: [DiskEntry] = []
    var rows: [DiskEntry] = []
    var locations: [DiskEntry] = []
    var selection: String?
    var loading = false
    var removing = false
    var search = ""
    var sort: Sort = .size
    var mode: ListingMode = .browser
    var simulations: SimulatorInfo?
    var deviceRows: [String: DiskEntry] = [:]
    var checkingSimulators = false
    var alert: String?
    var intent: Intent?
    var showAccess = false
    var checks: [AccessCheck] = []
    var checkingAccess = false
    var retryScope: Scope?
    var tableRevision: UInt64 = 0
    var filtered: [DiskEntry] = []
    var rowLookup: [String: Int] = [:]
    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    var shouldFilter: Bool { !search.isEmpty || !showHidden || sort != .size }
    var visible: [DiskEntry] { shouldFilter ? filtered : source }
    func checkAccess() {
        probeTask?.cancel()
        checkingAccess = true
        probeTask = Task.detached(priority: .utility) { [self] in
            let items = AccessCheck.check()
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.checks = items
                self.checkingAccess = false
            }
        }
    }

    var accessText: String {
        if checkingAccess { return "Comprobando…" }
        if checks.contains(where: { $0.result == .denied }) { return "Acceso limitado" }
        if checks.contains(where: { $0.result == .readable }) {
            return checks.contains(where: { if case .failure = $0.result { return true }; return false })
                ? "Revisar acceso" : "Acceso verificado"
        }
        return "Permisos de acceso"
    }

    func access(_ item: DiskEntry) -> RemovalPolicy.Access {
        if scope.section != nil {
            guard let candidate = scan?.candidate(for: item),
                  policy.eligible(item, candidate: candidate) else { return .locked }
            return .trashOnly
        }
        return policy.access(to: item)
    }

    func explanation(_ item: DiskEntry) -> String? {
        if item.totals.issues > 0 || !item.measured || item.metadata.remote || item.shared || item.metadata.kind == .link {
            return Explanation.forEntry(item)
        }
        if item.totals.offline > 0 { return "Hay elementos en la nube. Gestiona las copias locales en el Finder." }
        if item.totals.special && access(item) == .locked {
            return "La carpeta contiene recursos especiales o volúmenes montados. Explórala para retirar elementos individuales."
        }
        if item.path.hasPrefix(RemovalPolicy.sharedImages + "/"), !policy.isDiskImageUnit(item) {
            return "Esta pieza pertenece a una imagen de depuración. Vuelve al nivel de la plataforma y mueve la imagen completa."
        }
        if let candidate = scan?.candidate(for: item) {
            if let limit = candidate.cutoff, item.metadata.modified.timeIntervalSince1970 > Double(limit) {
                return "Este elemento cambió recientemente y queda fuera del plazo de limpieza."
            }
            return candidate.detail
        }
        if access(item) == .locked && item.path.hasPrefix("/Library/Developer/") {
            return "Componente compartido de desarrollo. Gestiona su instalación desde Xcode para conservar las herramientas en funcionamiento."
        }
        return Explanation.forEntry(item)
    }

    func confirmationWord(_ request: Intent) -> String? {
        if request.action == .permanent { return "ELIMINAR" }
        let item = request.item
        if policy.isDiskImageUnit(item) { return "MOVER" }
        if scan?.candidate(for: item)?.orphan == true && !item.path.hasPrefix(policy.home + "/Library/Caches/") {
            return "MOVER"
        }
        return nil
    }

    func openXcode() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") {
            NSWorkspace.shared.open(app)
        } else { alert = "No se encontró Xcode en la Mac." }
    }
    var showIssues = false
    var lastScope: Scope?
    var lastSize: Int64?
    var showHidden = true

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var listingTask: Task<Void, Never>?
    @ObservationIgnored private var devicesTask: Task<Void, Never>?
    @ObservationIgnored private var scanID = UUID()
    let policy = RemovalPolicy()

    var current: DiskEntry? { trail.last ?? (scope.grouped ? nil : scan?.roots.first) }
    var title: String { trail.last?.name ?? scope.title }
    var directoryTotals: Totals { current?.totals ?? scan?.totals ?? Totals() }
    var selected: DiskEntry? {
        guard let selection, let index = rowLookup[selection], visible.indices.contains(index),
              visible[index].path == selection else { return nil }
        return visible[index]
    }
    var busy: Bool { progress != nil || removing }
    var source: [DiskEntry] {
        switch mode {
        case .big: scan?.largest ?? []
        case .locations: locations
        default: rows
        }
    }

    func updateRows() {
        filterTask?.cancel()
        selection = nil
        let list = source
        let term = search
        let hidden = showHidden
        let order = sort
        let labels = scan?.suggestions ?? [:]
        let devices = simulations
        let needsFilter = shouldFilter
        filtered = []
        rowLookup = [:]
        tableRevision &+= 1
        filterTask = Task.detached(priority: .userInitiated) { [self] in
            if !term.isEmpty {
                try? await Task.sleep(for: .milliseconds(110))
                if Task.isCancelled { return }
            }
            var items = list
            if !hidden { items.removeAll { $0.name.hasPrefix(".") } }
            if !term.isEmpty {
                items.removeAll { entry in
                    let alias = labels[entry.path]?.label ?? devices?.byID[entry.name]?.name ?? Self.specialLabel(entry) ?? ""
                    return !entry.name.localizedCaseInsensitiveContains(term) && !alias.localizedCaseInsensitiveContains(term)
                }
            }
            if Task.isCancelled { return }
            switch order {
            case .name:
                let names = items.map { (labels[$0.path]?.label ?? $0.name, $0) }
                items = names.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }.map(\.1)
            case .recent: items.sort { $0.metadata.modified > $1.metadata.modified }
            case .size: break
            }
            if Task.isCancelled { return }
            let index = Dictionary(items.enumerated().map { ($0.element.path, $0.offset) }, uniquingKeysWith: { a, _ in a })
            let result = items
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.rowLookup = index
                if needsFilter { self.filtered = result; self.tableRevision &+= 1 }
            }
        }
    }

    func label(_ item: DiskEntry) -> String {
        if let label = scan?.suggestions[item.path]?.label { return label }
        if let device = simulations?.byID[item.name] {
            return device.name + " · " + (simulations?.versions[device.udid] ?? "")
        }
        return Self.specialLabel(item) ?? item.name
    }

    nonisolated private static func specialLabel(_ item: DiskEntry) -> String? {
        if item.path == RemovalPolicy.sharedImages { return "DeveloperDiskImages · Compartidas" }
        if item.path == NSHomeDirectory() + RemovalPolicy.sharedImages { return "DeveloperDiskImages · Mi cuenta" }
        if item.path.hasSuffix("/CoreSimulator/Devices") { return "Dispositivos simulados" }
        if item.path.hasSuffix("/CoreSimulator/Caches") { return "Cachés del simulador" }
        if item.name == "com.apple.dt.Xcode" { return "Caché de Xcode" }
        if item.name == "org.swift.swiftpm" { return "Swift Package Manager" }
        if item.name == "DerivedData" { return "DerivedData" }
        if item.name == "Archives" { return "Archives" }
        if item.path == "/Users" { return "Usuarios" }
        if item.path == NSHomeDirectory() + "/Pictures" { return "Imágenes" }
        if item.path == Location.developer.path { return "Desarrollo" }
        if let place = Location.allCases.first(where: { $0.path == item.path && $0 != .developer }) {
            return place.rawValue
        }
        return nil
    }

    func choose(project: Bool = false) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.prompt = "Analizar"
        picker.message = project ? "Elige la carpeta de tus proyectos para buscar dependencias node_modules." : "Elige una carpeta para medir su contenido y sus subcarpetas."
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = picker.url else { return }
            self?.start(project ? .cleanup(.packages, project: url.path) : .folder(url.path))
        }
    }

    func overview() {
        cancel()
        home = true
        capacity = Capacity()
    }

    func start(_ requested: Scope) {
        guard !removing else { return }
        cancel()
        home = false
        let id = UUID()
        scanID = id
        pendingScope = requested
        progress = Checkpoint()
        retryScope = nil
        scanTask = Task.detached(priority: .userInitiated) { [self] in
            do {
                var scanner = Scanner()
                let report: (Checkpoint) -> Void = { [self] checkpoint in
                    Task { @MainActor in
                        if self.scanID == id && self.pendingScope != nil { self.progress = checkpoint }
                    }
                }
                let snapshot: Scan
                switch requested {
                case let .cleanup(section, project):
                    var discovery = CleanupDiscovery()
                    let plan = try discovery.make(section, project: project)
                    snapshot = try scanner.cleanup(plan, report: report)
                default:
                    snapshot = try scanner.run(requested.paths, report: report)
                }
                try Task.checkCancellation()
                await finish(snapshot, scope: requested, id: id)
            } catch is CancellationError {
                return
            } catch {
                await failure(error, requested: requested, id: id)
            }
        }
    }

    func cancel() {
        scanTask?.cancel()
        scanID = UUID()
        pendingScope = nil
        progress = nil
        if scan == nil { home = true }
    }

    private func finish(_ next: Scan, scope requested: Scope, id: UUID) {
        guard id == scanID else { return }
        lastSize = requested == scope ? scan?.totals.bytes : nil
        lastScope = requested
        scope = requested
        scan = next
        progress = nil
        pendingScope = nil
        trail = []
        sort = .size
        locations = []
        if requested == .location(.mac) {
            locations = Location.allCases.filter { $0 != .mac }.compactMap { location -> DiskEntry? in
                guard let info = try? Metadata.read(location.path), info.kind == .folder else { return nil }
                return next.entry(location.path, info)
            }.sorted { $0.totals.bytes > $1.totals.bytes }
        }
        mode = locations.isEmpty ? .browser : .locations
        capacity = Capacity()
        simulations = nil
        deviceRows = [:]
        devicesTask?.cancel()
        if scope == .location(.developer) { loadSimulators() }
        list()
    }

    private func failure(_ error: Error, requested: Scope, id: UUID) {
        guard id == scanID else { return }
        cancel()
        let issue = error as NSError
        let denied = issue.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(issue.code)
        if denied { retryScope = requested; showAccess = true }
        else if issue.domain == NSPOSIXErrorDomain && issue.code == ENOENT {
            alert = "No se encontró la ubicación de \(requested.title). Puedes seleccionar la carpeta manualmente."
        } else { alert = "No se pudo analizar \(requested.title). " + error.localizedDescription }
    }

    func loadSimulators() {
        devicesTask?.cancel()
        checkingSimulators = true
        let snapshot = scan
        devicesTask = Task.detached(priority: .utility) { [self] in
            let info = try? SimulatorInfo.load()
            if Task.isCancelled { return }
            var entries: [String: DiskEntry] = [:]
            for device in info?.unavailable ?? [] {
                let path = NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices/" + device.id
                if let snapshot, let metadata = try? Metadata.read(path) {
                    entries[device.id] = snapshot.entry(path, metadata)
                }
            }
            let prepared = entries
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.deviceRows = prepared
                self.simulations = info
                self.checkingSimulators = false
                self.tableRevision &+= 1
            }
        }
    }

    func open(_ item: DiskEntry) {
        guard item.isFolder, item.measured, !item.metadata.remote else { reveal(item); return }
        if item.totals.issues > 0 && item.totals.files == 0 { showIssues = true; return }
        if mode == .locations {
            trail = []
            mode = .browser
        }
        trail.append(item)
        list()
    }

    func back(to depth: Int) {
        guard depth <= trail.count else { return }
        trail.removeLast(trail.count - depth)
        list()
    }

    func list() {
        listingTask?.cancel()
        selection = nil
        search = ""
        rows = []
        loading = false
        guard let snapshot = scan else { return }
        guard let folder = current else {
            rows = snapshot.roots.sorted { $0.totals.bytes > $1.totals.bytes }
            updateRows()
            return
        }
        loading = true
        listingTask = Task.detached(priority: .userInitiated) { [self] in
            do {
                let entries = try snapshot.children(of: folder)
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.rows = entries
                    self.updateRows()
                    self.loading = false
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.loading = false
                    self.alert = "No se pudo abrir la carpeta. " + error.localizedDescription
                }
            }
        }
    }

    func reveal(_ item: DiskEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func remove(_ request: Intent, confirmation: String) {
        guard !busy, let checked = visible.first(where: { $0.id == request.item.id }),
              checked.metadata == request.item.metadata, access(checked) != .locked else { intent = nil; return }
        if let word = confirmationWord(request), confirmation != word { return }
        let candidate = scan?.candidate(for: request.item)
        let shared = request.item.path == RemovalPolicy.sharedImages ||
                     request.item.parent == RemovalPolicy.sharedImages
        removing = true
        intent = nil
        let policy = policy
        Task.detached(priority: .userInitiated) { [self] in
            do {
                if let candidate {
                    guard request.action == .trash else { throw StorageFailure.protected }
                    let ids = await MainActor.run { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }
                    try policy.validateCleanup(request.item, candidate: candidate,
                                               temp: FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path,
                                               activeIDs: ids, confirmation: confirmation)
                    try FileManager.default.trashItem(at: request.item.url, resultingItemURL: nil)
                } else if shared {
                    guard request.action == .trash, policy.isDiskImageUnit(request.item) else {
                        throw StorageFailure.protected
                    }
                    try policy.validate(request.item, action: request.action, confirmation: confirmation)
                    try await self.recycleShared(request.item)
                } else {
                    try policy.remove(request.item, action: request.action, confirmation: confirmation)
                }
                await MainActor.run {
                    self.removing = false
                    self.selection = nil
                    self.rows = []
                    self.locations = []
                    self.scan = nil
                    self.start(self.scope)
                }
            } catch {
                await MainActor.run {
                    self.removing = false
                    if shared && !(error is StorageFailure && (error as? StorageFailure) == .changed) {
                        self.manualTrashItem = request.item
                    } else {
                        self.alert = "No se pudo eliminar el elemento. " + error.localizedDescription
                    }
                }
            }
        }
    }

    var manualTrashItem: DiskEntry?

    // Ask AppKit to perform the reversible operation with the user's privileges.
    private func recycleShared(_ entry: DiskEntry) async throws {
        let moved = try await NSWorkspace.shared.recycle([entry.url])
        guard moved[entry.url] != nil else { throw StorageFailure.recycleDenied }
    }
}
