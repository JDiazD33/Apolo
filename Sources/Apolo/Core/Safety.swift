import Foundation

enum Removal: Sendable { case trash, permanent }

struct RemovalPolicy: Sendable {
    enum Access: Sendable { case locked, trashOnly, personal, permanentOnly }

    let home: String
    let runningApp: String

    init(home: String = NSHomeDirectory(), runningApp: String = Bundle.main.bundlePath) {
        self.home = home
        self.runningApp = runningApp
    }

    func access(to entry: DiskEntry) -> Access {
        let path = entry.path
        guard path.hasPrefix("/"), path != "/", path != home, path != runningApp,
              !runningApp.hasPrefix(path + "/"), !path.hasPrefix(runningApp + "/"),
              !entry.metadata.remote, entry.measured, entry.totals.issues == 0,
              entry.totals.offline == 0, [.file, .folder].contains(entry.metadata.kind) else { return .locked }
        let lower = path.lowercased()
        let parts = lower.split(separator: "/")
        let protectedSuffixes = [".photoslibrary", ".photolibrary", ".musiclibrary", ".sparsebundle",
                                 ".backupbundle", ".xcarchive", ".simruntime"]
        if parts.contains(where: { part in protectedSuffixes.contains { part.hasSuffix($0) } }) { return .locked }
        let app = lower.hasSuffix(".app")
        if parts.dropLast().contains(where: { $0.hasSuffix(".app") }) { return .locked }
        if entry.parent == "/Applications" && app { return .trashOnly }
        if isDiskImageUnit(entry) && !entry.totals.special { return .trashOnly }
        guard path.hasPrefix(home + "/") else { return .locked }
        let relative = String(path.dropFirst(home.count + 1)).lowercased()
        let reserved = ["desktop", "documents", "downloads", "movies", "music", "pictures",
                        "public", "sites", "applications", "library", ".trash"]
        if reserved.contains(relative) { return .locked }
        if relative.hasPrefix(".trash/") { return .permanentOnly }
        let generated = ["Xcode/DerivedData", "Xcode/DeviceLogs", "CoreSimulator/Caches", "DVTDownloads",
                         "Xcode/iOS DeviceSupport", "Xcode/macOS DeviceSupport", "Xcode/watchOS DeviceSupport",
                         "Xcode/tvOS DeviceSupport", "Xcode/visionOS DeviceSupport", "Xcode/xrOS DeviceSupport"]
        if generated.contains(where: { directory in
            let root = home + "/Library/Developer/" + directory
            return path == root || path.hasPrefix(root + "/")
        }) { return entry.totals.special ? .locked : .trashOnly }
        if relative.hasPrefix("library/caches/") { return .trashOnly }
        if relative.hasPrefix("library/") || relative.hasPrefix(".") { return .locked }
        if relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return .locked }
        return app ? .trashOnly : .personal
    }

    static let sharedImages = "/Library/Developer/DeveloperDiskImages"

    func isDiskImageUnit(_ entry: DiskEntry) -> Bool {
        let local = home + Self.sharedImages
        if entry.path == local || entry.path == Self.sharedImages { return entry.isFolder }
        guard entry.parent == local || entry.parent == Self.sharedImages else { return false }
        let platforms = ["iOS", "macOS", "xrOS", "visionOS", "tvOS", "watchOS"]
        return platforms.contains { platform in
            entry.isFolder ? entry.name == platform + "_DDI"
                : entry.parent == local && entry.name == platform + "_DDI.dmg"
        }
    }

    func validate(_ item: DiskEntry, action: Removal, confirmation: String = "") throws {
        let access = access(to: item)
        switch action {
        case .trash:
            guard access == .personal || access == .trashOnly else { throw StorageFailure.protected }
        case .permanent:
            guard access == .personal || access == .permanentOnly else { throw StorageFailure.protected }
            guard confirmation == "ELIMINAR" else { throw StorageFailure.incorrectConfirmation }
        }

        if isDiskImageUnit(item) {
            guard confirmation == "MOVER" else { throw StorageFailure.reviewRequired }
            if item.isFolder {
                var scanner = Scanner()
                let refreshed = try scanner.run([item.path])
                guard refreshed.totals == item.totals else { throw StorageFailure.changed }
            }
        }
        // Check again at the point of use, including redirects in any ancestor.
        let canonical = item.url.resolvingSymlinksInPath().standardizedFileURL.path
        guard item.path == canonical,
              try Metadata.read(item.path) == item.metadata else { throw StorageFailure.changed }
    }

    func remove(_ item: DiskEntry, action: Removal, confirmation: String) throws {
        try validate(item, action: action, confirmation: confirmation)
        switch action {
        case .trash: try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        case .permanent: try FileManager.default.removeItem(at: item.url)
        }
    }
}

