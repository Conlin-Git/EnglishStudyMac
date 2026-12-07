// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EnglishStudyMac",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "EnglishStudy", targets: ["EnglishStudy"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .executableTarget(name: "EnglishStudy", dependencies: ["CSQLite"]),
        .testTarget(name: "EnglishStudyTests", dependencies: ["EnglishStudy"])
    ]
)
