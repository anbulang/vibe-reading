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

    @MainActor
    func assertFormWindow(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 6), title, file: file, line: line)
        let bounds = app.frame
        // 宽屏必须让出两侧的背景，紧凑分屏由系统自适应。不要依赖 SwiftUI 的 sheet 元素类型。
        if bounds.width >= 760 {
            XCTAssertGreaterThan(bar.frame.minX, bounds.minX + 20, title, file: file, line: line)
            XCTAssertLessThan(bar.frame.maxX, bounds.maxX - 20, title, file: file, line: line)
            XCTAssertEqual(bar.frame.midX, bounds.midX, accuracy: 8, title, file: file, line: line)
        }
    }

    @MainActor
    func assertPageNumber(_ value: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.buttons["reader.page"]
        XCTAssertTrue(page.wait(for: \.label, toEqual: value, timeout: 6), value, file: file, line: line)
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
