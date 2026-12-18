import Foundation
import AppKit

enum CleanupSection: String, CaseIterable, Identifiable, Sendable {
    case caches = "Cachés"
    case temporary = "Archivos temporales"
    case junk = "Archivos basura"
    case packages = "Node.js y Homebrew"
    case orphans = "Posibles residuos"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .caches: "externaldrive"
        case .temporary: "clock.arrow.circlepath"
        case .junk: "sparkles"
        case .packages: "shippingbox"
        case .orphans: "puzzlepiece.extension"
        }
    }

    var explanation: String {
        switch self {
        case .caches: "Cachés locales por aplicación. Cierra la app antes de mover su caché a la Papelera."
        case .temporary: "Archivos temporales de tu cuenta sin cambios en al menos 7 días."
        case .junk: "Registros y diagnósticos antiguos de más de 30 días. Revísalos antes de quitarlos."
        case .packages: "Cachés de descarga y compilación. Puedes buscar node_modules en tus proyectos."
        case .orphans: "Posibles restos de apps no localizadas, sin cambios en 30 días. Comprueba cada coincidencia."
        }
    }
}

struct Candidate: Sendable {
    var path: String
    let label: String
    let detail: String
    var bundleID: String?
    var mayTrash = true
    var cutoff: Int64?
    var orphan = false
}

struct CleanupPlan: Sendable {
    var items: [String: Candidate] = [:]
    var issues: [Issue] = []
    var paths: [String] { items.keys.sorted() }
}

struct CleanupDiscovery {
    let home: String
    let temp: String
    let now: Date
    var plan = CleanupPlan()

    init(home: String = NSHomeDirectory(), temp: String = FileManager.default.temporaryDirectory
         .resolvingSymlinksInPath().path, now: Date = Date()) {
        self.home = home
        self.temp = temp
        self.now = now
    }

    private func cutoff(_ days: Int) -> Int64 { Int64(now.timeIntervalSince1970) - Int64(days) * 86_400 }

