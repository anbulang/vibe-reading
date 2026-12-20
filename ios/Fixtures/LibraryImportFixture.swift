#if DEBUG
import Foundation

extension DebugFixture {
    /// 仅在显式的隔离走查中代替系统文件选择器。重复点击使用完全相同的文件。
    static func importFiles(for root: URL) throws -> [URL]? {
        guard let fixture = current, fixture.fresh, fixture.root == root else { return nil }
        let args = ProcessInfo.processInfo.arguments
        let single = args.contains("-vr-import-single")
        guard single || args.contains("-vr-import-mixed") else { return nil }
        let directory = root.deletingLastPathComponent().appending(path: "Import", directoryHint: .isDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        func sample(_ title: String, pages: Int) throws -> URL {
            let file = directory.appending(path: "\(title).pdf")
            if !fm.fileExists(atPath: file.path) {
                try SamplePDF.make(pages: pages).write(to: file, options: .atomic)
            }
            return file
        }
        let first = try sample("教材", pages: 3)
        if single { return [first] }
        let duplicate = directory.appending(path: "教材副本.pdf")
        if !fm.fileExists(atPath: duplicate.path) { try fm.copyItem(at: first, to: duplicate) }
        let invalid = directory.appending(path: "无效.pdf")
        try Data("invalid PDF".utf8).write(to: invalid, options: .atomic)
        let old = root.deletingLastPathComponent().appending(path: "滑动窗口.pdf")
        return [old, first, duplicate, invalid, try sample("讲义", pages: 2)]
    }
}
#endif
