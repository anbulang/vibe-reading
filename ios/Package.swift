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
            exclude: [
                "App", "Info.plist",
                "Cards/AttachmentEditor.swift", "Cards/AttachmentPane.swift", "Cards/CardActions.swift",
                "Cards/CardList.swift", "Cards/CardManagement.swift", "Cards/ConversationPane.swift",
                "Ink/InkCanvas.swift", "Ink/InkPalette.swift", "Ink/LassoOverlay.swift",
                "Ink/PencilInteractionController.swift",
                "Reader/HighlightLayer.swift", "Reader/PDFReader.swift", "Reader/PageOverlayProvider.swift",
                "Reader/PencilChoiceState.swift", "Reader/PencilSelectionGesture.swift",
                "Reader/ReaderController.swift", "Reader/SelectionController.swift", "Reader/SelectionMenu.swift",
                "Reader/WritingTouchGuard.swift"
            ]
        ),
        .testTarget(name: "ChapterLogicTests", dependencies: ["VibeReading"], path: "VibeReadingTests/Chapters"),
        .testTarget(name: "LibraryLogicTests", dependencies: ["VibeReading"], path: "VibeReadingTests/Library")
    ]
)
