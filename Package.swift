// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Courrier",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Courrier", resources: [.copy("Icons"), .copy("DemoPreviews")])
    ]
)
