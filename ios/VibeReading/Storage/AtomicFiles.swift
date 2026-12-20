import Foundation

enum AtomicFiles {
    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    /// 允许尚未创建的目录或文件。现有条目必须是预期类型，不能跟随链接。
    @discardableResult
    static func checkType(_ url: URL, _ expected: FileAttributeType) throws -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == expected else { throw LibraryError.damaged }
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }

    /// 普通保存、覆盖前的版本核对和失败重试都经过这里，逐层检查 Books 到目标文件。
    static func read(_ file: URL, in root: URL) throws -> Data? {
        let parents = file.deletingLastPathComponent().pathComponents
        let base = root.pathComponents
        guard parents.starts(with: base) else { throw LibraryError.damaged }
        var directory = root
        guard try checkType(directory, .typeDirectory) else { return nil }
        for component in parents.dropFirst(base.count) {
            guard component != "..", component != "." else { throw LibraryError.damaged }
            directory = directory.appendingPathComponent(component, isDirectory: true)
            guard try checkType(directory, .typeDirectory) else { return nil }
        }
        guard try checkType(file, .typeRegular) else { return nil }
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
