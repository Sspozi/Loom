// swift-tools-version:5.9
import PackageDescription
import Foundation

let library = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../gpui/target/release"

#if os(Windows)
let rpaths: [LinkerSetting] = [.unsafeFlags(["-Xlinker", "/STACK:8388608", "-Xlinker", "/MANIFEST:EMBED", "-Xlinker", "/MANIFESTUAC:NO", "-Xlinker", "/MANIFESTINPUT:" + Context.packageDirectory + "/windows/LoomDesktop.exe.manifest"])]
#elseif os(macOS)
let rpaths: [LinkerSetting] = [
    .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path"]),
    .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", library], .when(configuration: .debug)),
]
#else
let rpaths: [LinkerSetting] = [
    .unsafeFlags(["-Xlinker", "-rpath=$ORIGIN"]),
    .unsafeFlags(["-Xlinker", "-rpath=" + library], .when(configuration: .debug)),
]
#endif

#if os(Linux)
let hostLibrary: [LinkerSetting] = [.unsafeFlags(["-L", library]), .linkedLibrary("loom_gpui"), .linkedLibrary("xcb"), .linkedLibrary("xkbcommon"), .linkedLibrary("xkbcommon-x11"), .linkedLibrary("asound")]
#elseif os(macOS)
let hostLibrary: [LinkerSetting] = [.unsafeFlags(["-L", library]), .linkedLibrary("loom_gpui"), .linkedFramework("Carbon"), .linkedFramework("UserNotifications")]
#else
let hostLibrary: [LinkerSetting] = [.unsafeFlags(["-L", library]), .linkedLibrary("loom_gpui")]
#endif
let hostLink = hostLibrary + rpaths
#if os(Windows)
let secondTestLink = hostLibrary
#else
let secondTestLink = hostLink
#endif

let package = Package(
    name: "LoomDesktop",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LoomDesktop", targets: ["LoomDesktop"])],
    dependencies: [.package(name: "Loom", path: "../..")],
    targets: [
        .target(name: "CLoomHost"),
        .target(name: "WindowsClipboard", dependencies: ["CLoomHost"]),
        .testTarget(name: "WindowsClipboardTests", dependencies: ["WindowsClipboard"], linkerSettings: secondTestLink),
        .testTarget(name: "SurfaceLifecycleTests", dependencies: ["CLoomHost"], linkerSettings: secondTestLink),
        .testTarget(name: "LoomDesktopTests", dependencies: ["LoomDesktop"], linkerSettings: secondTestLink),
        .executableTarget(
            name: "LoomDesktop",
            dependencies: ["CLoomHost", .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomGeometry", package: "Loom"), .product(name: "LoomCoreAnimation", package: "Loom"), .product(name: "LoomBenchScenes", package: "Loom"), .product(name: "LoomAudio", package: "Loom", condition: .when(platforms: [.linux, .windows]))],
            swiftSettings: Context.environment["LOOM_HOST_CAPTURE"] == "0" ? [] : [.define("LOOM_CAPTURE")],
            linkerSettings: hostLink
        ),
    ]
)

let services = Context.environment["LOOM_PLATFORM_SERVICES"] ?? Context.packageDirectory + "/../../../PlatformServices"
if let rust = Context.environment["LOOM_ANDROID"] {
    package.products = [.library(name: "LoomAndroid", type: .dynamic, targets: ["LoomAndroid"])]
    package.targets = [
        .target(name: "CLoomHost"),
        .target(
            name: "LoomAndroid",
            dependencies: ["CLoomHost", .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomGeometry", package: "Loom")],
            path: "Sources/LoomDesktop",
            exclude: ["Window.swift", "main.swift"],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-u", "-Xlinker", "ANativeActivity_onCreate", rust]),
                .linkedLibrary("android"), .linkedLibrary("log"), .linkedLibrary("dl"), .linkedLibrary("m")
            ]
        )
    ]
} else if Context.environment["LOOM_PLATFORM_SERVICES"] != nil || FileManager.default.fileExists(atPath: services + "/Package.swift") {
    package.dependencies.append(.package(name: "PlatformServices", path: services))
    #if os(Windows)
    package.dependencies.append(.package(name: "PlatformIsolation", path: services + "/../PlatformIsolation"))
    package.targets.first { $0.name == "WindowsClipboard" }?.dependencies.append(.product(name: "IsolatedProcess", package: "PlatformIsolation"))
    #endif
    package.targets += [
        .target(name: "HostInput", dependencies: ["CLoomHost"]),
        .testTarget(name: "HostInputTests", dependencies: ["HostInput"], linkerSettings: secondTestLink),
    ]
    package.targets.first { $0.name == "WindowsClipboard" }?.dependencies.append("HostInput")
    for target in package.targets where target.name != "CLoomHost" {
        target.swiftSettings = (target.swiftSettings ?? []) + [.define("LOOM_PLATFORM_SERVICES")]
        target.dependencies.append(.product(name: "PlatformServices", package: "PlatformServices"))
        if target.name == "LoomDesktop" { target.dependencies.append("WindowsClipboard") }
        target.dependencies.append(.product(name: "PlatformWindows", package: "PlatformServices"))
    }
    #if os(Linux)
    let linux: [Target.Dependency] = ["CLoomHost", "HostInput", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "PlatformLinux", package: "PlatformServices")]
    package.targets += [
        .target(name: "LinuxPortal", dependencies: linux),
        .testTarget(name: "LinuxPortalTests", dependencies: linux + ["LinuxPortal"], linkerSettings: hostLink),
    ]
    package.targets.first { $0.name == "LoomDesktop" }?.dependencies.append("LinuxPortal")
    #endif
}
