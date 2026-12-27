import XCTest
@testable import VibeReading

@MainActor
final class ChapterMapLayoutTests: CloudPDFTestCase {
    func testFitDragAndCollapsedEdges() throws {
        let sample = try chapter([0, 1, 0, 0, 2, 1, 0, 0])
        let initial = sample.map()
        let a = initial.cards[0].id, b = initial.cards[1].id
        let group = initial.cards[1].groupID
        var edits = ChapterMapEdits(relations: [.manual(.example, from: a, to: b)])
        let layout = ChapterMapLayout(map: sample.map(edits))
        XCTAssertEqual(layout.frames.count, 8 + 3 + 4)
        checkGeometry(layout)
        let left = try XCTUnwrap(layout.frames[.section(initial.sections[0].key)])
        let right = try XCTUnwrap(layout.frames[.section(initial.sections[1].key)])
        XCTAssertLessThan(left.maxX, layout.topic.midX)
        XCTAssertGreaterThan(right.minX, layout.topic.midX)
        XCTAssertEqual(left.minY, right.minY)
        XCTAssertGreaterThan(left.minY, layout.topic.maxY)

        let size = CGSize(width: 280, height: 640)
        var view = ChapterMapViewport(bounds: layout.bounds, size: size)
        checkFit(view, layout.bounds, size)
        view.zoom(to: 2, at: CGPoint(x: 140, y: 320))
        let drag = view.canvasDelta(CGSize(width: 50, height: -16))
        XCTAssertEqual(drag.width, 25, accuracy: 0.01)
        XCTAssertEqual(drag.height, -8, accuracy: 0.01)
        edits.offsets[.group(group)] = drag
        let moved = ChapterMapLayout(map: sample.map(edits))
        for node: ChapterMap.Node in [.group(group), .card(b), .card(initial.cards[2].id)] {
            let before = try XCTUnwrap(layout.frames[node])
            XCTAssertEqual(moved.frames[node], before.offsetBy(dx: 25, dy: -8))
        }
        XCTAssertEqual(layout.frames[.card(a)], moved.frames[.card(a)])
        XCTAssertNotEqual(try XCTUnwrap(layout.relations.first).points, try XCTUnwrap(moved.relations.first).points)
        edits.groups[group] = .init(expanded: false)
        let folded = ChapterMapLayout(map: sample.map(edits))
        XCTAssertNotNil(folded.frames[.group(group)])
        XCTAssertNil(folded.frames[.card(b)])
        XCTAssertNil(folded.frames[.card(initial.cards[2].id)])
        XCTAssertTrue(folded.relations.isEmpty)
        checkGeometry(folded)
        edits.groups[group]?.expanded = true
        let reopened = ChapterMapLayout(map: sample.map(edits))
        XCTAssertEqual(reopened.frames, moved.frames)
        XCTAssertEqual(reopened.relations.first?.points, moved.relations.first?.points)
    }

    private struct Sample {
        let book: Book
        let archive: OrganizationArchive
        let materials: ChapterMaterials
        let cards: ChapterCards

        func map(_ edits: ChapterMapEdits = .init(), collapse: Int? = nil) -> ChapterMap {
            var copy = archive
            if let collapse {
                copy.adjust(.init(expanded: false), section: materials.sections[collapse], in: materials)
            }
            let review = OrganizationReview(book: book, archive: copy, pages: materials.pages)
            return ChapterMap(review: review, sections: materials.sections, cards: cards,
                              edits: edits, supplements: false, current: true)
        }
    }

