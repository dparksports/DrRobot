// swift-tools-version:5.9
// Dr Robot — Android device doctor: checkup, fixes, debloat, malware, issue ledger.
//   DrRobotCore : shared engine (Foundation only, zero third-party dependencies)
//   DrRobot     : CLI + selftests
//   The SwiftUI GUI is its own package under App/ — it needs Xcode; see App/Package.swift
import PackageDescription

let package = Package(
    name: "DrRobot",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "DrRobotCore", path: "Sources/DrRobotCore"),
        .executableTarget(name: "DrRobot", dependencies: ["DrRobotCore"], path: "Sources/DrRobot"),
    ]
)
