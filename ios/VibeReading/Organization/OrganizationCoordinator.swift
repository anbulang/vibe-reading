import Foundation
import Observation

@MainActor @Observable
final class OrganizationCoordinator {
    struct Reading {
        let book: Book
        let cards: ChapterCards
        let readOnly: Bool
    }

    enum Status: Equatable { case running, needsUpdate, local, ready, partial, failed, authorizationRequired }
    typealias Recognize = @Sendable (InkAttachment) async throws -> String?
    private typealias Attempt = OrganizationArchive.Attempt

    private struct Job {
        let id: UUID
        let input: OrganizationInput
        let grant: CloudAuthorization?
        let manual: Bool
        let task: Task<Void, Never>
        var attempt: Attempt?
        var origin: OrganizationArchive.Origin?
        var dispatching = false
    }

    private let library: BookLibrary
    private let store: ReaderStore
    private let settings: CloudSettings
    private let reading: () -> Reading?
    private let recognize: Recognize
    private let ink: InkSession?
    @ObservationIgnored private var inkScans: [Range<Int>: Task<Void, Never>] = [:]
    @ObservationIgnored private var candidateText: [String: String] = [:]
    @ObservationIgnored private var generation = 0
    private var jobs: [Range<Int>: Job] = [:]
    private var inputs: [Range<Int>: OrganizationInput.Content] = [:]
    private var recognized: [Range<Int>: [InkAttachment]] = [:]
    private(set) var archive: OrganizationArchive?
    private(set) var latestChapter: Chapter?
    private(set) var errors: [Range<Int>: String] = [:]

    init(library: BookLibrary, store: ReaderStore, settings: CloudSettings,
         ink: InkSession? = nil, recognize: @escaping Recognize = InkRecognition.recognize,
         reading: @escaping () -> Reading?) {
        self.library = library
        self.store = store
        self.settings = settings
        self.ink = ink
        self.recognize = recognize
        self.reading = reading
        settings.onOrganizationRevoke = { [weak self] in self?.revoke() }
        // 补充偏好改变使旧材料失效，不撤销授权，也不主动整理。
        settings.onSupplementsChange = { [weak self] in self?.sourceDidChange() }
    }

    private func input(for chapter: Chapter) -> OrganizationInput? {
        guard let current = reading(), current.book.chapter(containing: chapter.id) == chapter else { return nil }
        return .init(book: current.book, chapter: chapter, cards: current.cards, supplements: settings.supplementsEnabled)
    }

    func status(for chapter: Chapter) -> Status? {
        let pages = chapter.pages
        guard let current = input(for: chapter) else { return nil }
        if let job = jobs[pages] {
            guard matches(job.input, current) else { return .needsUpdate }
            if !job.task.isCancelled { return .running }
            return job.attempt != nil && settings.organizationAuthorization == nil ? .authorizationRequired : .failed
        }
        guard let record = archive?.record(for: pages) else {
            if errors[pages] != nil { return .failed }
            return archive?.records.contains { $0.latest.materials.pages.overlaps(pages) } == true ? .needsUpdate : nil
        }
        guard !current.book.chapterLoadFailed, record.latest.chapterRevision == current.book.chapterRevision,
              inputs[pages] == current.content else { return .needsUpdate }
        // 只有已落盘、同一版的云端失败需要恢复授权。新材料和本机写入失败仍可在本机处理。
        if record.status == .retry, settings.organizationAuthorization == nil { return .authorizationRequired }
        guard errors[pages] == nil else { return .failed }
        switch record.status {
        case .local: return .local
        case .ready: return record.latest.partial ? .partial : .ready
        case .running, .retry: return .failed
        }
    }

    func saveMap(_ change: ChapterMapChange, in shown: OrganizationReview, cards: ChapterCards,
                 sections: [ChapterMaterials.Section], current: Bool) async throws -> ChapterMapSaveResult {
        try await library.editMap(change, in: shown, cards: cards, sections: sections, current: current)
        // 原子写入已结束。此后即使取消或读盘失败，也只能重新读取，不能再次提交同一操作。
        do {
            try await reload()
            return .saved
        } catch {
            return .savedAwaitingRead
        }
    }