enum Explanation {
    static func forEntry(_ item: DiskEntry) -> String? {
        let path = item.path
        if item.metadata.remote { return "Este elemento está en la nube. Apolo no descarga su contenido." }
        if item.metadata.kind == .link { return "Enlace simbólico. Apolo no recorre su destino." }
        if item.shared { return "Enlace físico. El espacio ya se contó desde otra ruta." }
        if !item.measured { return "Se omitió esta carpeta o apareció después del análisis. Puedes analizarla por separado." }
        if item.totals.issues > 0 { return "Tamaño parcial. Hay elementos que no se pudieron leer dentro de esta carpeta." }
        if path.contains(".photoslibrary") { return "Fototeca de Fotos. Gestiona las imágenes desde Fotos para conservar la biblioteca." }
        if path.contains("/Library/Messages") { return "Conversaciones y adjuntos. Revisa y elimina su contenido desde Mensajes." }
        if path.contains("/Library/Mobile Documents") || path.contains("/Library/CloudStorage") {
            return "Archivos sincronizados. Usa «Eliminar descarga» en el Finder para quitar solo la copia local."
        }
        if path == RemovalPolicy.sharedImages || path.hasPrefix(RemovalPolicy.sharedImages + "/") {
            return "Imágenes compartidas de Xcode para depurar dispositivos. Moverlas puede afectar a todos los usuarios y requerir autorización de macOS."
        }
        if path.contains("/Developer/DeveloperDiskImages") {
            return "Imágenes de depuración de tu cuenta. Cierra Xcode antes de moverlas. Podrías tener que volver a instalarlas para depurar dispositivos."
        }
        if path.contains("/DerivedData") { return "Resultados e índices de compilación. Xcode los regenera al compilar. Cierra Xcode antes de limpiar." }
        if path.contains("/Xcode/Archives") || path.hasSuffix(".xcarchive") {
            return "Compilaciones archivadas con símbolos para diagnosticar fallos. Revísalas en el organizador de Xcode."
        }
        if path.contains("DeviceSupport") { return "Símbolos y datos para depurar dispositivos físicos. Revisa las versiones que sigues usando." }
        if path.contains("/CoreSimulator/Devices") { return "Datos de dispositivos simulados, incluidas sus apps. Adminístralos desde Xcode." }
        if path.contains("/CoreSimulator") { return "Recursos del simulador. Revisa las versiones instaladas en Xcode › Settings › Components." }
        if path.contains("/Library/Caches") { return "Caché de aplicaciones. Al quitarla puede ser necesario volver a descargar o generar datos." }
        if path.contains("/Application Support") { return "Datos de aplicaciones. Puede incluir proyectos, perfiles o bases de datos importantes." }
        if item.name == "node_modules" { return "Dependencias de JavaScript. Comprueba que puedes reinstalarlas antes de eliminarlas." }
        if item.name == ".build" { return "Archivos generados al compilar paquetes de Swift." }
        if item.name == "SourcePackages" { return "Dependencias que Xcode descarga para los paquetes de Swift." }
        if path.hasSuffix(".app") { return "Paquete de aplicación. Puedes ver sus archivos internos sin modificarlos." }
        if item.name == ".Trash" { return "Los archivos siguen ocupando espacio hasta que se eliminan de la Papelera." }
        if path == "/System" || path == "/private" || path == "/Library" { return "Datos gestionados por macOS. Esta ubicación es de solo lectura." }
        return nil
    }
}

