// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EasyMacTools",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "EasyMacTools", targets: ["EasyMacTools"])],
    targets: [
        .executableTarget(name: "EasyMacTools", resources: [.process("Resources")])
    ]
)