    // 恢复与预览只核对原卡和版本。任何设置变化都不在这里发起任务。
    func reload() async throws {
        let session = generation
        guard let source = reading() else { return }
        let before = archive?.origin
        let disk = try await library.organizationArchive(for: source.book.id)
        var valid: [Range<Int>: OrganizationInput.Content] = [:]
        for record in disk.records {
            guard session == generation else { return }
            let pages = record.latest.materials.pages
            guard let chapter = source.book.chapter(containing: pages.lowerBound), chapter.pages == pages else { continue }
            let input = OrganizationInput(book: source.book, chapter: chapter, cards: source.cards,
                                          supplements: settings.supplementsEnabled)
            let (content, version) = try await input.versioned()
            if version == record.latest.version { valid[pages] = content }
        }
        guard let current = reading(), current.book.id == source.book.id,
              current.book.chapterRevision == source.book.chapterRevision, generation == session
        else { return }
        if archive?.origin != before {
            // 计算摘要时同书其他任务可能先发布。只合并仍属同一次导入、同一版的材料，
            // 不让较早的读档覆盖已发布的任务状态、人工编辑或其他章节的新版。
            guard let archive, archive.origin.matchesSource(disk.origin) else { return }
            for (pages, content) in valid {
                guard let loaded = disk.record(for: pages)?.latest,
                      archive.record(for: pages)?.latest.matches(loaded) == true else { continue }
                inputs[pages] = content
            }
            return
        }
        inputs = valid
        archive = disk
        if latestChapter == nil, let pages = disk.contents.recentPages, disk.record(for: pages) != nil,
           let chapter = current.book.chapter(containing: pages.lowerBound), chapter.pages == pages {
            latestChapter = chapter
        }
    }

    func reset() {
        generation += 1
        for scan in inkScans.values { scan.cancel() }
        inkScans.removeAll()
        candidateText.removeAll()
        for job in jobs.values { cancel(job) }
        jobs.removeAll()
        inputs.removeAll()
        recognized.removeAll()
        errors.removeAll()
        archive = nil
        latestChapter = nil
    }

    private func revoke() {
        // 尚未存入本地版的任务仍要记下本次到达，重新授权后不能补发。
        for job in jobs.values where job.attempt != nil { cancel(job) }
    }

    // 书库队列可能正在处理其他事务。原卡改变时同步取消，存储层在原子写入前再检查取消。
    func sourceDidChange() {
        for job in jobs.values where !job.task.isCancelled {
            if let current = input(for: job.input.chapter), matches(job.input, current) { continue }
            cancel(job)
        }
    }

    private func cancel(_ job: Job) {
        job.task.cancel()
        guard let attempt = job.attempt, let origin = job.origin else { return }
        // 传输不一定立即响应取消，不能等它返回后才允许旧书重试。
        Task { [library, weak self] in
            guard let disk = try? await library.interruptOrganization(for: job.input.book, origin: origin, attempt: attempt),
                  self?.archive?.record(for: attempt.pages)?.status == .running(attempt) else { return }
            self?.archive = disk
        }
    }

    @discardableResult
    func organize(_ chapter: Chapter, manual: Bool) -> Task<Void, Never>? {
        guard let input = input(for: chapter), reading()?.readOnly == false, !input.book.chapterLoadFailed,
              archive?.isReadOnly != true else { return nil }
        let pages = chapter.pages
        if manual, settings.organizationAuthorization == nil, status(for: chapter) == .authorizationRequired { return nil }
        if let existing = jobs[pages] {
            if !existing.task.isCancelled, matches(existing.input, input) {
                // 等待自动去重的任务可能直接返回。显式重试只与同授权的手动任务或已发请求合并。
                if !manual || ((existing.manual || existing.dispatching) && existing.grant == settings.organizationAuthorization) {
                    return existing.task
                }
            }
            cancel(existing)
        }
        // 自动往返命中同一版只做去重，不抢走另一章的进度或重试入口。
        if manual || inputs[pages] == nil || archive?.record(for: pages)?.latest.chapterRevision != input.book.chapterRevision
            || inputs[pages] != input.content {
            latestChapter = chapter
        }
        errors[pages] = nil
        let id = UUID()
        let task = Task { [weak self] in
            guard let self, let job = jobs[pages], job.id == id else { return }
            await run(job)
        }
        jobs[pages] = Job(id: id, input: input, grant: settings.organizationAuthorization, manual: manual, task: task)
        return task
    }

    private func matches(_ original: OrganizationInput, _ current: OrganizationInput) -> Bool {
        guard original.book.url == current.book.url, original.book.id == current.book.id,
              original.book.title == current.book.title, original.chapter == current.chapter,
              original.book.chapterRevision == current.book.chapterRevision, !current.book.chapterLoadFailed,
              original.supplements == current.supplements else { return false }
        return original.cards == current.cards || original.content == current.content
    }

    private func valid(_ job: Job) -> Bool {
        guard !Task.isCancelled, jobs[job.input.chapter.pages]?.id == job.id,
              reading()?.readOnly == false, let current = input(for: job.input.chapter) else { return false }
        return matches(job.input, current)
    }

