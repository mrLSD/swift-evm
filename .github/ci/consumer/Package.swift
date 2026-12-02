// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Consumer",
    dependencies: [.package(name: "SwiftEVM", path: "../../..")],
    targets: [
        .executableTarget(name: "Consumer", dependencies: [
            .product(name: "EVM", package: "SwiftEVM"),
            .product(name: "EVMCrypto", package: "SwiftEVM"),
            .product(name: "PrimitiveTypes", package: "SwiftEVM")
        ])
    ]
)
