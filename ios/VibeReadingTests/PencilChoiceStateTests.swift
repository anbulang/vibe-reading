import XCTest
@testable import VibeReading

final class PencilChoiceStateTests: XCTestCase {
    let id = UUID()
    let tip = CGPoint(x:140,y:120)
    let frames = MenuFrames(frame:CGRect(x:40,y:40,width:200,height:48))
    let mark = CGPoint(x:87,y:68)
    let explain = CGPoint(x:194,y:68)
    func started(_ force: CGFloat? = nil) -> PencilChoiceState {
        var state = PencilChoiceState()
        _ = state.reduce(.begin(id,tip,0,force))
        return state
    }

    func testStillTipOpensWithoutMove() {
        var state = started()
        XCTAssertEqual(state.reduce(.tick(id,349,frames)),.none)
        XCTAssertEqual(state.reduce(.tick(id,350,frames)),.show)
        XCTAssertEqual(state.reduce(.end(id,tip)),.finishSelection)
    }

    func testRelativeForceOnlyOpensMenu() {
        var state = started(0.2)
        _ = state.reduce(.move(id,tip,15,0.34))
        XCTAssertEqual(state.reduce(.tick(id,95,frames)),.none)
        _ = state.reduce(.move(id,tip,100,0.36))
        XCTAssertEqual(state.reduce(.tick(id,179,frames)),.none)
        XCTAssertEqual(state.reduce(.tick(id,180,frames)),.show)
        XCTAssertEqual(state.reduce(.end(id,tip)),.finishSelection)
        for force: CGFloat? in [nil,0.97] {
            var other = started(0.97)
            _ = other.reduce(.move(id,tip,15,force))
            XCTAssertEqual(other.reduce(.tick(id,200,frames)),.none)
        }
        XCTAssertNil(PencilChoiceState.pressure(force:1,maximum:2,estimated:true,predicted:false))
        XCTAssertNil(PencilChoiceState.pressure(force:1,maximum:2,estimated:false,predicted:true))
        XCTAssertNil(PencilChoiceState.pressure(force:1,maximum:0,estimated:false,predicted:false))
    }

    func testLiftOverLastTargetCommitsOnce() {
        var state = started()
        _ = state.reduce(.tick(id,355,frames))
        XCTAssertEqual(state.reduce(.move(id,mark,390,nil)),.preview(.mark))
        XCTAssertEqual(state.reduce(.move(id,explain,418,nil)),.preview(.explain))
        XCTAssertEqual(state.reduce(.end(id,explain)),.commit(.explain))
        XCTAssertEqual(state.reduce(.end(id,explain)),.none)
    }

    func testFinalSampleDeterminesButtonEvenIfMoveWasCoalesced() {
        var state = started()
        _ = state.reduce(.tick(id, 350, frames))
        _ = state.reduce(.move(id, mark, 370, nil))
        XCTAssertEqual(state.reduce(.end(id, explain)), .commit(.explain))
        state = started()
        _ = state.reduce(.tick(id, 350, frames))
        XCTAssertEqual(state.reduce(.end(id, explain)), .commit(.explain))
    }

    func testOutsideLiftKeepsSelection() {
        var state = started()
        _ = state.reduce(.tick(id,350,frames))
        _ = state.reduce(.move(id,mark,370,nil))
        _ = state.reduce(.move(id,tip,400,nil))
        XCTAssertEqual(state.reduce(.end(id,tip)),.keep)
    }

    func testResumeDragResetsDwell() {
        var state = started()
        _ = state.reduce(.tick(id,350,frames))
        XCTAssertEqual(state.reduce(.move(id,CGPoint(x:190,y:120),375,nil)),.drag)
        XCTAssertEqual(state.reduce(.tick(id,720,frames)),.none)
        XCTAssertEqual(state.reduce(.tick(id,725,frames)),.show)
    }

    func testStaleTimersAndLateForceIgnored() {
        var state = started(0.2)
        XCTAssertEqual(state.reduce(.cancel),.cancel)
        let fresh = UUID()
        _ = state.reduce(.begin(fresh,tip,120,0.1))
        XCTAssertEqual(state.reduce(.tick(id,500,frames)),.none)
        XCTAssertEqual(state.reduce(.move(id,tip,550,0.9)),.none)
        XCTAssertEqual(state.reduce(.end(id,explain)),.none)
        XCTAssertEqual(state.reduce(.end(fresh,tip)),.finishSelection)
    }

    func testPressurePreviewDoesNotCountAsDeliberateHold() {
        var state = started(0.1)
        _ = state.reduce(.move(id, tip, 10, 0.5))
        XCTAssertEqual(state.reduce(.tick(id, 90, frames)), .show)
        XCTAssertFalse(state.isLongPress(at: tip, time: 95))
        XCTAssertTrue(state.isLongPress(at: tip, time: 350))
        XCTAssertFalse(state.isLongPress(at: explain, time: 370))
        _ = state.reduce(.move(id, mark, 380, nil))
        XCTAssertFalse(state.isLongPress(at: tip, time: 410))
    }

    func testDeleteMenuStaysInsideNarrowVisiblePDFAndHasNoSlideToDelete() throws {
        let available = CGRect(x: 6, y: 24, width: 248, height: 550)
        let text = CGRect(x: 201, y: 40, width: 44, height: 22)
        let point = CGPoint(x: 230, y: 55)
        let menu = try XCTUnwrap(MenuFrames.place(near: point, avoiding: text, inside: available, includesDelete: true))
        XCTAssertTrue(available.contains(menu.frame))
        XCTAssertGreaterThanOrEqual(menu.frame.width, 3 * 44)
        XCTAssertFalse(menu.frame.intersects(text))
        XCTAssertNil(menu.choice(at: CGPoint(x: menu.frame.maxX - 15, y: menu.frame.midY)))
        let edge = MenuFrames.tapOnly(in: available, near: point, includesDelete: true)
        XCTAssertTrue(available.contains(edge.frame))
        XCTAssertNil(edge.choice(at: CGPoint(x: edge.frame.maxX - 15, y: edge.frame.midY)))
    }


    func testNoRoomStillMarksOnLift() {
        var state = started()
        XCTAssertNil(MenuFrames.place(near:tip, avoiding: CGRect(x:0,y:10,width:200,height:80),
                                       inside:CGRect(x:0,y:0,width:180,height:110)))
        XCTAssertEqual(state.reduce(.tick(id,360,nil)),.none)
        XCTAssertEqual(state.reduce(.end(id,explain)),.finishSelection)
    }
}
