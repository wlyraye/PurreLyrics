// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PurreLyricsKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PurreLyricsKit", targets: ["PurreLyricsKit"]),
    ],
    targets: [
        .target(name: "PurreLyricsKit"),
        .testTarget(name: "PurreLyricsKitTests", dependencies: ["PurreLyricsKit"]),
    ]
)
