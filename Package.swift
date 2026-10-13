// swift-tools-version:5.10
import PackageDescription

// WorkStation: доска Jira, почта Exchange и Claude Code — в окне на Mac и, если подключён, на USB-дисплее.
// Внешних зависимостей нет: USB через IOUSBHost, картинки через CoreGraphics, сеть через URLSession, секреты в связке ключей.
let package = Package(
    name: "WorkStation",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "workstation", targets: ["workstation"]),
    ],
    targets: [
        .target(
            name: "WorkStationKit",
            linkerSettings: [.linkedFramework("IOUSBHost")]
        ),
        .executableTarget(name: "workstation", dependencies: ["WorkStationKit"]),
        .testTarget(name: "WorkStationKitTests", dependencies: ["WorkStationKit"]),
    ]
)
