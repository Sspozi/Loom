import Foundation
import LoomCore

package protocol LoomScaledDocument: LoomRescaledDocument {
    var scaleController: LoomWindowScale? { get set }
}

public final class LoomWindowScale: NSObject {
    public static let shared = LoomWindowScale()
    public static let didChange = Notification.Name("LoomWindowScaleDidChange")
    public static let didLayout = Notification.Name("LoomWindowScaleDidLayout")

    let windows = LoomScaledWindows(instantly: LoomLayerTransaction.instantly) { step, window in
        NotificationCenter.default.post(name: step == .changed ? LoomWindowScale.didChange : LoomWindowScale.didLayout, object: window)
    }

    public var percent: Int { windows.percent }

    package override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(activated), name: Self.activation, object: nil)
        center.addObserver(self, selector: #selector(resized), name: Self.resizing, object: nil)
        for event in Self.screenChanges { center.addObserver(self, selector: #selector(changedScreen), name: event, object: nil) }
    }

    public func setPercent(_ value: Int) { windows.setPercent(value) }

    public func refresh() { windows.refresh() }

    package func attach(_ view: LoomScaledDocument, to window: LoomScaledWindow) {
        windows.attach(view, to: window) { view.scaleController = self }
    }

    @objc private func activated(_ notification: Notification) {
        if let window = notification.object as? LoomScaledWindow { windows.activated(window) }
    }

    @objc private func resized(_ notification: Notification) {
        if let window = notification.object as? LoomScaledWindow { windows.resized(window) }
    }

    @objc private func changedScreen(_ notification: Notification) {
        if let window = notification.object as? LoomScaledWindow { windows.changedScreen(window) }
    }
}
