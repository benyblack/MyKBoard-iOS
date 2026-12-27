// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MyKBoardCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "MyKBoardCore", targets: ["MyKBoardCore"])],
    targets: [
        .target(name: "MyKBoardCore"),
        .testTarget(name: "MyKBoardCoreTests", dependencies: ["MyKBoardCore"]),
    ]
)