    private func run(_ job: Job) async {
        let input = job.input, book = input.book, pages = input.chapter.pages
        defer { if jobs[pages]?.id == job.id { jobs[pages] = nil } }
        var pending: (OrganizationArchive.Origin, Attempt)?
        do {
            let disk = try await library.organizationArchive(for: book.id)
            guard !disk.isReadOnly, disk.origin.chapterRevision == book.chapterRevision, valid(job)
            else { throw OrganizationStoreError.outdated }
            // 未收录笔迹不参与材料版本。即使本章个人材料不变，也可能刚写了新的一笔。
            prepareInk(input, ignored: disk.ignoredInkIDs)
            let (content, version) = try await input.versioned()
            if !job.manual, disk.record(for: pages)?.latest.version == version {
                // 计算摘要时，另一章或人工编辑可能已经提交。
                let current = try await library.checkedOrganization(for: book, origin: disk.origin)
                if let record = current.record(for: pages), record.latest.version == version,
                   record.latest.chapterRevision == book.chapterRevision, valid(job) {
                    inputs[pages] = content
                    archive = current
                    return
                }
            }
            let prepared = try await input.prepare(service: job.grant?.service, recognize: recognize)
            guard valid(job) else { throw OrganizationStoreError.outdated }
            let (saved, attempt) = try await library.beginOrganization(
                for: book, origin: disk.origin, materials: prepared.materials, version: version,
                automatic: !job.manual, send: prepared.evidence != nil && job.grant == settings.organizationAuthorization,
                makeRecent: latestChapter == input.chapter)
            if let attempt { pending = (disk.origin, attempt) }
            guard valid(job) else { throw OrganizationStoreError.outdated }
            inputs[pages] = content
            recognized[pages] = prepared.recognized
            archive = saved
            guard let attempt, let evidence = prepared.evidence, let grant = job.grant else { return }
            jobs[pages]?.attempt = attempt
            jobs[pages]?.origin = disk.origin
            let result = try await settings.sendOrganization(evidence, authorization: grant) { [weak self] in
                guard let self,
                      let latest = try? await library.checkedOrganization(for: book, origin: disk.origin),
                      latest.record(for: pages)?.status == .running(attempt) else { return false }
                guard valid(job), settings.organizationAuthorization == grant else { return false }
                jobs[pages]?.dispatching = true
                return true
            }
            guard valid(job), settings.organizationAuthorization == grant else { throw OrganizationStoreError.outdated }
            let final = try await library.finishOrganization(for: book, origin: disk.origin,
                                                            attempt: attempt, result: result)
            if jobs[pages]?.id == job.id { archive = final }
        } catch {
            // 取消不影响收尾事务，否则旧书在同一进程重开时会一直显示进行中。
            if let (origin, attempt) = pending {
                let cleanup = Task { [library] in
                    try await library.interruptOrganization(for: book, origin: origin, attempt: attempt)
                }
                if let saved = try? await cleanup.value, jobs[pages]?.id == job.id { archive = saved }
            }
            guard jobs[pages]?.id == job.id else { return }
            errors[pages] = (error as? CloudError)?.message ?? "本次整理未完成，请核对原书后重试。"
        }
    }

    func recognizedText(for copy: InkAttachment) -> String? {
        guard copy.inkOnly != true else { return nil }
        if let text = copy.recognizedText { return text }
        return recognized.values.joined().first {
            $0.id == copy.id && $0.page == copy.page && $0.drawingData == copy.drawingData
        }?.recognizedText
    }

    // 独立的本机任务，不占用联网任务或阻塞原卡整理。只保留最近的少量文字，不写入存档。
    private func prepareInk(_ source: OrganizationInput, ignored: Set<String>) {
        let pages = source.chapter.pages
        guard inkScans[pages] == nil else { return }
        inkScans[pages] = Task(priority: .utility) { [weak self, ink, store, candidateText, recognize] in
            await ink?.flush()
            guard !Task.isCancelled else { return }
            let text = try? await source.candidateText(store: store, ignored: ignored, cached: candidateText,
                                                      recognize: recognize)
            guard let self, !Task.isCancelled else { return }
            self.inkScans[pages] = nil
            guard let text, !text.isEmpty else { return }
            self.candidateText.merge(text) { _, updated in updated }
            if self.candidateText.count > OrganizationInput.candidateTextLimit { self.candidateText = text }
        }
    }

    func inkSuggestions(for chapter: Chapter) async throws -> [InkCandidate] {
        let session = generation
        await inkScans[chapter.pages]?.value
        try Task.checkCancellation()
        guard session == generation, let source = input(for: chapter) else { throw OrganizationStoreError.outdated }
        let disk = try await library.organizationArchive(for: source.book.id)
        let result = try await source.suggestions(store: store, ignored: disk.ignoredInkIDs, cached: candidateText,
                                                  recognize: recognize)
        guard session == generation, let current = input(for: chapter), matches(source, current)
        else { throw OrganizationStoreError.outdated }
        return result
    }
}
