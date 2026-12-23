import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

struct HostWindowControl {
    var watch: (@escaping (Bool, Bool) -> Void) -> Void = { changed in
        HostApplication.presence = changed
        loom_host_presence { HostApplication.presence?($0, $1) }
    }
    var activate: () -> Void = loom_host_activate
    var hide: () -> Void = loom_host_hide
    var requestAttention: () -> Void = loom_host_attention
    var quit: () -> Void = {
        loom_host_quit()
        HostMainQueue.wake()
    }
}

final class HostApplication: LinuxWindowWatchHost {
    fileprivate static var presence: ((Bool, Bool) -> Void)?

    private final class Window {}

    private let base: PlatformApplication
    private let status: StatusNotifierBus?
    private let appearance: PortalAppearance?
    private let control: HostWindowControl
    private let window = Window()
    private let watch = LinuxWindowWatch()
    private var loop: (() -> Void)?
    private weak var application: LinuxApplication?
    private var isFocused = false
    private var isShown = false
    private var isHiding = false
    private var attentionRequests = 0

    init(base: PlatformApplication, status: StatusNotifierBus?, appearance: PortalAppearance?, control: HostWindowControl = HostWindowControl()) {
        self.base = base
        self.status = status
        self.appearance = appearance
        self.control = control
    }

    func run(_ application: LinuxApplication, _ loop: @escaping () -> Bool) -> Bool {
        var finished = false
        self.loop = { finished = loop() }
        application.run()
        self.loop = nil
        return finished
    }

    func run(_ application: LinuxApplication) {
        self.application = application
        control.watch { [weak self] in self?.follow(active: $0, visible: $1) }
        loop?()
        self.application = nil
        watch.close()
    }

    private func follow(active: Bool, visible: Bool) {
        let appeared = visible && !isShown
        if appeared || active && !isFocused { isHiding = false }
        let changed = isShown != visible
        (isFocused, isShown) = (active, visible)
        let hidden = isHiding && !visible
        watch.update(LinuxWindowWatch.Snapshot(focused: active, mapped: true, minimized: hidden, occluded: !visible))
        application?.update(active: active, hidden: hidden)
        if changed { application?.occlusionChanged() }
    }

    func activate(force: Bool) {
        if isShown { isHiding = false }
        control.activate()
    }
    func hide() {
        isHiding = true
        control.hide()
        follow(active: isFocused, visible: isShown)
    }
    func quit() { control.quit() }
    func requestAttention(critical: Bool) -> Int {
        control.requestAttention()
        attentionRequests += 1
        return attentionRequests
    }

    var windows: [AnyObject] { loop == nil ? [] : [window] }
    func windowWatch(for window: AnyObject) -> LinuxWindowWatch? { window === self.window ? watch : nil }

    func makeStatusItem() -> PlatformStatusItem? {
        status.map { LinuxStatusItem(bus: $0, id: "telegram", title: "Telegram") } ?? base.makeStatusItem()
    }

    var effectiveAppearance: PlatformAppearance { appearance?.effectiveAppearance ?? base.effectiveAppearance }
    var accentColor: PlatformDeviceRGBA? { appearance.map(\.platformAccentColor) ?? base.accentColor }
    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { appearance?.observeAppearance(handler) ?? base.observeAppearance(handler) }

    var badge: String? {
        get { base.dockBadgeLabel }
        set { base.dockBadgeLabel = newValue }
    }
    var icon: PlatformApplicationIcon? {
        get { base.icon }
        set { base.icon = newValue }
    }
    var isRightToLeft: Bool { base.isRightToLeft }
    var deviceModelName: String { base.deviceModelName }
    func dispatchModalEvent(for window: AnyObject) -> Bool { false }
    func sendAction(named name: String, from sender: AnyObject?) -> Bool { base.sendAction(named: name, from: sender) }
    func setActivationPolicy(_ policy: PlatformActivationPolicy) { base.setActivationPolicy(policy) }
    func windowHit(at point: CGPoint) -> PlatformWindowHit? { base.windowHit(at: point) }
    func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { base.competingWindow(excluding: window) }
    func relaunchAfterExit() throws { try base.relaunchAfterExit() }
    func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor { base.systemColor(color, appearance: appearance) }
}