    private func chapter(_ counts: [Int], depths: [Int] = []) throws -> Sample {
        func word(_ n: Int) -> String { String(format: "w%03d", n) }
        let book = try makeBook(lines: counts.enumerated().map { i, count in
            "2.\(i + 1) Topic \(i + 1)\n" + (0..<max(1, count)).map(word).joined(separator: " ")
        })
        var cards = ChapterCards()
        for (page, count) in counts.enumerated() {
            for n in 0..<count {
                _ = try cards.upsert(text(word(n), in: book, page: page), action: .mark(.green))
            }
        }
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let raw = ChapterMaterials.make(outline: outline, cards: cards)
        XCTAssertEqual(raw.sections.count, counts.count)
        let sections = raw.sections.enumerated().map { index, section in
            let s = section.source
            return ChapterMaterials.Section(source: .init(title: s.title, pages: s.pages, startOffset: s.startOffset,
                endOffset: s.endOffset, heading: s.heading, depth: depths.isEmpty ? 1 : depths[index],
                needsReview: false), cards: section.cards)
        }
        let materials = ChapterMaterials(bookID: book.id, chapter: raw.chapter, pages: raw.pages,
                                         chapterVerified: true, sections: sections)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        _ = archive.begin(materials, version: "layout", for: book, automatic: false, send: false)
        return Sample(book: book, archive: archive, materials: materials, cards: cards)
    }

    private func checkGeometry(_ layout: ChapterMapLayout) {
        let frames = [layout.topic] + Array(layout.frames.values) + layout.relations.map(\.label)
        XCTAssertTrue(frames.allSatisfy { !$0.isEmpty && layout.bounds.contains($0) })
        for (i, frame) in frames.enumerated() {
            XCTAssertFalse(frames.dropFirst(i + 1).contains(where: frame.intersects), "重叠 \(frame)")
        }
        XCTAssertEqual(Set(layout.branches.map(\.to)), Set(layout.frames.keys))
        for line in layout.branches {
            let owner = line.from.map { layout.containers[$0] } ?? layout.bounds
            let child = layout.containers[line.to] ?? layout.frames[line.to]
            XCTAssertTrue(child.map { owner?.contains($0) == true } == true)
            XCTAssertTrue(line.points.allSatisfy(layout.bounds.contains))
        }
    }

    private func checkFit(_ view: ChapterMapViewport, _ bounds: CGRect, _ size: CGSize) {
        let a = view.screenPoint(bounds.origin)
        let b = view.screenPoint(CGPoint(x: bounds.maxX, y: bounds.maxY))
        XCTAssertGreaterThan(view.scale, 0)
        XCTAssertGreaterThan(b.x, a.x)
        XCTAssertGreaterThan(b.y, a.y)
        XCTAssertGreaterThanOrEqual(min(a.x, a.y), -0.001)
        XCTAssertLessThanOrEqual(b.x, size.width + 0.001)
        XCTAssertLessThanOrEqual(b.y, size.height + 0.001)
    }
}

extension ChapterMapLayoutTests {
    func testEmptyParentsCarryDisplayedDescendantsAndHideEntireBranches() throws {
        let sample = try chapter([0, 0, 1, 1], depths: [1, 3, 6, 1])
        let map = sample.map()
        let outer = ChapterMap.Node.section(map.sections[0].key)
        let middle = ChapterMap.Node.section(map.sections[1].key)
        let inner = ChapterMap.Node.section(map.sections[2].key)
        let group = map.sections[2].defaultGroup
        let a = map.cards[0].id, b = map.cards[1].id
        var edits = ChapterMapEdits(assignments: [b: group], relations: [.manual(.support, from: a, to: b)])
        let initial = ChapterMapLayout(map: sample.map(edits))
        checkGeometry(initial)
        XCTAssertEqual(initial.branches.first { $0.to == middle }?.from, outer)
        XCTAssertEqual(initial.branches.first { $0.to == inner }?.from, middle)
        XCTAssertEqual(initial.branches.first { $0.to == .card(b) }?.from, .group(group))
        XCTAssertEqual(initial.relations.count, 1)
        edits.offsets = [outer: CGSize(width: -8000, height: 7000), middle: CGSize(width: 30, height: 20),
                         .group(group): CGSize(width: 0, height: 5), .card(b): CGSize(width: -15, height: 10)]
        let moved = ChapterMapLayout(map: sample.map(edits))
        let old = try XCTUnwrap(initial.frames[.card(b)])
        XCTAssertEqual(moved.frames[.card(b)], old.offsetBy(dx: -7985, dy: 7035))
        let descendant = try XCTUnwrap(moved.frames[.card(b)])
        XCTAssertTrue(try XCTUnwrap(moved.containers[outer]).contains(descendant))
        XCTAssertTrue(moved.bounds.contains(descendant))
        let folded = ChapterMapLayout(map: sample.map(edits, collapse: 0))
        XCTAssertEqual(Set(folded.frames.keys), [outer, .section(map.sections[3].key)])
        XCTAssertTrue(folded.relations.isEmpty)
        checkGeometry(folded)
    }

