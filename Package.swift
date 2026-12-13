// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LeagueProfile",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LeagueProfile", targets: ["LeagueProfile"])],
    targets: [
        .executableTarget(name: "LeagueProfile"),
        .testTarget(name: "LeagueProfileTests", dependencies: ["LeagueProfile"])
    ]
)
