import CryptoKit
import Foundation

/// 只保存已核对的建议及其出处。原话、原卡和手写副本由阅读存档持有。
struct OrganizationItem: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable { case summary, supplement }
    enum PersonalSource: Codable, Hashable, Sendable {
        case note(cardID: UUID)
        case ink(cardID: UUID, attachmentID: UUID)
    }

    // 只记录实际发送的文字摘要。每一项和具体的备注、手写副本或消息配对，
    // 不能用整章版本代替，也不能将两份手写的内容互换。
    enum Citation: Codable, Hashable, Sendable {
        case personal(PersonalSource)
        case message(cardID: UUID, messageID: UUID)

        static func digest(_ text: String) -> Data {
            Data(SHA256.hash(data: Data(text.libraryNameKey.utf8)))
        }
    }

    var id = UUID()
    let kind: Kind
    let sectionID: String
    let title: String
    let summary: String
    var cardIDs: [UUID] = []
    var messageIDs: [UUID] = []
    var anchors: [TextAnchor] = []
    var needsReview = false
    // 仅供本机区分同卡的备注和每份手写转写。旧档没有这一项。
    var personalSources: Set<PersonalSource>?
    var textDigests: [Citation: Data]?
}

struct OrganizationArchive: Sendable, Equatable {
    struct Attempt: Codable, Equatable, Sendable {
        let bookID: String
        let pages: Range<Int>
        let chapterRevision: UUID?
        let version: String
        let requestID: UUID
        let session: UUID
    }

    struct Edition: Codable, Equatable, Sendable {
        let materials: ChapterMaterials
        let version: String
        let chapterRevision: UUID?
        var items: [OrganizationItem] = []
        var partial = false
        var enhanced = false
        var relations: [OrganizationRelation] = []
        // 同一输入也能重新增强。请求身份只用于核对所见结果，不能参与材料版本。
        var resultID: UUID?

        func matches(_ other: Edition) -> Bool {
            version == other.version && chapterRevision == other.chapterRevision && materials == other.materials
        }
    }

    enum Status: Codable, Equatable, Sendable {
        case local, running(Attempt), ready, retry
    }

    struct Record: Codable, Equatable, Sendable {
        var latest: Edition
        var previous: Edition?
        var status: Status = .local
        var processed: Set<String> = []
        // 跟随书目内的章范围，不随重整切换版次。旧档没有这一项。
        var mapEdits: ChapterMapEdits?
        // 旧章缺少时间时保留原来最近章的提示，不拿打开书的时间代替。
        var organizedAt: Date?

        mutating func select(_ local: Edition) {
            guard !latest.matches(local) else { return }
            let next = local.materials
            if next.chapterVerified, next.bookID == latest.materials.bookID, next.pages == latest.materials.pages {
                mapEdits?.followChapterRename(from: latest.materials, to: next.chapter, sections: next.sections)
            }
            // 回到已成功的版本可直接复用。连续失败的本地版不能挤掉上次成功的整理。
            if let saved = previous, saved.enhanced, saved.matches(local) {
                previous = latest
                latest = saved
                status = .ready
            } else {
                if latest.enhanced || previous?.enhanced != true { previous = latest }
                latest = local
                status = .local
            }
        }
    }

    struct Adjustment: Codable, Equatable, Sendable {
        var title: String?
        var expanded: Bool?
        // 移动 AI 主题也会固定标题。仅在明确改名时标记为读者标题，旧记录不推测。
        var renamed: Bool?
    }

    struct Contents: Codable, Equatable, Sendable {
        let bookID: String
        var records: [Record] = []
        // 老存档没有可靠的开始顺序，缺失时阅读页沿用当前章。
        var recentPages: Range<Int>?
        var ignoredInkIDs: Set<String> = []
        var adjustments: [String: Adjustment] = [:]
    }

    struct Origin: Equatable, Sendable {
        let entryID: UUID?
        let chapterLoadFailed: Bool
        let chapterRevision: UUID?
        let source: LibrarySourceVersion
        let revision: UUID?
        let session: UUID
    }

    let origin: Origin
    private(set) var contents: Contents
    var isReadOnly: Bool { origin.chapterLoadFailed }
    var records: [Record] { contents.records }
    var ignoredInkIDs: Set<String> {
        get { contents.ignoredInkIDs }
        set { contents.ignoredInkIDs = newValue }
    }

    init(origin: Origin, contents: Contents) {
        self.origin = origin
        self.contents = contents
        for i in contents.records.indices {
            if case let .running(task) = contents.records[i].status,
               origin.chapterLoadFailed || task.session != origin.session || task.chapterRevision != origin.chapterRevision {
                self.contents.records[i].status = .retry
            }
        }
    }

