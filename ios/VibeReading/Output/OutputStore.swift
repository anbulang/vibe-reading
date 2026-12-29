import Foundation

enum OutputStoreError: LocalizedError {
    case outdated, missingClip, damaged

    var errorDescription: String? {
        switch self {
        case .outdated: "这本书或讲解已变化。已保留当前内容，请核对后重试。"
        case .missingClip: "暂时读不到这个录制片段，其他内容仍可查看。"
        case .damaged: "讲解记录不完整，已保留原文件。"
        }
    }
}

private struct OutputFile: Codable {
    let format: Int
    let archive: OutputArchive

    func checked(for scope: OutputScope) throws -> OutputArchive {
        guard format == 1, archive.scope == scope, archive.revision != nil,
              archive.completed.allSatisfy({ $0.finishedAt != nil }), archive.draft?.finishedAt == nil
        else { throw OutputStoreError.damaged }
        var boards = [UUID: OutputBoard]()
        var clipIDs = Set<UUID>()
        for take in archive.takes {
            let view = take.view
            guard boards[take.id] == nil, take.parentID.map({ boards[$0] != nil }) != false,
                  take.duration >= 0, take.duration < Int.max / 2, view.ratio.isFinite,
                  view.paperY.isFinite, view.textY.isFinite, view.mapScale?.isFinite != false,
                  view.mapCenter?.x.isFinite != false, view.mapCenter?.y.isFinite != false,
                  take.hints.allSatisfy({ $0.time >= 0 && $0.time <= take.duration && !$0.version.isEmpty }),
                  take.gaps.allSatisfy({ $0 >= 0 && $0 <= take.duration }) else { throw OutputStoreError.damaged }
            var last = 0
            for clip in take.clips {
                guard clipIDs.insert(clip.id).inserted, clip.start >= last,
                      clip.duration > 0, clip.end <= take.duration else { throw OutputStoreError.damaged }
                last = clip.end
            }
            let initial = take.parentID.flatMap { boards[$0] } ?? .init()
            var board = initial
            var time = 0
            for step in take.steps {
                if case .strokes(_, _, let inserted) = step.change {
                    guard inserted.allSatisfy({ archive.ink[$0]?.isEmpty == false }) else { throw OutputStoreError.damaged }
                }
                guard step.time >= time, step.time <= take.duration, step.apply(to: &board)
                else { throw OutputStoreError.damaged }
                time = step.time
            }
            guard board == take.board, !take.clips.isEmpty || board.expressesChange(from: initial)
            else { throw OutputStoreError.damaged }
            boards[take.id] = board
        }
        return archive
    }
}

extension BookLibrary {
    private func outputContext(_ scope: OutputScope) throws -> OrganizationArchive {
        let archive = try organizationArchive(for: scope.bookID)
        guard archive.origin.entryID == scope.entryID, archive.record(for: scope.pages) != nil
        else { throw OutputStoreError.outdated }
        return archive
    }

    // 当前版的范围已由整理写入时核对。手工分章变更后按实际页段核对，不以标题判断。
    func outputChapter(_ scope: OutputScope, in archive: OrganizationArchive) throws -> Chapter? {
        guard !archive.isReadOnly, let latest = archive.record(for: scope.pages)?.latest else { return nil }
        if archive.origin.chapterRevision == latest.chapterRevision {
            return Chapter(title: latest.materials.chapter, pages: scope.pages)
        }
        let book = try organizationBook(id: scope.bookID, origin: archive.origin)
        return book.chapters.first { $0.pages == scope.pages }
    }

    private func outputDirectory(_ scope: OutputScope, create: Bool) throws -> URL {
        var folder = try checkedFolder(for: scope.bookID)
        for name in ["Output", "\(scope.pages.lowerBound)-\(scope.pages.upperBound)"] {
            folder = folder.appendingPathComponent(name, isDirectory: true)
            if try !AtomicFiles.checkType(folder, .typeDirectory), create {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            }
        }
        return folder
    }

    func loadOutput(_ scope: OutputScope) throws -> OutputArchive {
        _ = try outputContext(scope)
        return try readOutput(scope)
    }

