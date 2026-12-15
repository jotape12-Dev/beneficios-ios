// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BeneficiosCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "BeneficiosCore",
            targets: ["BeneficiosCore"]
        )
    ],
    targets: [
        .target(
            name: "BeneficiosCore",
            path: "Sources/BeneficiosCore"
        ),
        .testTarget(
            name: "BeneficiosCoreTests",
            dependencies: ["BeneficiosCore"],
            path: "Tests/BeneficiosCoreTests"
        )
    ]
)
