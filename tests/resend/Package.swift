// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Resend",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/emqx/CocoaMQTT.git", exact: "2.4.2")],
    targets: [.executableTarget(name: "Resend", dependencies: [.product(name: "CocoaMQTT", package: "CocoaMQTT")])]
)
