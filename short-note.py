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
        func scroll() {
            let cancel = app.buttons["Cancel"].frame
            let start = app.coordinate(withNormalizedOffset: CGVector(dx:0.5,dy:0))
                .withOffset(CGVector(dx:-150,dy:cancel.maxY - app.frame.minY + 82))
            start.press(forDuration:0.1, thenDragTo:start.withOffset(CGVector(dx:0,dy:-86)))
        }
        for _ in 0..<3 {
            if save.isHittable && finish.isHittable { break }
            scroll()
        }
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
        for _ in 0..<3 {
            if finish.isHittable { break }
            scroll()
        }
        snap("short-end")
        button("Save & end session").tap()
        wait("Missing open task") { app.buttons["Complete \(title)"].exists && !app.buttons["Timer options"].exists }
    }
}
'''
p.write_text(s)
