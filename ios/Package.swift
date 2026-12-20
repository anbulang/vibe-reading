// swift-tools-version: 6.0
import PackageDescription

// 只在 Mac 上验证独立的 PDF 书库、分章与本地存储逻辑。iPad 应用与界面测试由 XcodeGen 构建。
let package = Package(
    name: "ReaderLogic",
    platforms: [.macOS(.v15)],
    targets: [
        .target(
            name: "VibeReading",
            path: "VibeReading",
            exclude: ["App", "Cards", "Ink", "Reader", "Info.plist",
                      "Storage/ReaderRecord.swift", "Storage/ReaderStore.swift"],
            sources: ["Books", "Storage/AtomicFiles.swift"]
        ),
        .testTarget(name: "ChapterLogicTests", dependencies: ["VibeReading"], path: "VibeReadingTests/Chapters"),
        .testTarget(name: "LibraryLogicTests", dependencies: ["VibeReading"], path: "VibeReadingTests/Library")
    ]
)
