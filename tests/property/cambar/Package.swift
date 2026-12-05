// swift-tools-version: 6.1
// CamBar の property test（issue #48）。menubar/Package.swift には試験用の依存を足さない。
// このファイルはそのままでは使わない。run.sh が一時ディレクトリに、このファイルと Tests と、
// 試すツリーの menubar/Sources/CamBar を写してから swift test を走らせる。
import PackageDescription

let package = Package(
    name: "CamBarPropertyTests",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/x-sheep/swift-property-based.git", exact: "2.1.0"),
        .package(url: "https://github.com/nalexn/ViewInspector.git", exact: "0.10.5"),
    ],
    targets: [
        // menubar/Package.swift と同じく Swift 5 の言語モードで組む（元は swift-tools-version 5.9）
        .executableTarget(name: "CamBar", path: "Sources/CamBar", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "CamBarPropertyTests",
            dependencies: [
                "CamBar",
                .product(name: "PropertyBased", package: "swift-property-based"),
                .product(name: "ViewInspector", package: "ViewInspector"),
            ],
            path: "Tests/CamBarPropertyTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
