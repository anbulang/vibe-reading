import UIKit

@MainActor
final class PencilInteractionController: NSObject, UIPencilInteractionDelegate {
    private weak var reader: ReaderController?
    private lazy var doubleTap = UIPencilInteraction(delegate: self)

    func attach(to controller: ReaderController) {
        guard reader !== controller else { return }
        detach()
        reader = controller
        controller.view.addInteraction(doubleTap)
    }

    func detach() {
        doubleTap.view?.removeInteraction(doubleTap)
        reader = nil
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard let reader, reader.view.window?.windowScene?.activationState == .foregroundActive,
              !reader.session.busy, !reader.session.readOnly, reader.presentedViewController == nil else { return }
        reader.session.tools.doubleTap(UIPencilInteraction.preferredTapAction)
        reader.refreshTools()
    }
}