    private mutating func children(_ base: String) -> [String] {
        do {
            let directory = try Metadata.read(base)
            guard directory.kind == .folder, !directory.remote else { return [] }
            return try FileManager.default.contentsOfDirectory(atPath: base)
        } catch {
            let error = error as NSError
            let code = (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? error.code
            if code != ENOENT { plan.issues.append(Issue(path: base, code: Int32(code))) }
            return []
        }
    }

    private mutating func add(_ path: String, label: String, detail: String, owner: String? = nil,
                              days: Int? = nil, mayTrash: Bool = true, orphan: Bool = false) {
        guard let info = try? Metadata.read(path), !info.remote,
              info.kind == .folder || info.kind == .file,
              !path.hasSuffix(".app"), !path.hasSuffix(".photoslibrary") else { return }
        let limit = days.map(cutoff)
        if let limit, info.modified.timeIntervalSince1970 > Double(limit) { return }
        plan.items[path] = Candidate(path: path, label: label, detail: detail, bundleID: owner,
                                     mayTrash: mayTrash, cutoff: limit, orphan: orphan)
    }

    static func looksLikeBundle(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_"
        }}
    }

    private static func appInstalled(_ id: String) -> Bool {
        var parts = id.split(separator: ".")
        while parts.count >= 3 {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: ".")) != nil {
                return true
            }
            parts.removeLast()
        }
        return false
    }

    mutating func make(_ section: CleanupSection, project: String? = nil,
                       installed: (String) -> Bool = { CleanupDiscovery.appInstalled($0) }) throws -> CleanupPlan {
        plan = CleanupPlan()
        let cache = home + "/Library/Caches"
        switch section {
        case .caches:
            for name in children(cache) where !name.hasPrefix(".") {
                try Task.checkCancellation()
                let safari = name.hasPrefix("com.apple.Safari")
                let owner = safari ? "com.apple.Safari" : (Self.looksLikeBundle(name) ? name : nil)
                let label = safari ? "Safari · " + name :
                    owner.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.deletingPathExtension().lastPathComponent } ?? name
                add(cache + "/" + name, label: label, detail: "Caché local. La aplicación puede volver a descargar estos datos.",
                    owner: owner)
            }
            for id in ["com.apple.Safari", "com.apple.SafariTechnologyPreview"] {
                let base = home + "/Library/Containers/" + id + "/Data/Library/Caches"
                for name in children(base) where !name.hasPrefix(".") {
                    let title = id == "com.apple.Safari" ? "Safari" : "Safari Technology Preview"
                    add(base + "/" + name, label: title + " · " + name,
                        detail: "Caché del contenedor de \(title). No incluye el historial ni las contraseñas del navegador.",
                        owner: id)
                }
            }
        case .temporary:
            for name in children(temp) where !name.hasPrefix(".") && !name.hasPrefix("com.apple.") {
                try Task.checkCancellation()
                add(temp + "/" + name, label: name,
                    detail: "Temporal antiguo. Confirma que ninguna app lo necesita. Puede contener cambios sin guardar.",
                    days: 7)
            }
        case .junk:
            try logs(home + "/Library/Logs", depth: 0)
            try logs(home + "/.npm/_logs", depth: 0)
        case .packages:
            if let project {
                try nodeModules(project, depth: 0)
            } else {
                let paths = [
                    ("/.npm/_cacache", "npm · Caché de paquetes"),
                    ("/.npm/_npx", "npx · Paquetes temporales"),
                    ("/.npm/_prebuilds", "npm · Binarios descargados"),
                    ("/.cache/node", "Node.js · Caché"),
                    ("/.cache/node-gyp", "Node.js · node-gyp"),
                    ("/.node-gyp", "Node.js · Cabeceras antiguas"),
                    ("/.nvm/.cache", "nvm · Descargas de Node.js"),
                    ("/Library/Caches/node-gyp", "Node.js · Cabeceras de compilación"),
                    ("/Library/Caches/node", "Node.js · Caché local"),
                    ("/Library/Caches/npm", "npm · Caché local"),
                    ("/Library/Caches/Yarn", "Yarn · Paquetes descargados"),
                    ("/Library/Caches/pnpm", "pnpm · Caché local"),
                    ("/Library/Caches/Homebrew", "Homebrew · Descargas y caché")
                ]
                for (suffix, title) in paths {
                    let path = home + suffix
                    guard !plan.items.keys.contains(where: { path.hasPrefix($0 + "/") }) else { continue }
                    add(path, label: title, detail: "Cierra los procesos de instalación y compilación. Los paquetes pueden necesitar descargarse de nuevo.")
                }
            }
        case .orphans:
            for base in [cache, home + "/Library/Preferences", home + "/Library/Application Support"] {
                for name in children(base) {
                    try Task.checkCancellation()
                    let prefs = base.hasSuffix("/Preferences")
                    if prefs && !name.hasSuffix(".plist") { continue }
                    let id = prefs ? String(name.dropLast(6)) : name
                    guard Self.looksLikeBundle(id), !id.lowercased().hasPrefix("com.apple."),
                          !id.lowercased().hasPrefix("group."), id != Bundle.main.bundleIdentifier,
                          !installed(id) else { continue }
                    let type = prefs ? "Preferencias" : base == cache ? "Caché" : "Datos de la app"
                    add(base + "/" + name, label: id + " · " + type,
                        detail: "No se encontró la app en esta Mac. Podría ser un componente compartido o una app de otra unidad. Puede contener preferencias o datos personales. Revisa el contenido antes de moverlo.",
                        owner: id, days: 30, orphan: true)
                }
            }
        }
        return plan
    }

    private mutating func logs(_ base: String, depth: Int) throws {
        guard depth < 8 else { return }
        for name in children(base) where !name.hasPrefix(".") {
            try Task.checkCancellation()
            let path = base + "/" + name
            guard let info = try? Metadata.read(path), !info.remote else { continue }
            if info.kind == .folder && !name.hasSuffix(".app") {
                try logs(path, depth: depth + 1)
            } else if info.kind == .file && ["log", "log.gz", "ips", "crash", "hang", "spin"].contains(where: { name.lowercased().hasSuffix("." + $0) }) {
                add(path, label: name, detail: "Registro de actividad o diagnóstico. Puede ser útil para investigar un error antiguo.", days: 30)
            }
        }
    }

    private mutating func nodeModules(_ base: String, depth: Int) throws {
        try Task.checkCancellation()
        guard let info = try? Metadata.read(base), info.kind == .folder, !info.remote else { return }
        if base.hasSuffix("/node_modules") {
            let parent = (base as NSString).deletingLastPathComponent
            let manifest = (try? Metadata.read(parent + "/package.json").kind) == .file
            let lock = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "npm-shrinkwrap.json", "bun.lock", "bun.lockb"]
                .contains { (try? Metadata.read(parent + "/" + $0).kind) == .file }
            add(base, label: (parent as NSString).lastPathComponent + " · node_modules",
                detail: manifest && lock ? "Dependencias del proyecto. Confirma que podrás reinstalarlas y que no hay cambios locales."
                    : "No se encontró un manifiesto y un archivo de bloqueo juntos. Revisa esta carpeta en el Finder.",
                mayTrash: manifest && lock && base.hasPrefix(home + "/") && !base.hasPrefix(home + "/Library/"))
            return
        }
        guard depth < 9 else { return }
        for name in children(base) where !name.hasPrefix(".") && !["Library","Pods","build","dist","vendor","target","DerivedData"].contains(name) {
            if ![".app", ".photoslibrary", ".xcodeproj", ".xcarchive", ".framework"].contains(where: { name.hasSuffix($0) }) {
                try nodeModules(base + "/" + name, depth: depth + 1)
            }
        }
    }

    static func foundOwner(_ item: Candidate) -> Bool {
        guard item.orphan, let id = item.bundleID else { return false }
        return appInstalled(id)
    }
}

extension Scan {
    /// Resolve child actions from the measured candidate, never from a similarly named sibling.
    func candidate(for item: DiskEntry) -> Candidate? {
        if let exact = suggestions[item.path] { return exact }
        var ancestor = item.parent
        while ancestor.count > 1 {
            if var inherited = suggestions[ancestor] {
                inherited.path = item.path
                return inherited
            }
            ancestor = (ancestor as NSString).deletingLastPathComponent
        }
        return nil
    }
}
