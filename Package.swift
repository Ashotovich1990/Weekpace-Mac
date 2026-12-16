// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Weekpace",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Weekpace", targets: ["Weekpace"])],
    targets: [
        .target(name: "WeekpaceCore"),
        .target(name: "WeekpaceUI", dependencies: ["WeekpaceCore"]),
        .executableTarget(name: "Weekpace", dependencies: ["WeekpaceUI"]),
        .testTarget(name: "WeekpaceUITests", dependencies: ["WeekpaceUI"]),
        .testTarget(name: "WeekpaceCoreTests", dependencies: ["WeekpaceCore"])
    ]
)
