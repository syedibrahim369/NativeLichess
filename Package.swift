// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "NativeLichess",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NativeLichess", targets: ["NativeLichess"]),
        .library(name: "ChessCore", targets: ["ChessCore"]),
    ],
    targets: [
        .target(name: "ChessCore"),
        .executableTarget(name: "NativeLichess", dependencies: ["ChessCore"]),
        .executableTarget(name: "perft", dependencies: ["ChessCore"]),
    ],
    swiftLanguageModes: [.v5]
)
