import XCTest

final class ResumeNoteUITests: XCTestCase {
    @MainActor func testSessionActions() { checkSessionActions(enlarged: false) }
    @MainActor func testEnlargedSessionActions() { checkSessionActions(enlarged: true) }

    @MainActor
    private func checkSessionActions(enlarged: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-countUp")
        if enlarged { app.launchArguments.append("-enlarged") }
        app.launch()

        func wait(_ message: String, line: UInt = #line, until ready: () -> Bool) {
            let end = ProcessInfo.processInfo.systemUptime + 10
            repeat {
                if ready() { return }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            } while ProcessInfo.processInfo.systemUptime < end
            XCTFail(message, line: line)
        }
        func button(_ name: String) -> XCUIElement {
            let matches = app.buttons.matching(NSPredicate(format: "label == %@ AND isEnabled == YES", name))
            var previous: CGRect?
            wait("Missing \(name)") {
                let candidate = matches.firstMatch
                guard candidate.exists, candidate.isHittable else { previous = nil; return false }
                let frame = candidate.frame
                defer { previous = frame }
                return !frame.isEmpty && frame == previous
            }
            return matches.firstMatch
        }
        func open(_ action: String) -> XCUIElement {
            button("Timer options").tap()
            button(action).tap()
            let note = app.textViews["Resume note"]
            wait("Missing note editor") { note.exists && note.isHittable }
            return note
        }
        func checkActions() {
            let save = button("Save").frame
            let end = button("Save & end session").frame
            let editor = app.textViews["Resume note"].frame
            XCTAssertFalse(save.intersects(end))
            // The field surface is 12 pt above the first action. UIKit
            // may expose just the text view inside its 8 pt padding.
            XCTAssertLessThanOrEqual(min(save.minY, end.minY) - editor.maxY, 21)
            for frame in [save, end] {
                XCTAssertLessThanOrEqual(editor.maxY, frame.minY)
                XCTAssertGreaterThanOrEqual(frame.height, 47)
                XCTAssertGreaterThanOrEqual(frame.width, 47)
                if app.keyboards.firstMatch.exists {
                    XCTAssertLessThanOrEqual(frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
                }
            }
        }

        let title = "Read report"
        let entry = app.textFields["Add task"]
        wait("Missing capture") { entry.exists && entry.isHittable }
        entry.tap()
        wait("Capture did not take focus") { !app.buttons["Open Today"].exists }
        app.typeText(title)
        button("Add task").tap()
        button("Start \(title)").tap()
        _ = button("Back to plan")
        let note = open("Add resume note")
        let original = "Page 10\nPage 11\nPage 12\nPage 13\nPage 14\nPage 15"
        note.typeText(original)
        wait("Missing note lines") { note.value as? String == original }
        checkActions()
        button("Save").tap()
        wait("Save must leave the session running") { !note.exists && app.buttons["Pause"].exists }

        let edit = open("Edit resume note")
        XCTAssertEqual(edit.value as? String, original)
        edit.typeText("9")
        wait("Draft did not change") { edit.value as? String != original }
        button("Cancel").tap()
        wait("Cancel ended the session") { !edit.exists && app.buttons["Pause"].exists }

        let restored = open("Edit resume note")
        XCTAssertEqual(restored.value as? String, original)
        restored.typeText("7")
        wait("Second edit did not change the note") { restored.value as? String != original }
        let revised = restored.value as? String
        checkActions()
        button("Save & end session").tap()
        let restart = app.buttons["Start \(title)"]
        wait("The session did not end") { restart.exists && !app.buttons["Timer options"].exists }
        XCTAssertTrue(app.buttons["Complete \(title)"].exists)
        // At enlarged type the whole saved note appears above the play button.
        if enlarged && !restart.isHittable {
            let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -155)))
        }
        button("Start \(title)").tap()
        _ = button("Back to plan")
        XCTAssertEqual(open("Edit resume note").value as? String, revised)
    }
}
