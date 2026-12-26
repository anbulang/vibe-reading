import Foundation

/// 以障碍物边缘留白和中心线为坐标轴，不因两张卡相距很远而增加网格密度。
/// 同一幅图共用网格。每条路径从标签外沿向四周探索，在卡片边缘结束。
struct ChapterMapRouting {
    private let xs, ys: [CGFloat]
    private let xIndex, yIndex: [CGFloat: Int]
    private let walls: [Int]
    private static let margin: CGFloat = 4

    init?(obstacles: [CGRect], relationCount: Int) {
        guard relationCount > 0 else { return nil }
        let boxes = obstacles.map { $0.insetBy(dx: -Self.margin, dy: -Self.margin) }
        let x = Set(boxes.flatMap { [$0.minX, $0.midX, $0.maxX] }).sorted()
        let y = Set(boxes.flatMap { [$0.minY, $0.midY, $0.maxY] }).sorted()
        // 手动打散后独立横纵坐标可能很多。限制单图空间和全部搜索的最坏开销。
        let cells = x.count * y.count
        guard cells <= 240_000, cells <= 3_200_000 / relationCount else { return nil }
        xs = x
        ys = y
        let columns = Dictionary(uniqueKeysWithValues: zip(x, x.indices))
        let rows = Dictionary(uniqueKeysWithValues: zip(y, y.indices))
        xIndex = columns
        yIndex = rows
        var walls = Array(repeating: 0, count: cells)
        for box in boxes {
            guard let x0 = columns[box.minX], let x1 = columns[box.maxX],
                  let y0 = rows[box.minY], let y1 = rows[box.maxY] else { return nil }
            for j in (y0 + 1)..<y1 {
                for i in (x0 + 1)..<x1 { walls[j * x.count + i] = -1 }
            }
        }
        self.walls = walls
    }

    private func ports(_ frame: CGRect) -> [Int] {
        let box = frame.insetBy(dx: -Self.margin, dy: -Self.margin)
        guard let left = xIndex[box.minX], let right = xIndex[box.maxX], let x = xIndex[box.midX],
              let top = yIndex[box.minY], let bottom = yIndex[box.maxY], let y = yIndex[box.midY] else { return [] }
        return [y * xs.count + left, y * xs.count + right, top * xs.count + x, bottom * xs.count + x]
    }

    /// 返回卡边到标签外沿的折点。手动重叠封住出口时交由上层直接连线。
    func end(from card: CGRect, toward label: CGRect) -> [CGPoint]? {
        let width = xs.count
        var previous = walls
        var queue = ports(label).filter { walls[$0] == 0 }
        for i in queue { previous[i] = i + 1 }
        let targets = ports(card).filter { walls[$0] == 0 }
        var head = 0
        while head < queue.count {
            let i = queue[head]
            head += 1
            if targets.contains(i) {
                return path(to: card, from: i, previous: previous)
            }
            func enqueue(_ next: Int) {
                guard previous[next] == 0 else { return }
                previous[next] = i + 1
                queue.append(next)
            }
            if i % width > 0 { enqueue(i - 1) }
            if i % width < width - 1 { enqueue(i + 1) }
            if i >= width { enqueue(i - width) }
            if i + width < walls.count { enqueue(i + width) }
        }
        return nil
    }

    private func path(to card: CGRect, from end: Int, previous: [Int]) -> [CGPoint] {
        let width = xs.count
        let x = xs[end % width], y = ys[end / width]
        var result = [CGPoint(x: min(card.maxX, max(card.minX, x)), y: min(card.maxY, max(card.minY, y)))]
        var i = end
        var direction = 0
        while true {
            let next = previous[i] - 1
            if next == i || next - i != direction {
                result.append(CGPoint(x: xs[i % width], y: ys[i / width]))
            }
            if next == i { return result }
            direction = next - i
            i = next
        }
    }
}
