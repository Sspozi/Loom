import Foundation

public protocol LoomTransactionHost {
    static func begin()
    static func commit()
    static func flush()
    static func disableActions() -> Bool
    static func setDisableActions(_ flag: Bool)
    static func setValue(_ value: Any?, forKey key: String)
    static func setCompletionBlock(_ block: (() -> Void)?)
}

public enum LoomLayerTransactions<Host: LoomTransactionHost> {
    @inlinable
    public static func begin(animated: Bool = true) {
        Host.begin()
        if !animated { Host.setDisableActions(true) }
    }

    @inlinable public static func commit() { Host.commit() }
    @inlinable public static func flush() { Host.flush() }
    @inlinable
    public static var actionsDisabled: Bool {
        get { Host.disableActions() }
        set { Host.setDisableActions(newValue) }
    }
    @inlinable public static func disableActions() { Host.setDisableActions(true) }
    @inlinable public static func joinRunLoopCommit() { Host.setValue(true, forKey: "loom.frame") }
    @inlinable public static func onCompletion(_ block: @escaping () -> Void) { Host.setCompletionBlock(block) }

    @inlinable
    public static func still(_ changes: () -> Void) {
        begin(animated: false)
        changes()
        commit()
    }

    package static func instantly(_ changes: () -> Void) {
        joinRunLoopCommit()
        still {
            Host.setValue(0, forKey: "animationDuration")
            changes()
        }
    }
}

public enum LoomImmediateTransaction: LoomTransactionHost {
    public static func begin() {}
    public static func commit() {}
    public static func flush() {}
    public static func disableActions() -> Bool { true }
    public static func setDisableActions(_ flag: Bool) {}
    public static func setValue(_ value: Any?, forKey key: String) {}
    public static func setCompletionBlock(_ block: (() -> Void)?) {
        if let block { DispatchQueue.main.async(execute: block) }
    }
}
