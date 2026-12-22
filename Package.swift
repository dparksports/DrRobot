// swift-tools-version:5.9
// Dr Robot — Android device doctor: checkup, fixes, debloat, malware, issue ledger.
//   DrRobotCore : shared engine (Foundation only, zero third-party dependencies)
//   DrRobot     : CLI + selftests
//   DrRobotApp : the native SwiftUI app (builds with the bare Command Line Tools)
import PackageDescription

let package = Package(
    name: "DrRobot",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "DrRobotCore", path: "Sources/DrRobotCore"),
        .executableTarget(name: "DrRobot", dependencies: ["DrRobotCore"], path: "Sources/DrRobot"),
        .executableTarget(name: "DrRobotApp", dependencies: ["DrRobotCore"], path: "Sources/DrRobotApp"),
    ]
)
