// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CivilBoard",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .library(
            name: "AppModule",
            targets: ["AppModule"]
        )
    ],
    targets: [
        .target(
            name: "AppModule",
            path: "Sources/AppModule"
        )
    ]
)
