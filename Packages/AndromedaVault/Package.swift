// swift-tools-version: 6.1
import PackageDescription
let package = Package(name: "AndromedaVault", products: [
    .library(name: "AndromedaVault", targets: ["AndromedaVault"]),
    .executable(name: "andromeda-vault", targets: ["VaultCLI"])
], targets: [
    .target(name: "AndromedaVault"),
    .executableTarget(name: "VaultCLI", dependencies: ["AndromedaVault"]),
    .testTarget(name: "AndromedaVaultTests", dependencies: ["AndromedaVault"])
])