    func testParallelRelationsHaveDistinctLabelsAndReachTheCorrectCardEdges() throws {
        let sample = try chapter([1, 1])
        let map = sample.map()
        let a = map.cards[0].id, b = map.cards[1].id
        let edits = ChapterMapEdits(relations: [.manual(.contrast, from: a, to: b), .manual(.support, from: b, to: a),
                                                 .manual(.example, from: a, to: b), .manual(.prerequisite, from: a, to: b)])
        let layout = ChapterMapLayout(map: sample.map(edits))
        checkGeometry(layout)
        try checkBranchClearance(layout)
        XCTAssertEqual(Set(layout.relations.map(\.name)), ["对比", "支持", "举例", "前提"])
        for link in layout.relations {
            XCTAssertEqual(link.from, link.kind == .support ? b : a)
            XCTAssertEqual(link.to, link.kind == .support ? a : b)
            XCTAssertEqual(link.directed, link.kind != .contrast)
            XCTAssertEqual(link.origin, .manual)
            XCTAssertTrue(link.points.contains(where: link.label.contains))
            XCTAssertTrue(link.points.allSatisfy(layout.bounds.contains))
            for (id, point) in [(link.from, link.points.first), (link.to, link.points.last)] {
                let box = try XCTUnwrap(layout.frames[.card(id)])
                let p = try XCTUnwrap(point)
                XCTAssertTrue(box.insetBy(dx: -0.1, dy: -0.1).contains(p))
                XCTAssertFalse(box.insetBy(dx: 0.1, dy: 0.1).contains(p))
            }
        }
    }

    func testEmptyAndLargeChaptersFitAndLastCardRemainsReachable() throws {
        let empty = try chapter(Array(repeating: 0, count: 8)).map()
        let outline = ChapterMapLayout(map: empty)
        XCTAssertEqual(outline.frames.count, 8)
        checkGeometry(outline)
        let map = try chapter(Array(repeating: 20, count: 8)).map()
        let layout = ChapterMapLayout(map: map)
        XCTAssertEqual(layout.frames.count, 8 + 8 + 160)
        checkGeometry(layout)
        let size = CGSize(width: 320, height: 560)
        var view = ChapterMapViewport(bounds: layout.bounds, size: size)
        checkFit(view, layout.bounds, size)
        let last = try XCTUnwrap(layout.frames[.card(XCTUnwrap(map.cards.last).id)])
        view.focus(on: CGPoint(x: last.midX, y: last.midY))
        XCTAssertEqual(view.scale, 1)
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(view.screenPoint(last.origin)))
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(view.screenPoint(CGPoint(x: last.maxX, y: last.maxY))))
        view.fit()
        checkFit(view, layout.bounds, size)
    }

    func testZoomPreservesTouchPanStopsAndResizePreservesCentre() {
        let bounds = CGRect(x: -400, y: 70, width: 1200, height: 800)
        var view = ChapterMapViewport(bounds: bounds, size: CGSize(width: 600, height: 400))
        let touch = CGPoint(x: 210, y: 160)
        let anchor = view.canvasPoint(touch)
        view.zoom(to: 2, at: touch)
        XCTAssertEqual(view.screenPoint(anchor), touch)
        view.pan(by: CGSize(width: 16, height: 26))
        XCTAssertEqual(view.screenPoint(anchor), CGPoint(x: 226, y: 186))
        let centre = view.canvasPoint(CGPoint(x: 300, y: 200))
        view.update(bounds: bounds.insetBy(dx: -50, dy: -50), size: CGSize(width: 320, height: 360))
        XCTAssertEqual(view.scale, 2)
        XCTAssertEqual(view.screenPoint(centre), CGPoint(x: 160, y: 180))
        view.pan(by: CGSize(width: 1e9, height: 1e9))
        let edge = view.screenPoint(CGPoint(x: -450, y: 20))
        XCTAssertEqual(edge, .zero)
        view.pan(by: CGSize(width: -1e9, height: -1e9))
        XCTAssertEqual(view.screenPoint(CGPoint(x: 850, y: 920)), CGPoint(x: 320, y: 360))
    }

    func testDegenerateAndNonFiniteGesturesNeverPoisonCoordinates() {
        for bounds: CGRect in [.zero, .null, .infinite, CGRect(x: -1e6, y: 40, width: 2e6, height: 800)] {
            var view = ChapterMapViewport(bounds: bounds, size: .zero)
            for factor: CGFloat in [0, -.infinity, .nan, .greatestFiniteMagnitude] {
                view.zoom(to: factor, at: .init(x: factor, y: -factor))
                view.pan(by: .init(width: factor, height: -factor))
                let p = view.canvasPoint(.init(x: factor, y: -factor))
                let s = view.screenPoint(p)
                let d = view.canvasDelta(.init(width: factor, height: -factor))
                XCTAssertTrue(view.scale > 0 && [view.scale, p.x, p.y, s.x, s.y, d.width, d.height].allSatisfy(\.isFinite))
            }
            let size = CGSize(width: 120, height: 300)
            let valid = CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)
            view.update(bounds: valid, size: size)
            view.fit()
            checkFit(view, valid, size)
        }
    }
}

