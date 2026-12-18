import Darwin
import Foundation

struct FileID: Hashable, Sendable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }
}

struct Metadata: Equatable, Sendable {
    enum Kind: Sendable { case folder, file, link, other }
    let id: FileID
    let kind: Kind
    let modified: Date
    let created: Date
    let bytes: Int64
    let logical: Int64
    let remote: Bool
    let links: UInt16

    init(_ s: stat) {
        id = FileID(s)
        switch s.st_mode & S_IFMT {
        case S_IFDIR: kind = .folder
        case S_IFREG: kind = .file
        case S_IFLNK: kind = .link
        default: kind = .other
        }
        modified = Self.date(s.st_mtimespec)
        created = Self.date(s.st_birthtimespec)
        bytes = s.st_blocks * 512
        logical = s.st_size
        remote = s.st_flags & UInt32(SF_DATALESS) != 0
        links = s.st_nlink
    }

    private static func date(_ value: timespec) -> Date {
        Date(timeIntervalSince1970: Double(value.tv_sec) + Double(value.tv_nsec) / 1e9)
    }

    static func read(_ path: String) throws -> Metadata {
        var s = stat()
        guard lstat(path, &s) == 0 else { throw storageError(path, errno) }
        return Metadata(s)
    }
}

func storageError(_ path: String, _ code: Int32) -> NSError {
    NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: path])
}

struct Totals: Equatable, Sendable {
    var bytes: Int64 = 0
    var files: Int = 0
    var issues: Int = 0
    var offline: Int = 0
    var newest: Int64 = 0
    var special = false

    static func += (lhs: inout Self, rhs: Self) {
        lhs.bytes += rhs.bytes
        lhs.files += rhs.files
        lhs.issues += rhs.issues
        lhs.offline += rhs.offline
        lhs.newest = max(lhs.newest, rhs.newest)
        lhs.special = lhs.special || rhs.special
    }
}

struct DiskEntry: Identifiable, Sendable {
    let path: String
    let metadata: Metadata
    let totals: Totals
    var measured = true
    var shared = false
    var id: String { path }
    var isFolder: Bool { metadata.kind == .folder }
    var name: String { (path as NSString).lastPathComponent }
    var parent: String { (path as NSString).deletingLastPathComponent }
    var url: URL { URL(fileURLWithPath: path, isDirectory: isFolder) }
}

struct Checkpoint: Sendable {
    var stats = Totals()
    var path = ""
}

struct Issue: Identifiable, Sendable {
    var path: String
    var code: Int32
    var id: String { path }
    var message: String {
        switch code {
        case EACCES, EPERM: "Sin permiso de lectura"
        case ENOENT: "La ubicación ya no está disponible"
        case ELOOP: "Enlace circular"
        default: "No se pudo leer (error \(code))"
        }
    }
}

struct Scan: Sendable {
    var totals = Totals()
    var folders: [FileID: Totals] = [:]
    var hardlinks: [FileID: String] = [:]
    var largest: [DiskEntry] = []
    var issues: [Issue] = []
    var excluded = Set<String>()
    var roots = [DiskEntry]()
    var date = Date()
    var suggestions: [String: Candidate] = [:]

    func entry(_ path: String, _ metadata: Metadata) -> DiskEntry {
        var result = DiskEntry(path: path, metadata: metadata, totals: Totals())
        if metadata.kind == .folder {
            result = DiskEntry(path: path, metadata: metadata, totals: folders[metadata.id] ?? Totals(),
                               measured: folders[metadata.id] != nil && !excluded.contains(path))
        } else if metadata.kind == .file {
            let shared = hardlinks[metadata.id].map { $0 != path } ?? false
            result = DiskEntry(path: path, metadata: metadata,
                               totals: Totals(bytes: shared || metadata.remote ? 0 : metadata.bytes, files: 1),
                               shared: shared)
        }
        return result
    }

    // Keep the directory index in memory. Only load individual names for the level being viewed.
    func children(of parent: DiskEntry) throws -> [DiskEntry] {
        let current = try Metadata.read(parent.path)
        guard current.id == parent.metadata.id, current.kind == .folder, !current.remote else {
            throw StorageFailure.changed
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        let prefix = parent.path == "/" ? "/" : parent.path + "/"
        var result: [DiskEntry] = []
        for name in names {
            try Task.checkCancellation()
            let path = prefix + name
            guard let item = try? Metadata.read(path), item.kind != .other else { continue }
            result.append(entry(path, item))
        }
        result.sort { $0.totals.bytes > $1.totals.bytes }
        return result
    }
}

enum StorageFailure: LocalizedError {
    case changed, protected, incorrectConfirmation, noFolder, empty, activeOwner, installedOwner, reviewRequired, recycleDenied
    var errorDescription: String? {
        switch self {
        case .reviewRequired: "Escribe MOVER para confirmar el envío a la Papelera."
        case .recycleDenied: "macOS no confirmó el traslado a la Papelera."
        case .activeOwner: "La aplicación sigue abierta. Ciérrala antes de limpiar su caché."
        case .installedOwner: "La aplicación está instalada. Vuelve a comprobar los resultados."
        case .changed: "El elemento cambió desde el último análisis. Vuelve a escanear antes de continuar."
        case .protected: "Ubicación protegida. Revísala en el Finder o en su aplicación."
        case .incorrectConfirmation: "Escribe ELIMINAR para confirmar el borrado permanente."
        case .noFolder: "Elige una carpeta local. Los enlaces y las carpetas sin descargar no se recorren."
        case .empty: "No se encontró ninguna carpeta accesible en esta ubicación."
        }
    }
}
