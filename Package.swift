// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Airvane",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "Airvane", targets: ["Airvane"]),
        .executable(name: "AirvaneProxyHelper", targets: ["AirvaneProxyHelper"]),
    ],
    targets: [
        .target(
            name: "ProxyHelperShared",
            path: "Sources/ProxyHelperShared"),
        .executableTarget(
            name: "Airvane",
            dependencies: ["ProxyHelperShared"],
            path: "Sources/Airvane",
            resources: [
                .process("Resources"),
            ]),
        .executableTarget(
            name: "AirvaneProxyHelper",
            dependencies: ["ProxyHelperShared"],
            path: "Sources/ProxyHelper/Daemon"),
    ])
