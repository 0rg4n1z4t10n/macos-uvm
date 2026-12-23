// swift-tools-version:5.10
import Foundation
import PackageDescription

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "macos-uvm",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UVMCore", targets: ["UVMCore"]),
        .library(name: "UVMVirtualization", targets: ["UVMVirtualization"]),
        .executable(name: "uvm", targets: ["uvm"]),
        .executable(name: "uvm-agent", targets: ["uvm-agent"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/jpsim/Yams", from: "5.1.0"),
        .package(url: "https://github.com/apple/swift-crypto", "3.0.0" ..< "5.0.0"),
    ],
    targets: [
        .target(name: "CUVMShims"),
        .target(
            name: "UVMCore",
            dependencies: [
                "CUVMShims",
                .product(name: "Yams", package: "Yams"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
        .target(name: "UVMVirtualization", dependencies: ["UVMCore", "CUVMShims"]),
        .executableTarget(
            name: "uvm",
            dependencies: [
                "UVMCore", "UVMVirtualization", "CUVMShims",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            linkerSettings: [
                // Embeds Info.plist (NSAppSleepDisabled) so App Nap doesn't slow state saves and restores.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                              "-Xlinker", "\(root)/Resources/Info.plist"], .when(platforms: [.macOS])),
            ]
        ),
        .executableTarget(name: "uvm-agent", dependencies: ["UVMCore", "CUVMShims"]),
        .testTarget(name: "UVMCoreTests", dependencies: ["UVMCore"]),
    ]
)
