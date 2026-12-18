import Darwin
import Foundation

struct AccessCheck: Identifiable, Sendable {
    enum Result: Equatable, Sendable { case readable, denied, missing, failure(Int32) }
    var name: String
    var path: String
    var result: Result
    var id: String { path }

    // Opening the directory tests this running copy's effective access, without reading file contents.
    static func probe(_ path: String) -> Result {
        guard let handle = opendir(path) else { return status(errno) }
        defer { closedir(handle) }
        errno = 0
        if readdir(handle) == nil && errno != 0 { return status(errno) }
        return .readable
    }

    private static func status(_ code: Int32) -> Result {
        switch code {
        case EPERM, EACCES: .denied
        case ENOENT: .missing
        default: .failure(code)
        }
    }

    static func check(home: String = NSHomeDirectory()) -> [Self] {
        [("Mensajes", "/Library/Messages"), ("Safari", "/Library/Safari"),
         ("Mail", "/Library/Mail"), ("Papelera", "/.Trash")].map {
            AccessCheck(name: $0.0, path: home + $0.1, result: probe(home + $0.1))
        }
    }
}