    func readOutput(_ scope: OutputScope) throws -> OutputArchive {
        let file = try outputDirectory(scope, create: false).appending(path: "lesson.plist")
        guard let bytes = try AtomicFiles.read(file, in: root) else { return OutputArchive(scope: scope) }
        let decoded = try PropertyListDecoder().decode(OutputFile.self, from: bytes)
        return try decoded.checked(for: scope)
    }

    func outputMediaURL(for scope: OutputScope, clip: OutputClip, creating: Bool = false) throws -> URL {
        let archive = try outputContext(scope)
        if creating && archive.isReadOnly { throw OutputStoreError.outdated }
        let folder = try outputDirectory(scope, create: creating)
        let file = folder.appending(path: clip.fileName)
        let exists = try AtomicFiles.checkType(file, .typeRegular)
        if creating {
            guard !exists else { throw OutputStoreError.outdated }
        } else if !exists || ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) <= 0 {
            throw OutputStoreError.missingClip
        }
        return file
    }

    @discardableResult
    func saveOutput(_ proposed: OutputArchive) throws -> OutputArchive {
        let scope = proposed.scope
        let source = try outputContext(scope)
        let disk = try readOutput(scope)
        guard !source.isReadOnly, proposed.revision == disk.revision,
              proposed.completed.starts(with: disk.completed),
              proposed.completed.count <= disk.completed.count + 1 else { throw OutputStoreError.outdated }
        let next = proposed.completed.dropFirst(disk.completed.count).first
        let changing = next ?? proposed.draft
        guard next == nil || proposed.draft == nil else { throw OutputStoreError.outdated }
        if let changing {
            if let old = disk.draft {
                guard old.id == changing.id, old.parentID == changing.parentID,
                      changing.clips.starts(with: old.clips) else { throw OutputStoreError.outdated }
            } else if try outputChapter(scope, in: source) == nil {
                guard let previous = emptiedOutputDrafts[scope], previous.revision == disk.revision,
                      previous.id == changing.id, previous.parent == changing.parentID else {
                    throw OutputStoreError.outdated
                }
            }
        }
        var archive = proposed
        archive.removeUnusedInk()
        for (id, bytes) in disk.ink where archive.ink[id] != nil {
            guard archive.ink[id] == bytes else { throw OutputStoreError.outdated }
        }
        if archive == disk { return disk }
        let revision = UUID()
        archive.revision = revision
        let file = OutputFile(format: 1, archive: archive)
        _ = try file.checked(for: scope)
        let oldClips = Set(disk.takes.flatMap(\.clips).map(\.id))
        for clip in changing?.clips ?? [] where !oldClips.contains(clip.id) {
            _ = try outputMediaURL(for: scope, clip: clip)
        }
        let folder = try outputDirectory(scope, create: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(file)
        try Task.checkCancellation()
        try writeOutput(data, folder.appending(path: "lesson.plist"))
        if changing == nil, let old = disk.draft {
            emptiedOutputDrafts[scope] = (revision, old.id, old.parentID)
        } else {
            emptiedOutputDrafts[scope] = nil
        }
        if changing == nil, let old = disk.draft {
            removeClips(old.clips, from: folder, keeping: archive)
        }
        return archive
    }

    // 明确放弃时，新片段可能早于草稿自动保存。清单写入成功、版本和归属仍一致才回收。
    func releaseDiscardedOutput(_ take: OutputTake, after saved: OutputArchive) {
        guard let disk = try? loadOutput(saved.scope), disk.revision == saved.revision, disk.draft == nil,
              let folder = try? outputDirectory(saved.scope, create: false) else { return }
        if emptiedOutputDrafts[saved.scope]?.id == take.id { emptiedOutputDrafts[saved.scope] = nil }
        removeClips(take.clips, from: folder, keeping: disk)
    }

    private func removeClips(_ clips: [OutputClip], from folder: URL, keeping archive: OutputArchive) {
        let used = Set(archive.takes.flatMap(\.clips).map(\.id))
        for clip in clips where !used.contains(clip.id) {
            let url = folder.appending(path: clip.fileName)
            if (try? AtomicFiles.checkType(url, .typeRegular)) == true { try? FileManager.default.removeItem(at: url) }
        }
    }
}
