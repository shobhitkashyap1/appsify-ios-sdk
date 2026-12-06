// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "Appsify",
    platforms: [.iOS(.v13), .macOS(.v10_15)],
    products: [.library(name: "Appsify", targets: ["Appsify"])],
    targets: [
        .target(name: "Appsify", resources: [.copy("PrivacyInfo.xcprivacy")]),
        .testTarget(name: "AppsifyTests", dependencies: ["Appsify"]),
    ]
)
