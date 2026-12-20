import Foundation

enum AtomicFiles {
    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    static func read(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    static func folder(_ name: String, root: URL) throws -> URL {
        guard !name.isEmpty, name.utf8.count <= 128,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return root.appendingPathComponent(name, isDirectory: true)
    }
}
