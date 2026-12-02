// swift-tools-version:5.6
import PackageDescription

let package = Package(
    name: "YKOCFramework",
    platforms: [
        .iOS(.v15)
    ],
    products: [
        .library(name: "YKOCFramework", targets: ["YKOCFramework"])
    ],
    targets: [
        .binaryTarget(
            name: "YKOCFramework",
            url: "https://raw.githubusercontent.com/yykedward/YKOCFramework/1.4.1/XCFramework/YKOCFramework.xcframework.zip",
            checksum: "fcda471b0646b6ce3fd9b41e646063db78d81c9f7b242b1bdb214f9a09639dcf"
        )
    ]
)
