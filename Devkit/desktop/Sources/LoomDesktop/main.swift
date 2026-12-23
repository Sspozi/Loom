import CLoomHost
import Foundation
import LoomCore
#if LOOM_PLATFORM_SERVICES && (os(Linux) || os(Windows))
import PlatformServices
#if os(Linux)
import LinuxPortal
#else
import WindowsClipboard
#endif
#endif

extension Desktop {
    static var home: Screen?
    #if LOOM_PLATFORM_SERVICES && (os(Linux) || os(Windows))
    static var displays: PlatformObservation?
    static var network: PlatformObservation?
    static var settings: [PlatformObservation] = []
    private static var appearance: PlatformObservation?

    static func followSystem() {
        let application = Platform.current.application
        SystemTheme.isDark = application.effectiveAppearance == .dark
        appearance = application.observeAppearance {
            SystemTheme.isDark = application.effectiveAppearance == .dark
            home?.followSystemTheme()
            if screen !== home { screen?.followSystemTheme() }
        }
        LoomStandardLibrary.reduceMotionSource = (
            current: { Platform.current.accessibility.reduceMotion },
            observe: { Platform.current.accessibility.observeDisplayOptions($0).cancel })
        SystemDisplay.follow(reduceTransparency: { Platform.current.accessibility.reduceTransparency },
                             observe: { Platform.current.accessibility.observeDisplayOptions($0).cancel })
    }
    #endif

    static func start(_ options: Options) throws -> Screen {
        guard let screenURL = options.screen else { throw Failure(Options.usage) }
        let base = screenURL.deletingLastPathComponent().deletingLastPathComponent()
        let screens = try DemoScreens.list(base)
        let made = try Screen(options, state: ["screens": DemoScreens.value(screens)])
        made.emitted = { name, args in
            guard name == "open", let index = args.first?.asInt, screens.indices.contains(index) else { return false }
            do {
                screen = try Screen(Options([screens[index].file.path]))
            } catch {
                Log.warn("\(error)")
                home?.show(["problem": .string("\(error)")])
            }
            loom_host_redraw()
            return true
        }
        home = made
        back = close
        return made
    }

    static func close() -> Bool {
        guard let home, screen !== home else { return false }
        screen = home
        loom_host_redraw()
        return true
    }
}

do {
    let options = try Options(Array(CommandLine.arguments.dropFirst()))
    Log.verbose = options.verbose
    #if os(macOS)
    ReducedMotion.install()
    if options.followsSystem { ReducedMotion.followTransparency() }
    #endif
    GlassSetting.requested = options.glass
    #if LOOM_PLATFORM_SERVICES && (os(Linux) || os(Windows))
    #if os(Linux)
    LinuxPlatform.install()
    #else
    WindowsPlatform.install()
    loom_host_attend { WindowsPlatform.drain() }
    #endif
    if options.followsSystem { Desktop.followSystem() }
    if options.verbose {
        func describe() -> String {
            Platform.current.screens.all.map { "\($0.displayID ?? 0) \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | ")
        }
        Log.warn("displays: " + describe())
        Desktop.displays = Platform.current.screens.observeParameters { Log.warn("displays changed: " + describe()) }
        #if os(Linux)
        let input = Platform.current.input
        func listLanguages(_: Notification? = nil) {
            Log.warn("keyboard: \(input.keyboardLanguage ?? "unknown") of \(input.keyboardLanguages.joined(separator: ", "))")
        }
        listLanguages()
        _ = NotificationCenter.default.addObserver(forName: input.keyboardSelectionDidChange, object: nil, queue: nil, using: listLanguages)
        #endif
        #if os(Windows)
        Desktop.network = Platform.current.network.observePath(on: .main) { Log.warn("network: connected \($0.isConnected), metered \($0.isMetered)") }
        #endif
        let application = Platform.current.application, accessibility = Platform.current.accessibility
        func report() {
            let accent = application.accentColor.map { color in
                "#" + [color.red, color.green, color.blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
            }
            Log.warn("appearance: dark \(application.effectiveAppearance == .dark), accent \(accent ?? "none"), "
                + "reduced motion \(accessibility.reduceMotion), reduced transparency \(accessibility.reduceTransparency)")
        }
        report()
        Desktop.settings = [application.observeAppearance(report), accessibility.observeDisplayOptions(report)]
    }
    #endif
    #if os(Windows) && LOOM_PLATFORM_SERVICES
    Screen.copy = WindowsPlatform.copy
    loom_host_on_paste {
        guard let screen = Desktop.screen, screen.editing,
              let text = Platform.current.pasteboard.string(forType: .string) else { return }
        screen.paste(text)
    }
    #endif
    #if os(Linux) || os(Windows)
    if options.shot == nil, options.bench == nil { HostAudio.install() }
    #endif
    let screen: Screen
    if let name = options.bench {
        #if LOOM_CAPTURE
        guard let report = options.report else { throw Failure("--bench needs --json") }
        let bench = try Bench(name, frames: options.frames, output: report)
        Desktop.draw = bench.frame
        screen = bench.screen
        #else
        throw Failure("this build cannot measure \(name)")
        #endif
    } else {
        screen = try options.home ? Desktop.start(options) : Screen(options)
    }
    let finished = try Desktop.run(screen, options)
    exit(finished ? 0 : 1)
} catch is Options.HelpRequested {
    print(Options.usage)
    exit(0)
} catch {
    Log.warn("\(error)")
    exit(1)
}