extension RemovalPolicy {
    func eligible(_ item: DiskEntry, candidate: Candidate) -> Bool {
        guard candidate.mayTrash, candidate.path == item.path,
              !item.path.split(separator: "/").contains(where: { component in
                  [".photoslibrary", ".app", ".xcarchive", ".simruntime", ".musiclibrary", ".sparsebundle"].contains {
                      component.lowercased().hasSuffix($0)
                  }
              }),
              item.measured, !item.shared, !item.metadata.remote, !item.totals.special,
              item.totals.issues == 0, item.totals.offline == 0,
              item.isFolder || item.metadata.kind == .file,
              !runningApp.hasPrefix(item.path + "/"), item.path != runningApp,
              !item.path.hasPrefix(runningApp + "/") else { return false }
        if let cutoff = candidate.cutoff,
           item.totals.newest > cutoff || item.metadata.modified.timeIntervalSince1970 > Double(cutoff) { return false }
        return true
    }

    func validateCleanup(_ item: DiskEntry, candidate: Candidate, temp: String,
                         activeIDs: Set<String>, confirmation: String = "") throws {
        guard eligible(item, candidate: candidate) else { throw StorageFailure.protected }
        let path = item.path
        let roots = ["/Library/Caches", "/Library/Logs", "/.npm/_logs",
                     "/Library/Containers/com.apple.Safari/Data/Library/Caches",
                     "/Library/Containers/com.apple.SafariTechnologyPreview/Data/Library/Caches"]
        let packages = ["/.npm/_cacache", "/.npm/_npx", "/.npm/_prebuilds", "/.cache/node",
                        "/.cache/node-gyp", "/.node-gyp", "/.nvm/.cache"]
        var orphanData = false
        if candidate.orphan {
            guard let id = candidate.bundleID, CleanupDiscovery.looksLikeBundle(id),
                  !id.lowercased().hasPrefix("com.apple."), !id.lowercased().hasPrefix("group."),
                  candidate.cutoff != nil else { throw StorageFailure.protected }
            let support = home + "/Library/Application Support/" + id
            let cache = home + "/Library/Caches/" + id
            orphanData = path == home + "/Library/Preferences/" + id + ".plist" ||
                         path == support || path.hasPrefix(support + "/")
            guard orphanData || path == cache || path.hasPrefix(cache + "/") else { throw StorageFailure.protected }
            if orphanData && confirmation != "MOVER" { throw StorageFailure.reviewRequired }
        }
        let allowed = orphanData || roots.contains { path.hasPrefix(home + $0 + "/") }
            || packages.contains { path == home + $0 || path.hasPrefix(home + $0 + "/") }
            || (path.hasPrefix(temp + "/") && candidate.cutoff != nil)
            || (path.split(separator: "/").contains("node_modules") && access(to: item) == .personal)
        guard allowed, !path.split(separator: "/").contains(where: { $0.hasSuffix(".app") || $0.hasSuffix(".photoslibrary") }),
              item.url.resolvingSymlinksInPath().standardizedFileURL.path == path else {
            throw StorageFailure.protected
        }
        if let id = candidate.bundleID, activeIDs.contains(where: { id == $0 || id.hasPrefix($0 + ".") }) {
            throw StorageFailure.activeOwner
        }
        if CleanupDiscovery.foundOwner(candidate) { throw StorageFailure.installedOwner }
        if item.isFolder {
            var scanner = Scanner()
            let refreshed = try scanner.run([path])
            guard refreshed.totals == item.totals else { throw StorageFailure.changed }
        }
        guard try Metadata.read(path) == item.metadata else { throw StorageFailure.changed }
    }
}
