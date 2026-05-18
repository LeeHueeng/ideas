// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ideas",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ideas", targets: ["ideas"])
    ],
    targets: [
        .executableTarget(
            name: "ideas",
            path: "Sources/ideas",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "ideasTests",
            dependencies: ["ideas"],
            path: "Tests/ideasTests"
        )
    ]
)