extension ChapterMapLayoutTests {
    func testSiblingSubsectionsShareARowInsideSingleTopLevelBranch() throws {
        let map = try chapter([0, 1, 1], depths: [1, 2, 2]).map()
        let layout = ChapterMapLayout(map: map)
        let first = try XCTUnwrap(layout.frames[.section(map.sections[1].key)])
        let second = try XCTUnwrap(layout.frames[.section(map.sections[2].key)])
        XCTAssertEqual(first.minY, second.minY)
        XCTAssertLessThan(first.maxX, second.minX)
        checkGeometry(layout)
    }

    func testDeepBranchDoesNotMultiplyEmptySiblingWidths() throws {
        // 各层仅最后一个小节有后代。若用同层最宽分支撑开所有列，画布宽度会逐级翻倍。
        let depths = [1] + (2...7).flatMap { Array(repeating: $0, count: 6) }
        let map = try chapter(Array(repeating: 0, count: depths.count - 1) + [1], depths: depths).map()
        let layout = ChapterMapLayout(map: map)
        XCTAssertEqual(layout.frames.count, depths.count + 2)
        checkGeometry(layout)
        let leaf = try XCTUnwrap(layout.containers[.section(XCTUnwrap(map.sections.last).key)])
        XCTAssertLessThan(layout.bounds.width, leaf.width * CGFloat(depths.count))
    }
}

extension ChapterMapLayoutTests {
    func testCrossSectionRoutesAvoidOtherNodesAndLabels() throws {
        for count in [6, 20] {
            let sample = try chapter(Array(repeating: count, count: 8))
            let cards = sample.map().cards
            var edits = ChapterMapEdits()
            for index in 0..<8 {
                let a = cards[index * count + 1]
                let b = cards[((index + 5) % 8 + 1) * count - 2]
                edits.relations.append(.manual(.contrast, from: a.id, to: b.id))
            }
            let layout = ChapterMapLayout(map: sample.map(edits))
            XCTAssertEqual(layout.relations.count, 8)
            checkRoutes(layout)
            try checkBranchClearance(layout)
        }
    }

    func testShorterRelationLabelDoesNotHideLongerLink() throws {
        let sample = try chapter([0, 1, 0, 0, 2, 1, 0, 0])
        let cards = sample.map().cards
        let edits = ChapterMapEdits(relations: [.manual(.support, from: cards[0].id, to: cards[2].id),
                                                 .manual(.contrast, from: cards[1].id, to: cards[3].id)])
        let layout = ChapterMapLayout(map: sample.map(edits))
        XCTAssertEqual(layout.relations.count, 2)
        checkRoutes(layout)
    }

