import SwiftUI
import UIKit

struct ChapterMapCanvas: View {
    let scene: ChapterMapScene
    let review: ChapterMapReview
    @Binding var input: ChapterMapInteraction
    var guide: OutputGuide?
    var selected: UUID?
    let perform: (ChapterMapIntent) -> Void

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ChapterMapNodes(scene: scene, review: review, layout: input.preview ?? scene.layout, viewport: input.viewport,
                                dragging: input.preview != nil, guide: guide, selected: selected, perform: perform)
                    .background(Color(uiColor: .systemGroupedBackground))
                    .overlay {
                        MapTouchSurface { event in
                            switch event {
                            case .begin(let point): input.begin(at: point, in: scene)
                            case .move(let point): input.move(to: point, in: scene)
                            case .pinch(let center, let distance): input.pinch(center: center, distance: distance)
                            case .cancel: input.cancel()
                            case .end:
                                if let intent = input.end(in: scene) { perform(intent) }
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("map.canvas")
                    .onChange(of: proxy.size, initial: true) {
                        input.update(bounds: scene.layout.bounds, size: proxy.size)
                    }
            }
            Divider()
            HStack(spacing: 2) {
                control("缩小", "minus", id: "map.zoomOut") { input.zoom(by: 0.8) }
                Text(input.viewport.scale, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 15, weight: .medium)).monospacedDigit()
                    .frame(minWidth: 52)
                control("放大", "plus", id: "map.zoomIn") { input.zoom(by: 1.25) }
                Spacer(minLength: 2)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Button("适应画布", systemImage: "arrow.up.left.and.arrow.down.right") { input.fit() }
                            .frame(minHeight: 44).accessibilityIdentifier("map.fit")
                        Button("读卡 100%", systemImage: "rectangle.center.inset.filled") { input.readable(in: scene) }
                            .frame(minHeight: 44).accessibilityIdentifier("map.readable")
                    }.fixedSize()
                    HStack(spacing: 2) {
                        control("适应画布", "arrow.up.left.and.arrow.down.right", id: "map.fit") { input.fit() }
                        Button("读卡") { input.readable(in: scene) }
                            .font(.system(size: 15, weight: .semibold))
                            .frame(minWidth: 48, minHeight: 44)
                            .accessibilityLabel("回到 100% 读卡").accessibilityIdentifier("map.readable")
                    }
                }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 8)
        }
        .onDisappear { input.cancel() }
    }

    private func control(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17)).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(title).accessibilityIdentifier(id)
    }
}

/// 同一触摸序列只能产生一次结束。系统取消与第二指加入会中断节点拖动。
private struct MapTouchSurface: UIViewRepresentable {
    enum Event {
        case begin(CGPoint), move(CGPoint), pinch(CGPoint, CGFloat), end, cancel
    }

    let handle: (Event) -> Void

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isMultipleTouchEnabled = true
        return surface
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.handle = handle
        view.isUserInteractionEnabled = context.environment.isEnabled
    }

    final class Surface: UIView {
        var handle: ((Event) -> Void)?
        private var active: Set<UITouch> = []

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.formUnion(touches)
            if active.count == 1, let point = active.first?.location(in: self) { handle?(.begin(point)) }
            else { changed() }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { changed() }

        private func changed() {
            guard let first = active.first else { return }
            let a = first.location(in: self)
            if active.count == 1 { handle?(.move(a)) }
            else if active.count == 2, let other = active.first(where: { $0 !== first }) {
                let b = other.location(in: self)
                handle?(.pinch(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), hypot(a.x - b.x, a.y - b.y)))
            } else {
                handle?(.cancel)
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard !active.isEmpty else { return }
            if active.count == 1 { changed() }
            active.subtract(touches)
            if active.isEmpty { handle?(.end) }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.removeAll()
            handle?(.cancel)
        }
    }
}
