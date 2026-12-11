// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CivilBoard",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .library(
            name: "CivilBoard",
            targets: ["CivilBoard"]
        )
    ],
    targets: [
        .target(
            name: "CivilBoard",
            path: "Sources/CivilBoard",
            resources: [
                .process("Resources")
            ]
        )
    ]
)