    private func checkRoutes(_ layout: ChapterMapLayout) {
        for link in layout.relations {
            let path = CGMutablePath()
            path.addLines(between: link.points)
            let stroke = path.copy(strokingWithWidth: 1, lineCap: .butt, lineJoin: .round, miterLimit: 1)
            func crosses(_ rect: CGRect) -> Bool {
                stroke.intersects(CGPath(rect: rect, transform: nil))
            }
            XCTAssertFalse(layout.frames.contains { node, frame in
                node != .card(link.from) && node != .card(link.to) && crosses(frame)
            }, "关系穿过无关节点")
            XCTAssertFalse(layout.relations.contains { $0.id != link.id && crosses($0.label) }, "关系被其他标签遮挡")
            XCTAssertTrue(link.points.allSatisfy(layout.bounds.contains))
        }
    }
}

extension ChapterMapLayoutTests {
    func testDragPreviewAddsCanvasDeltaOnceAndMatchesSavedPosition() throws {
        let sample = try chapter([1, 2])
        let cards = sample.map().cards
        let node = ChapterMap.Node.group(cards[1].groupID)
        var edits = ChapterMapEdits(offsets: [node: CGSize(width: -5, height: 17)],
                                   relations: [.manual(.example, from: cards[0].id, to: cards[1].id)])
        let map = sample.map(edits)
        let start = ChapterMapLayout(map: map)
        let first = ChapterMapLayout(map: map, dragging: node, by: CGSize(width: 10, height: 10))
        let last = ChapterMapLayout(map: map, dragging: node, by: CGSize(width: 25, height: -8))
        let child = try XCTUnwrap(start.frames[.card(cards[1].id)])
        XCTAssertEqual(first.frames[.card(cards[1].id)], child.offsetBy(dx: 10, dy: 10))
        XCTAssertEqual(last.frames[.card(cards[1].id)], child.offsetBy(dx: 25, dy: -8))
        XCTAssertEqual(last.relations.first?.to, cards[1].id)
        XCTAssertNotEqual(last.relations.first?.points, first.relations.first?.points)
        edits.offsets[node] = CGSize(width: 20, height: 9)
        let saved = ChapterMapLayout(map: sample.map(edits))
        XCTAssertEqual(last.frames, saved.frames)
        XCTAssertEqual(last.containers, saved.containers)
        XCTAssertEqual(start.frames, ChapterMapLayout(map: map).frames)
    }
}

extension ChapterMapLayoutTests {
    func testMovedCardBranchBypassesUnrelatedCard() throws {
        let sample = try chapter([3])
        let map = sample.map()
        let moved = ChapterMap.Node.card(map.cards[2].id)
        let edits = ChapterMapEdits(offsets: [moved: CGSize(width: 80, height: 0)])
        let layout = ChapterMapLayout(map: sample.map(edits))
        let first = try XCTUnwrap(layout.frames[.card(map.cards[0].id)])
        let third = try XCTUnwrap(layout.frames[moved])
        XCTAssertFalse(first.intersects(third))
        let branch = try XCTUnwrap(layout.branches.first { $0.to == moved })
        XCTAssertEqual(branch.from, .group(map.cards[2].groupID))
        try checkBranchClearance(layout)
    }

    func testRelationLabelKeepsLowerSectionsConnectedToTopic() throws {
        let sample = try chapter([1, 1, 1, 1])
        let cards = sample.map().cards
        let edits = ChapterMapEdits(relations: [.manual(.support, from: cards[0].id, to: cards[1].id)])
        let layout = ChapterMapLayout(map: sample.map(edits))
        let label = try XCTUnwrap(layout.relations.first?.label)
        let a = try XCTUnwrap(layout.frames[.card(cards[0].id)])
        let b = try XCTUnwrap(layout.frames[.card(cards[1].id)])
        XCTAssertTrue(a.union(b).contains(label))
        XCTAssertEqual(layout.branches.filter { $0.from == nil }.count, 4)
        try checkBranchClearance(layout)
    }

