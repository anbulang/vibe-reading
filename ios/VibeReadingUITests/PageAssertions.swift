import XCTest

extension XCTestCase {
    /// 界面测试的 fresh / resume 共用独立的续读标识，保留手动走查的样书。
    @MainActor
    func launch(_ mode: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-vr-fixture", mode, "-vr-automation", "-AppleLanguages", "(zh-Hans)"] + extra
        app.launch()
        return app
    }

    @MainActor
    func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 对照应用窗口，避免把 iPad 居中的表单弹窗误判成独立页面。
    @MainActor
    func assertPage(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 6), title, file: file, line: line)
        XCTAssertFalse(app.sheets.firstMatch.exists, title, file: file, line: line)
        XCTAssertGreaterThan(bar.frame.width, app.windows.firstMatch.frame.width * 0.9, title, file: file, line: line)
    }
}
