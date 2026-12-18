// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Courrier",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")],
    targets: [
        .executableTarget(name: "Courrier", dependencies: ["Sparkle"],
                          resources: [.copy("Icons"), .copy("DemoPreviews")])
    ]
)
