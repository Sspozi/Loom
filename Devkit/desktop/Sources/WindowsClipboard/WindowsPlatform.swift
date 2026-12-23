#if LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
#if os(Windows)
import IsolatedProcess
#endif
import PlatformServices
import PlatformWindows

public final class WindowsPlatform: PlatformServicing {
    #if os(Windows)
    private static var idle: WindowsIdleTime?
    #endif
    private let base: PlatformServicing
    public let notifications: PlatformNotifications
    public let pasteboard: PlatformPasteboard
    public let screens: PlatformScreens
    public let workspace: PlatformWorkspace
    public let filePanels: PlatformFilePanels
    public let mediaControls: PlatformMediaControls
    public let input: PlatformInput
    public let network: PlatformNetwork
    public let application: PlatformApplication
    public let sounds: PlatformSounds
    public let processUsage: PlatformProcessUsage
    public let accessibility: PlatformAccessibility
    public let secrets: PlatformSecrets
    public let cursor: PlatformCursor
    public var haptics: PlatformHaptics { base.haptics }
    public var sharing: PlatformSharing { base.sharing }
    public var glass: PlatformGlassFactory { base.glass }
    public var mapSnapshots: PlatformMapSnapshots { base.mapSnapshots }
    public let capturePermissions: PlatformCapturePermissions
    public let location: PlatformLocation
    public var userVerification: PlatformUserVerification { base.userVerification }
    public var fonts: PlatformFonts { base.fonts }
    public var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
    public var compositor: PlatformCompositor { base.compositor }
    public var geocoder: PlatformGeocoder { base.geocoder }
    public var biometricsAvailable: Bool { base.biometricsAvailable }
    public var passkeys: PlatformPasskeys { base.passkeys }

    init(_ owner: ClipboardOwner, notifications: PlatformNotifications? = nil, idle: (() -> TimeInterval)? = nil, tray: TrayOwner? = nil, appearance: WindowsAppearanceCenter? = nil, taskbar: Taskbar? = nil,
         secrets: PlatformSecrets? = nil) {
        base = Platform.current
        self.secrets = secrets ?? base.secrets
        self.notifications = notifications ?? base.notifications
        input = idle.map { [base] in HostInput(base: base.input, idle: $0) } ?? base.input
        let items = tray.map { StatusItems(owner: $0, title: ProcessInfo.processInfo.processName) }
        application = items == nil && appearance == nil && taskbar == nil ? base.application
            : WindowsHostApplication(base: base.application, makeStatusItem: items?.make, appearance: appearance, taskbar: taskbar)
        accessibility = appearance.map { WindowsAccessibility(appearance: $0, assistive: UnwatchedAssistiveTechnology()) } ?? base.accessibility
        pasteboard = WindowsPasteboard(Clipboard(owner))
        #if os(Windows)
        workspace = WindowsWorkspace(shell: HostShell(), events: WindowsSessionEvents(bus: HostSessionEvents(), deliver: Self.onMain),
                                     base: base.workspace, processShell: HostProcessShell(), deliver: Self.onMain)
        screens = WindowsScreens()
        filePanels = WindowsFilePanels(driver: HostFileDialogs(), deliver: Self.onMain)
        mediaControls = WindowsMediaControls(host: HostMediaControls())
        network = WindowsNetwork(source: HostNetwork())
        capturePermissions = WindowsCapturePermissions(host: HostCapture(), deliver: Self.onMain)
        location = WindowsLocation(host: HostLocation(), onMain: Self.onMain)
        processUsage = WindowsProcessUsage(times: HostProcessUsage.times, privateBytes: HostProcessUsage.privateBytes)
        let feedback = WindowsFeedback(cursorHost: HostSounds(), soundHost: HostSounds())
        sounds = feedback
        cursor = HostCursor(over: feedback)
        #else
        workspace = base.workspace
        screens = base.screens
        filePanels = base.filePanels
        mediaControls = base.mediaControls
        network = base.network
        capturePermissions = base.capturePermissions
        location = base.location
        sounds = base.sounds
        processUsage = base.processUsage
        cursor = HostCursor(over: base.cursor)
        #endif
    }

    #if os(Windows)
    private static var drained = false

    public static func drain() {
        drained = false
        DispatchQueue.main.async { drained = true }
        for _ in 0..<16 where !drained { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
        if !drained { loom_host_signal() }
    }

    static func onMain(_ work: @escaping () -> Void) {
        DispatchQueue.main.async(execute: work)
        loom_host_signal()
    }
    #endif

    public func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
    public func distanceString(meters: Double) -> String { base.distanceString(meters: meters) }
    public func isolatedService(_ helper: IsolatedHelper) -> IsolatedService { base.isolatedService(helper) }

    public static func copy(_ text: String) -> Bool {
        let board = Platform.current.pasteboard
        if let native = board as? WindowsPasteboard { return native.copyText(text) }
        return board.copy(text)
    }

    #if os(Windows)
    static func systemIdleTime() -> WindowsIdleTime {
        WindowsIdleTime(lastInput: { UInt32(exactly: loom_idle_last_input()) }, ticks: { loom_idle_ticks() })
    }

    static func secrets(app: String) -> PlatformSecrets? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.map {
            WindowsSecrets(folder: $0.appendingPathComponent(app).appendingPathComponent("Secrets"), protection: HostDataProtection())
        }
    }

    public static var describeUnread: (Int32) -> String = { "\($0) unread" }

    public static func install(app: String = "org.telegram.loom.desktop", name: String = "LoomDesktop") {
        ProcessIsolatedBackend.install()
        let idle = systemIdleTime()
        WindowsPlatform.idle = idle
        loom_input_observe { WindowsPlatform.idle?.inputReceived() }
        let notifications = HostToastBus.connect(app: app, name: name).map { WindowsNotificationCenter(bus: $0, deliver: onMain) }
        let platform = WindowsPlatform(NativeOwner(), notifications: notifications, idle: { idle.current }, tray: NativeTray.shared,
                                       appearance: WindowsAppearanceCenter(source: HostAppearance(), deliver: onMain),
                                       taskbar: .host(describeUnread: { describeUnread($0) }), secrets: secrets(app: app))
        Platform.install(platform)
        (platform.screens as? WindowsScreens)?.follow()
    }
    #endif
}
#endif
