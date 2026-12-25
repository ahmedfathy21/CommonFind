// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "CommonFind",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SearchCore"),
        .executableTarget(name: "CommonFind", dependencies: ["SearchCore"]),
        .executableTarget(name: "SearchBenchmarks", dependencies: ["SearchCore"], path: "Benchmarks"),
        .executableTarget(name: "SearchCoreTests", dependencies: ["SearchCore"], path: "Tests/SearchCoreTests")
    ]
)
