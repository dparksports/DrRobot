// swift-tools-version:5.9
// Dr Robot GUI — the native app for non-technical users.
//
// A separate package on purpose. On current SDKs SwiftUI's property wrappers
// (@State, @Environment, …) are macros whose implementation plugin ships only
// with Xcode, so this package cannot be built by the bare Command Line Tools.
// The root package (engine + CLI) builds everywhere; `Scripts/ci.sh` builds this
// one automatically when Xcode is installed.
import PackageDescription

let package = Package(
    name: "DrRobotApp",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: "..")],
    targets: [
        .executableTarget(
            name: "DrRobotApp",
            dependencies: [.product(name: "DrRobotCore", package: "DrRobot")],
            path: "Sources/DrRobotApp"
        ),
    ]
)
