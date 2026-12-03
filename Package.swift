// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "MiniJarvis", platforms: [.macOS(.v14)],
    products: [.executable(name: "MiniJarvis", targets: ["MiniJarvis"])],
    targets: [
        .target(name: "MiniJarvisCore"),
        .executableTarget(name: "MiniJarvis", dependencies: ["MiniJarvisCore"]),
        .executableTarget(name: "MiniJarvisChecks", dependencies: ["MiniJarvisCore"], path: "Tests/MiniJarvisCoreTests")
    ], swiftLanguageModes: [.v5]
)