    private func checkBranchClearance(_ layout: ChapterMapLayout) throws {
        for branch in layout.branches {
            let source = try branch.from.map { try XCTUnwrap(layout.frames[$0]) } ?? layout.topic
            let target = try XCTUnwrap(layout.frames[branch.to])
            let route = CGMutablePath()
            route.addLines(between: branch.points)
            for path in [route as CGPath, branch.stroke] {
                let moves = path.moves
                let start = try XCTUnwrap(moves.first)
                XCTAssertEqual(moves.count, 1)
                for (box, edge) in [(source, start), (target, path.currentPoint)] {
                    XCTAssertTrue(box.insetBy(dx: -0.1, dy: -0.1).contains(edge))
                    XCTAssertFalse(box.insetBy(dx: 0.1, dy: 0.1).contains(edge))
                }
                let stroke = path.copy(strokingWithWidth: 2, lineCap: .butt, lineJoin: .round, miterLimit: 1)
                func crosses(_ rect: CGRect) -> Bool {
                    stroke.intersects(CGPath(rect: rect, transform: nil))
                }
                XCTAssertFalse(layout.frames.contains { node, frame in
                    node != branch.from && node != branch.to && crosses(frame)
                }, "分支穿过其他节点")
                if branch.from != nil { XCTAssertFalse(crosses(layout.topic)) }
                XCTAssertFalse(layout.relations.contains { crosses($0.label) }, "标签盖住分支")
                XCTAssertTrue(layout.bounds.contains(path.boundingBoxOfPath))
            }
        }
    }

    func testFirstRowCurvesEnterBothHeadersFromAboveAndLaterBranchesTurnInTheGutter() throws {
        let sample = try chapter([1, 1, 1, 1])
        for map in [sample.map(), sample.map(collapse: 3)] {
            let layout = ChapterMapLayout(map: map)
            try checkBranchClearance(layout)
            let roots = layout.branches.filter { $0.from == nil }
            XCTAssertEqual(roots.count, 4)
            for branch in roots.prefix(2) {
                let header = try XCTUnwrap(layout.frames[branch.to])
                XCTAssertEqual(branch.stroke.moves, [CGPoint(x: layout.topic.midX, y: layout.topic.maxY)])
                XCTAssertEqual(branch.stroke.currentPoint, CGPoint(x: header.midX, y: header.minY))
                XCTAssertTrue(branch.stroke.hasCurve(cubicOnly: true))
            }
            for branch in roots.dropFirst(2) {
                XCTAssertTrue(branch.stroke.hasCurve())
            }
        }
    }

    func testSingleColumnHasRoundedTurnsToSubsectionsGroupsAndLeaves() throws {
        let layout = ChapterMapLayout(map: try chapter([0, 2, 1], depths: [1, 2, 2]).map())
        try checkBranchClearance(layout)
        XCTAssertEqual(layout.branches.filter { $0.from == nil }.count, 1)
        let children = layout.branches.filter { $0.from != nil }
        XCTAssertEqual(children.count, 7)
        for branch in children {
            XCTAssertTrue(branch.stroke.hasCurve())
        }
    }

    func testDraggedCardLeavesOnlyEnoughRoomForTheOriginalCorner() throws {
        let sample = try chapter([0, 0, 1])
        let map = sample.map()
        let lower = ChapterMap.Node.section(map.sections[2].key)
        let card = ChapterMap.Node.card(map.cards[0].id)
        var edits = ChapterMapEdits(offsets: [lower: CGSize(width: -420, height: 320)])
        let start = sample.map(edits)
        let layout = ChapterMapLayout(map: start)
        let header = try XCTUnwrap(layout.frames[lower])
        let frame = try XCTUnwrap(layout.frames[card])
        // 卡片右下角距竖干和横线各 1.5 点，折线能过，向内收圆会切到卡角。
        let delta = CGSize(width: layout.topic.midX - 1.5 - frame.maxX, height: header.midY - 1.5 - frame.maxY)
        edits.offsets[card] = delta
        let preview = ChapterMapLayout(map: start, dragging: card, by: delta)
        let saved = ChapterMapLayout(map: sample.map(edits))
        for (name, state) in [("拖动预览", preview), ("保存布局", saved)] {
            let branch = try XCTUnwrap(state.branches.first { $0.to == lower })
            let obstacle = try XCTUnwrap(state.frames[card])
            let ink = branch.stroke.copy(strokingWithWidth: 2, lineCap: .butt, lineJoin: .round, miterLimit: 1)
            XCTAssertFalse(ink.intersects(CGPath(rect: obstacle, transform: nil)), name)
        }
    }

