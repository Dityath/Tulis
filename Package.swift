// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tulis",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Tulis", targets: ["Tulis"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
    ],
    targets: [
        .executableTarget(name: "Tulis", dependencies: ["TulisCore"]),
        .target(
            name: "TulisCore",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")]
        ),
        .testTarget(name: "TulisTests", dependencies: ["Tulis", "TulisCore"]),
        .testTarget(name: "TulisCoreTests", dependencies: ["TulisCore"]),
    ]
)
