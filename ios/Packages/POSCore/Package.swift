// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "POSCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "POSCore", targets: ["POSCore"])],
    targets: [
        .target(name: "POSCore"),
        .testTarget(name: "POSCoreTests", dependencies: ["POSCore"])
    ]
)