    // 书库会话和乐观锁只用于提交，比对可见结果时不包含这些临时信息。
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.contents == rhs.contents }

    func record(for pages: Range<Int>) -> Record? {
        records.first { $0.latest.materials.pages == pages }
    }

    /// 先提交本地版和已处理标记，保存成功后才能发送。版本由调用方据材料及相关设置计算。
    /// 未授权时也记为已处理，避免开权限或重启后自动补发。手动重试永远产生新请求。
    mutating func begin(_ materials: ChapterMaterials, version: String, for book: Book,
                        automatic: Bool, send: Bool, makeRecent: Bool = true) -> Attempt? {
        guard !isReadOnly, materials.bookID == contents.bookID, book.id == contents.bookID, !version.isEmpty,
              book.chapterRevision == origin.chapterRevision,
              let chapter = book.chapter(containing: materials.pages.lowerBound),
              chapter.pages == materials.pages, chapter.title == materials.chapter else { return nil }
        let local = Edition(materials: materials, version: version, chapterRevision: book.chapterRevision)
        let index = records.firstIndex { $0.latest.materials.pages == materials.pages }
        let existing = index.map { records[$0] }
        var record = existing ?? Record(latest: local)
        record.select(local)
        let first = record.processed.insert(version).inserted
        var request: Attempt?
        if send, materials.chapterVerified, !chapter.needsReview, !book.chapterLoadFailed, !automatic || first {
            let task = Attempt(bookID: book.id, pages: materials.pages, chapterRevision: book.chapterRevision,
                               version: version, requestID: UUID(), session: origin.session)
            record.status = .running(task)
            request = task
        }
        if makeRecent && (!automatic || existing != record) {
            record.organizedAt = .now
            contents.recentPages = materials.pages
        }
        if let index { contents.records[index] = record }
        else { contents.records.append(record) }
        return request
    }

    mutating func finish(_ task: Attempt, items: [OrganizationItem], partial: Bool = false,
                         relations: [OrganizationRelation] = []) -> Bool {
        guard let index = records.firstIndex(where: { $0.status == .running(task) }) else { return false }
        var record = records[index]
        guard items.allSatisfy({ $0.references(record.latest.materials) }),
              OrganizationRelation.valid(relations, in: record.latest.materials) else { return false }
        // 首次增强同一版本时不挤走早先版本。手动重整成功后可回看旧的增强结果。
        if record.latest.enhanced { record.previous = record.latest }
        record.latest.resultID = task.requestID
        record.latest.items = items
        record.latest.relations = relations
        record.latest.partial = partial
        record.latest.enhanced = true
        record.status = .ready
        contents.records[index] = record
        return true
    }

    mutating func fail(_ task: Attempt) -> Bool {
        guard let index = records.firstIndex(where: { $0.status == .running(task) }) else { return false }
        contents.records[index].status = .retry
        return true
    }

    mutating func setMapEdits(_ edits: ChapterMapEdits, for pages: Range<Int>) throws {
        guard let index = records.firstIndex(where: { $0.latest.materials.pages == pages })
        else { throw OrganizationStoreError.outdated }
        contents.records[index].mapEdits = edits
    }

    mutating func adjust(_ value: Adjustment, section: ChapterMaterials.Section, in materials: ChapterMaterials) {
        guard materials.bookID == contents.bookID, materials.sections.contains(section) else { return }
        contents.adjustments[section.adjustmentKey(in: materials)] = value
    }

    func adjustment(for section: ChapterMaterials.Section, in materials: ChapterMaterials) -> Adjustment? {
        guard materials.bookID == contents.bookID else { return nil }
        return contents.adjustments[section.adjustmentKey(in: materials)]
    }
}

extension OrganizationArchive.Edition {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        materials = try values.decode(ChapterMaterials.self, forKey: .materials)
        version = try values.decode(String.self, forKey: .version)
        chapterRevision = try values.decodeIfPresent(UUID.self, forKey: .chapterRevision)
        items = try values.decode([OrganizationItem].self, forKey: .items)
        partial = try values.decode(Bool.self, forKey: .partial)
        enhanced = try values.decode(Bool.self, forKey: .enhanced)
        // 沿用原格式。旧版没有关系记录，不能从摘要推断。
        resultID = try values.decodeIfPresent(UUID.self, forKey: .resultID)
        relations = try values.decodeIfPresent([OrganizationRelation].self, forKey: .relations) ?? []
    }
}

private extension ChapterMaterials.Section {
    func adjustmentKey(in materials: ChapterMaterials) -> String {
        // 同书内已核实的标题锚点不受章界影响。其余调整只在原范围回看，不按同名标题迁移。
        if materials.chapterVerified, !source.needsReview, let heading = source.heading,
           !heading.needsReview, heading.page.bookID == materials.bookID, source.contains(heading) {
            return "\(id)-\(heading.quote)"
        }
        return "\(materials.pages.lowerBound)-\(materials.pages.upperBound)-\(id)"
    }
}

extension OrganizationItem {
    // 云端解析负责对照请求核对原文。此处再核对轻量索引，防止挂到另一章、另一节或另一张卡。
    func references(_ materials: ChapterMaterials) -> Bool {
        guard let section = materials.sections.first(where: { $0.id == sectionID }),
              !anchors.isEmpty || (kind == .summary && (!cardIDs.isEmpty || !messageIDs.isEmpty)),
              anchors.allSatisfy({ $0.page.bookID == materials.bookID && materials.pages.contains($0.page.index)
                  && !$0.needsReview && section.source.contains($0) }) else { return false }
        let cards = section.cards.filter { cardIDs.isEmpty || cardIDs.contains($0.id) }
        if let personalSources {
            guard kind == .summary, !cardIDs.isEmpty, !personalSources.isEmpty, personalSources.allSatisfy({ source in
                switch source {
                case .note(let id): return cards.contains { $0.id == id }
                case .ink(let id, let copy): return cards.contains { $0.id == id && $0.attachmentIDs.contains(copy) }
                }
            }) else { return false }
        }
        if let textDigests {
            var expected = Set((personalSources ?? []).map(Citation.personal))
            for card in cards {
                for message in card.messages where messageIDs.contains(message.id) {
                    expected.insert(.message(cardID: card.id, messageID: message.id))
                }
            }
            guard kind == .summary, !textDigests.isEmpty, expected == Set(textDigests.keys),
                  textDigests.values.allSatisfy({ $0.count == SHA256.byteCount }) else { return false }
        }
        let messages = Set(cards.flatMap(\.messages).map(\.id))
        return Set(cardIDs).isSubset(of: cards.map(\.id)) && Set(messageIDs).isSubset(of: messages)
    }
}
