// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZenithDomain",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "ZenithDomain", targets: ["ZenithDomain"])],
    targets: [
        .target(name: "ZenithDomain"),
        .testTarget(name: "ZenithDomainTests", dependencies: ["ZenithDomain"], resources: [.copy("zenith-fase0-fixtures.json")]),
    ]
)