    func testDropReroutesWhenACardBlocksBothHeaderCurveAndOriginalElbow() throws {
        let sample = try chapter(Array(repeating: 1, count: 8))
        let map = sample.map()
        let first = ChapterMap.Node.section(map.sections[0].key)
        let card = ChapterMap.Node.card(map.cards[1].id)
        var edits = ChapterMapEdits(offsets: [first: .init(width: -40, height: 240)])
        let start = sample.map(edits)
        let initial = ChapterMapLayout(map: start)
        let frame = try XCTUnwrap(initial.frames[card])
        let delta = CGSize(width: -90 - frame.midX, height: 225 - frame.midY)
        let preview = ChapterMapLayout(map: start, dragging: card, by: delta)
        let obstacle = try XCTUnwrap(preview.frames[card])
        let original = try XCTUnwrap(initial.branches.first { $0.to == first })
        let elbow = CGMutablePath()
        elbow.addLines(between: original.points)
        for path in [original.stroke, elbow] {
            let ink = path.copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
            XCTAssertTrue(ink.intersects(CGPath(rect: obstacle, transform: nil)))
        }
        edits.offsets[card] = delta
        let dropped = ChapterMapLayout(map: sample.map(edits))
        XCTAssertEqual(dropped.frames[card], obstacle)
        try checkBranchClearance(dropped)
    }

    func testDraggedHeaderUsesPreviewGeometryAndAvoidsATagAcrossItsNewCurve() throws {
        let sample = try chapter([1, 1])
        let map = sample.map()
        let first = ChapterMap.Node.section(map.sections[0].key)
        let delta = CGSize(width: -40, height: 240)
        let preview = ChapterMapLayout(map: map, dragging: first, by: delta)
        let moved = ChapterMapLayout(map: sample.map(.init(offsets: [first: delta])))
        let header = try XCTUnwrap(moved.frames[first])
        for layout in [preview, moved] {
            let branch = try XCTUnwrap(layout.branches.first { $0.to == first })
            XCTAssertEqual(branch.stroke.currentPoint, CGPoint(x: header.midX, y: header.minY))
            XCTAssertTrue(branch.stroke.hasCurve(cubicOnly: true))
            try checkBranchClearance(layout)
        }

        // 将两张卡移到章题和首节之间，关系标签恰好挡在原来的曲线上。
        let a = map.cards[0].id, b = map.cards[1].id
        var edits = ChapterMapEdits(offsets: [first: delta], relations: [.manual(.support, from: a, to: b)])
        for (id, x) in [(a, -820.0), (b, 560.0)] {
            let card = try XCTUnwrap(moved.frames[.card(id)])
            edits.offsets[.card(id)] = CGSize(width: x - card.midX, height: 230 - card.midY)
        }
        let blocked = ChapterMapLayout(map: sample.map(edits))
        let label = try XCTUnwrap(blocked.relations.first?.label)
        let original = try XCTUnwrap(moved.branches.first { $0.to == first }?.stroke)
        let ink = original.copy(strokingWithWidth: 2, lineCap: .butt, lineJoin: .round, miterLimit: 1)
        XCTAssertTrue(ink.intersects(CGPath(rect: label, transform: nil)))
        try checkBranchClearance(blocked)

        // 同一通道也可能被手动拖来的单张卡占据。
        let card = try XCTUnwrap(moved.frames[.card(b)])
        let shift = CGSize(width: -170 - card.midX, height: 230 - card.midY)
        let obstructed = ChapterMapLayout(map: sample.map(.init(offsets: [first: delta, .card(b): shift])))
        let obstacle = try XCTUnwrap(obstructed.frames[.card(b)])
        XCTAssertTrue(ink.intersects(CGPath(rect: obstacle, transform: nil)))
        try checkBranchClearance(obstructed)
    }
}

private extension CGPath {
    var moves: [CGPoint] {
        var result: [CGPoint] = []
        applyWithBlock { element in
            if element.pointee.type == .moveToPoint { result.append(element.pointee.points[0]) }
        }
        return result
    }

    func hasCurve(cubicOnly: Bool = false) -> Bool {
        var result = false
        applyWithBlock { element in
            let type = element.pointee.type
            if type == .addCurveToPoint || (!cubicOnly && type == .addQuadCurveToPoint) { result = true }
        }
        return result
    }
}
