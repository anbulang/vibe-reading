import UIKit

/// 系统回收后台时间和正常收尾可能先后发生，每次申请只归还一次。
@MainActor
final class OutputBackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [self] in end() }
    }

    func end() {
        guard id != .invalid else { return }
        let current = id
        id = .invalid
        UIApplication.shared.endBackgroundTask(current)
    }
}
