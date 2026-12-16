import UIKit

@MainActor
final class PencilInteractionController: NSObject, UIPencilInteractionDelegate {
    private weak var reader: ReaderController?
    private let tip = UIView()
    private lazy var doubleTap = UIPencilInteraction(delegate: self)
    private lazy var hover = UIHoverGestureRecognizer(target: self, action: #selector(preview(_:)))

    func attach(to controller: ReaderController) {
        guard reader !== controller else { return }
        detach()
        reader = controller
        controller.view.addInteraction(doubleTap)
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        controller.pdf.addGestureRecognizer(hover)
        tip.isUserInteractionEnabled = false
        tip.isHidden = true
        tip.layer.borderWidth = 1.25
        controller.view.addSubview(tip)
    }

    func detach() {
        doubleTap.view?.removeInteraction(doubleTap)
        hover.view?.removeGestureRecognizer(hover)
        tip.removeFromSuperview()
        reader = nil
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard let reader, reader.view.window?.windowScene?.activationState == .foregroundActive,
              !reader.session.busy, !reader.session.readOnly, reader.presentedViewController == nil else { return }
        reader.session.tools.doubleTap(UIPencilInteraction.preferredTapAction)
        reader.refreshTools()
    }

    @objc private func preview(_ recognizer: UIHoverGestureRecognizer) {
        tip.isHidden = true
        guard let reader, UIPencilInteraction.prefersHoverToolPreview,
              recognizer.state == .began || recognizer.state == .changed,
              reader.session.tools.mode == .write, reader.session.tools.activity == .idle,
              reader.pdf.page(for: recognizer.location(in: reader.pdf), nearest: false) != nil else { return }
        let tool = reader.session.tools
        let diameter: CGFloat = tool.current == .eraser ? 18 : 7
        tip.bounds.size = CGSize(width: diameter,height: diameter)
        tip.layer.cornerRadius = diameter / 2
        tip.center = recognizer.location(in: reader.view)
        tip.layer.borderColor = tool.current == .eraser ? UIColor.systemGray.cgColor : tool.color.uiColor.cgColor
        tip.isHidden = false
    }
}
