from pathlib import Path
p=Path('clients/apple/App/Planner.swift')
s=p.read_text()
mark='LeaveOffNote(store: store, task: task, session: session, note: task.resumeNote)'
assert s.count(mark)==1
s=s.replace(mark,mark+'''.dynamicTypeSize(.accessibility3).frame(width: 320, height: 180).border(Color.secondary)''')
p.write_text(s)
p=Path('clients/apple/PhoneTests/ResumeNoteUITests.swift')
s=p.read_text()
s=s[:s.index('        checkActions()')]+r'''
        snap("short-caret")
        let save = app.buttons["Save"]
        let finish = app.buttons["Save & end session"]
        func viewport() -> CGRect {
            app.scrollViews.allElementsBoundByIndex.first { abs($0.frame.width - 320) < 1 && abs($0.frame.height - 180) < 1 }!.frame
        }
        func scroll(_ back: Bool = false) {
            let frame = viewport()
            let start = app.coordinate(withNormalizedOffset: CGVector(dx:0.5,dy:0))
                .withOffset(CGVector(dx:-150,dy:(back ? frame.minY + 22 : frame.maxY - 22) - app.frame.minY))
            start.press(forDuration:0.1, thenDragTo:start.withOffset(CGVector(dx:0,dy:back ? 123 : -123)))
        }
        func reachActions() {
            let frame = viewport().insetBy(dx:-1,dy:-1)
            for _ in 0..<3 {
                if frame.contains(save.frame) && frame.contains(finish.frame) && save.isHittable && finish.isHittable { break }
                scroll()
            }
            XCTAssertTrue(frame.contains(save.frame) && frame.contains(finish.frame))
            XCTAssertTrue(save.isHittable && finish.isHittable)
            XCTAssertLessThanOrEqual(save.frame.maxY,app.keyboards.firstMatch.frame.minY)
        }
        reachActions()
        snap("short-footer")
        XCTAssertTrue(save.isHittable && finish.isHittable)
        XCTAssertGreaterThanOrEqual(save.frame.height,47)
        XCTAssertGreaterThanOrEqual(finish.frame.height,47)
        XCTAssertFalse(save.frame.intersects(finish.frame))
        save.tap()
        wait("Save must leave the session running") { !note.exists && app.buttons["Pause"].exists }
        let edit = open("Edit resume note")
        XCTAssertEqual(edit.value as? String,original)
        snap("short-reopened")
        edit.typeText("9")
        wait("No changes") { edit.value as? String != original }
        let cancel = app.buttons["Cancel"]
        for _ in 0..<6 {
            if viewport().insetBy(dx:-1,dy:-1).contains(cancel.frame) && cancel.isHittable { break }
            scroll(true)
        }
        snap("short-cancel")
        XCTAssertTrue(viewport().insetBy(dx:-1,dy:-1).contains(cancel.frame))
        button("Cancel").tap()
        wait("Cancel ended the session") { !edit.exists && app.buttons["Pause"].exists }
        let restored = open("Edit resume note")
        XCTAssertEqual(restored.value as? String,original)
        snap("short-restored")
        reachActions()
        XCTAssertEqual(restored.value as? String,original)
        snap("short-end")
        button("Save & end session").tap()
        wait("Missing open task") { app.buttons["Complete \(title)"].exists && !app.buttons["Timer options"].exists }
        snap("short-closed")
    }
}
'''
p.write_text(s)
