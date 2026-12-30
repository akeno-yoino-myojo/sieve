// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Sieve",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Sieve", targets: ["Sieve"])
    ],
    targets: [
        .executableTarget(
            name: "Sieve",
            path: "Sources/Sieve",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "SieveTests",
            dependencies: ["Sieve"],
            path: "Tests/SieveTests"
        )
    ]
)
