import XCTest

final class FocusShortcutTests: XCTestCase {
    // Interaction requires a live hit target. Tree checks below deliberately
    // include disabled and covered native controls.
    @MainActor
    private func enabledButtons(_ app: XCUIApplication, _ label: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label == %@ AND isEnabled == YES", label))
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 5, _ ready: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        repeat {
            if ready() { return true }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        } while ProcessInfo.processInfo.systemUptime < deadline
        return false
    }

    // A tab or player can publish its new labels before the outgoing layer
    // releases touches. Resolve fresh elements on each pass, including after
    // sheet dismissal, and require two hittable samples at the same bounds.
    @MainActor
    private func settledTarget(_ matches: XCUIElementQuery, timeout: TimeInterval = 5,
                               fits: (CGRect) -> Bool = { _ in true }) -> XCUIElement? {
        var previous: CGRect?
        var target: XCUIElement?
        let settled = waitUntil(timeout: timeout) {
            guard let candidate = matches.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
                previous = nil
                return false
            }
            let frame = candidate.frame
            defer { previous = frame }
            guard !frame.isEmpty, fits(frame), frame == previous else { return false }
            target = candidate
            return true
        }
        return settled ? target : nil
    }

    @MainActor
    private func button(_ app: XCUIApplication, _ label: String, timeout: TimeInterval = 5,
                        fits: (CGRect) -> Bool = { _ in true },
                        file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let matches = enabledButtons(app, label)
        if let target = settledTarget(matches, timeout: timeout, fits: fits) { return target }
        captureFailure(app, "missing-\(label)")
        XCTFail("No settled, enabled, hittable button named \(label)", file: file, line: line)
        return matches.firstMatch
    }

    @MainActor
    private func expandedPause(_ app: XCUIApplication) -> XCUIElement {
        _ = button(app, "Back to plan")
        let pause = button(app, "Pause")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Pause'")).count, 1)
        return pause
    }

    @MainActor
    private func checkEntry(_ app: XCUIApplication, field: String) -> CGRect {
        let details = button(app, "\(field) with details", timeout: 10)
        let fields = app.textFields.matching(NSPredicate(format: "label == %@", field))
        guard let input = settledTarget(fields) else {
            capture(app, "missing-\(field)")
            XCTFail("No settled, hittable field named \(field)")
            return .zero
        }
        XCTAssertTrue(input.isEnabled)
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", field)).count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "\(field) with details")).count, 1)
        let entry = app.otherElements["capture.entry"].frame
        let plus = details.frame
        let text = input.frame
        XCTAssertTrue(entry.contains(text))
        XCTAssertLessThanOrEqual(plus.maxX, text.minX + 1)
        XCTAssertEqual(plus.width, 48, accuracy: 1)
        XCTAssertEqual(plus.height, 48, accuracy: 1)
        XCTAssertEqual(plus.midX - entry.minX, 28, accuracy: 1)
        XCTAssertLessThanOrEqual(abs(plus.midX - app.frame.midX) + plus.width / 2, 161)
        return entry
    }

    @MainActor
    @discardableResult
    private func checkShortcutTargets(_ app: XCUIApplication, startLabel: String, field: String) -> CGRect {
        let entry = checkEntry(app, field: field)
        func separate(_ frame: CGRect) -> Bool {
            frame.minX >= entry.maxX && abs(frame.width - 48) <= 1 && abs(frame.height - 48) <= 1
        }
        let start = button(app, startLabel, fits: separate).frame
        let duration = button(app, "Focus duration", fits: separate).frame
        let center = app.frame.midX
        for (label, frame) in [(startLabel, start), ("Focus duration", duration)] {
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", label)).count, 1)
            XCTAssertEqual(frame.width, 48, accuracy: 1)
            XCTAssertEqual(frame.height, 48, accuracy: 1)
            XCTAssertLessThanOrEqual(abs(frame.midX - center) + frame.width / 2, 161)
        }
        XCTAssertEqual(start.minX - entry.maxX, 8, accuracy: 1)
        XCTAssertEqual(start.maxX, duration.minX, accuracy: 1)
        XCTAssertEqual(start.midY, duration.midY, accuracy: 1)
        XCTAssertEqual(entry.midY, start.midY, accuracy: 1)
        return duration
    }

    @MainActor
    private func scrollContent(_ app: XCUIApplication) {
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -155)))
    }

    private func monthLabels(containing anchor: Date) -> [String] {
        let calendar = Calendar.current
        let beginning = calendar.dateInterval(of: .month, for: anchor)!.start
        let first = calendar.dateInterval(of: .weekOfYear, for: beginning)!.start
        return (0..<42).map { offset in
            calendar.date(byAdding: .day, value: offset, to: first)!.formatted(date: .complete, time: .omitted)
        }
    }

    @MainActor
    private func checkExpandedActions(_ app: XCUIApplication, stage: String, paused: Bool) {
        let viewport = app.scrollViews.matching(NSPredicate(format: "isEnabled == YES")).firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 3))
        let top = button(app, "Back to plan").frame.maxY
        let bottom = viewport.frame.maxY
        let finish = enabledButtons(app, "End session").firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 3))
        let needsScroll = finish.frame.maxY > bottom - 1
        if needsScroll { scrollContent(app) }
        guard let end = settledTarget(enabledButtons(app, "End session"), fits: {
            $0.minY >= top - 1 && $0.maxY <= bottom - 1
        }) else {
            capture(app, "\(stage)-obstructed")
            XCTFail("End session must be fully visible and hittable")
            return
        }
        if needsScroll { capture(app, "\(stage)-scrolled") }
        let primary = button(app, paused ? "Resume" : "Pause")
        for control in [primary, end] {
            XCTAssertGreaterThanOrEqual(control.frame.height, 47)
            XCTAssertGreaterThanOrEqual(control.frame.minY, top - 1)
            XCTAssertLessThanOrEqual(control.frame.maxY, bottom - 1, "Entire control must clear the viewport edge")
        }
        XCTAssertFalse(primary.frame.intersects(end.frame))
    }

    @MainActor
    private func checkPlayerTree(_ app: XCUIApplication, expanded: Bool, paused: Bool) {
        // Check the unfiltered tree separately: a disabled duplicate still
        // exposes a stale time or an extra action to assistive technology.
        for name in [paused ? "Resume" : "Pause", "End session", "Timer options"] {
            let matches = app.buttons.matching(NSPredicate(format: "label == %@", name))
            XCTAssertEqual(matches.count, 1, "Duplicate or missing \(name)")
            XCTAssertTrue(matches.firstMatch.isEnabled, name)
        }
        XCTAssertFalse(app.buttons[paused ? "Pause" : "Resume"].exists)
        let clock = NSPredicate(format: "label ENDSWITH %@ OR label ENDSWITH %@", " remaining", " elapsed")
        let digits = app.staticTexts.matching(clock)
        XCTAssertEqual(digits.count, 1, "Only the live clock should appear in the tree")
        XCTAssertTrue(digits.firstMatch.isEnabled)
        if expanded {
            XCTAssertEqual(app.buttons.matching(clock).count, 0, "Compact readout behind expanded timer")
            XCTAssertFalse(app.buttons["Open Today"].exists)
        } else {
            XCTAssertFalse(app.buttons["Back to plan"].exists)
            XCTAssertEqual(app.buttons.matching(clock).count, 1, "One compact readout must reopen the player")
        }
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let screen = XCTAttachment(screenshot: app.screenshot())
        screen.name = "\(name)-screen"
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "\(name)-tree"
        for attachment in [screen, tree] {
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    private func captureFailure(_ app: XCUIApplication, _ name: String) {
        capture(app, name)
        // The tree alone can't distinguish a covered planner from a blocked
        // dock. Probe the header, page, player and tabs without sending taps.
        let labels = ["Search open tasks", "Previous month", "Previous week", "Back to plan", "Resume", "End session",
                      "Timer options", "Open Today", "Open Inbox", "Open Upcoming", "Open Progress"]
        let matches = app.buttons.matching(NSPredicate(format: "label IN %@ OR label BEGINSWITH 'Paused'",
                                                       labels as NSArray))
        let rows = matches.allElementsBoundByIndex.compactMap { target -> String? in
            guard target.exists else { return nil }
            return "\(target.label) \(target.frame) enabled=\(target.isEnabled) " +
                "selected=\(target.isSelected) hittable=\(target.isHittable)"
        }
        let hits = XCTAttachment(string: rows.joined(separator: "\n"))
        hits.name = "\(name)-hit-targets"
        hits.lifetime = .keepAlways
        add(hits)
    }

    @MainActor
    private func checkOverviewHidden(_ app: XCUIApplication, stage: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        // Disabled and covered elements still count. Attach the failing tree
        // before the first assertion stops a continueAfterFailure=false test.
        let stale = app.staticTexts["No upcoming tasks"].exists || app.buttons["Choose date"].exists ||
            app.buttons["All upcoming"].exists
        if stale { captureFailure(app, "\(stage)-stale-overview") }
        XCTAssertFalse(stale, "A separate Upcoming overview is exposed", file: file, line: line)
    }

    @MainActor
    func testPreferredTimer() {
        checkShortcut(enlarged: false, countUp: false)
    }

    @MainActor
    func testEnlargedCountUp() {
        checkShortcut(enlarged: true, countUp: true)
    }

    @MainActor
    func testEnlargedCaptureActivationAfterNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-enlarged")
        app.launch()
        let prefix = "320pt-enlarged-upcoming-activation"
        let field = "Add to tomorrow"
        let start = "Start focus, 45 min without a task"
        let player = NSPredicate(format: "label IN %@", ["Pause", "Resume", "End session", "Back to plan", "Timer options"] as NSArray)
        func assertIdle() {
            XCTAssertEqual(app.buttons.matching(player).count, 0)
            XCTAssertFalse(app.buttons["Start 5 minutes"].exists)
        }

        button(app, "Open Upcoming", timeout: 10).tap()
        checkShortcutTargets(app, startLabel: start, field: field)
        capture(app, "\(prefix)-01-controls")
        button(app, "\(field) with details").tap()
        let editor = app.textFields["Task name"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let cancel = button(app, "Cancel")
        XCTAssertTrue(app.staticTexts[field].exists)
        XCTAssertTrue(app.buttons["Save"].exists && !app.buttons["Save"].isEnabled)
        assertIdle()
        capture(app, "\(prefix)-02-details")
        cancel.tap()
        XCTAssertTrue(waitUntil { !editor.exists && !app.buttons["Cancel"].exists })
        XCTAssertTrue(button(app, "Open Upcoming").isSelected)

        button(app, "Focus duration").tap()
        _ = button(app, "Start 5 minutes")
        XCTAssertEqual(app.buttons.matching(player).count, 0)
        capture(app, "\(prefix)-03-disclosure")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18)).tap()
        XCTAssertTrue(waitUntil { !app.buttons["Start 5 minutes"].exists })
        assertIdle()
        button(app, start).tap()
        _ = expandedPause(app)
        XCTAssertFalse(editor.exists || app.buttons["Start 5 minutes"].exists)
        capture(app, "\(prefix)-04-clock")
        button(app, "End session").tap()
        XCTAssertTrue(button(app, "Open Upcoming").isSelected)

        // Deliver keystrokes to the actual first responder. Do not tap a
        // keyboard key to infer focus: the simulator may use a hardware keyboard.
        let fields = app.textFields.matching(NSPredicate(format: "label == %@", field))
        guard let input = settledTarget(fields) else {
            capture(app, "\(prefix)-missing-entry")
            XCTFail("Upcoming capture did not return")
            return
        }
        input.tap()
        XCTAssertTrue(waitUntil { !app.buttons["Focus duration"].exists && !app.buttons["Open Upcoming"].exists })
        app.typeText("Draft")
        XCTAssertTrue(waitUntil { fields.firstMatch.exists && fields.firstMatch.value as? String == "Draft" })
        XCTAssertEqual(fields.count, 1)
        XCTAssertTrue(app.buttons[field].isEnabled)
        XCTAssertFalse(editor.exists || app.buttons[start].exists)
        assertIdle()
        capture(app, "\(prefix)-05-focused-draft")
    }

    @MainActor
    func testUpcomingNewYearSpillover() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        button(app, "Open Upcoming", timeout: 10).tap()
        let calendar = Calendar.current
        let today = Date.now
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let january = calendar.dateInterval(of: .year, for: today)!.end
        let december = calendar.date(byAdding: .month, value: -1, to: january)!
        let start = calendar.dateInterval(of: .month, for: tomorrow)!.start
        let months = calendar.dateComponents([.month], from: start, to: december).month!
        button(app, tomorrow.formatted(.dateTime.month(.wide).year())).tap()
        // On December 31 the initial page is already January. Go back one
        // month so the tap always exercises December's six-week grid.
        for _ in 0..<abs(months) {
            button(app, months < 0 ? "Previous month" : "Next month").tap()
        }
        let heading = button(app, december.formatted(.dateTime.month(.wide).year()))
        XCTAssertEqual(heading.value as? String, "Month")
        XCTAssertTrue(app.textFields["Add to tomorrow"].exists)
        let day = january.formatted(date: .complete, time: .omitted)
        let target = app.buttons[day]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        if target.frame.maxY > app.otherElements["capture.entry"].frame.minY { scrollContent(app) }
        button(app, day).tap()
        _ = button(app, "Next week")
        XCTAssertTrue(button(app, day).isSelected)
        XCTAssertEqual(enabledButtons(app, day).count, 1)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", day)).count, 1)
        _ = button(app, january.formatted(.dateTime.month(.wide).year()))
        // Explicit selection names the date and year even when it's tomorrow.
        _ = checkEntry(app, field: "Add to \(january.formatted(.dateTime.month().day().year()))")
        capture(app, "320pt-upcoming-new-year")
    }

    @MainActor
    func testUpcomingGroupOpensOneDay() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        button(app, "Open Upcoming", timeout: 10).tap()
        let field = "Add to tomorrow"
        _ = checkEntry(app, field: field)
        app.textFields[field].tap()
        XCTAssertTrue(waitUntil { !app.buttons["Open Upcoming"].exists })
        app.typeText("Review the plan")
        button(app, field).tap()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        let day = tomorrow.formatted(date: .complete, time: .omitted)
        let month = tomorrow.formatted(.dateTime.month(.wide).year())
        let complete = app.buttons["Complete Review the plan"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        XCTAssertTrue(button(app, day).isSelected)
        XCTAssertFalse(app.staticTexts["Later"].exists)
        capture(app, "320pt-upcoming-filled")
        button(app, "Previous week").tap()
        let earlier = Calendar.current.date(byAdding: .day, value: -7, to: tomorrow)!
        button(app, earlier.formatted(date: .complete, time: .omitted)).tap()
        XCTAssertTrue(app.staticTexts["Later"].waitForExistence(timeout: 5))
        XCTAssertFalse(complete.exists)
        let headings = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tomorrow,'"))
        guard let heading = settledTarget(headings) else {
            captureFailure(app, "upcoming-group-missing")
            return XCTFail("Expected an actionable Tomorrow heading")
        }
        XCTAssertGreaterThanOrEqual(heading.frame.height, 47)
        XCTAssertTrue(app.buttons["Next week"].exists)
        XCTAssertTrue(app.buttons["Previous week"].exists)
        capture(app, "320pt-upcoming-later")
        heading.tap()
        _ = button(app, "Previous week")
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Later"].exists || headings.firstMatch.exists)
        XCTAssertTrue(button(app, day).isSelected)
        checkOverviewHidden(app, stage: "320pt-upcoming-day")
        capture(app, "320pt-upcoming-day")
        button(app, month).tap()
        _ = button(app, "Next month")
        checkOverviewHidden(app, stage: "320pt-filled-picker")
        button(app, "Open Upcoming").tap()
        _ = checkEntry(app, field: field)
        XCTAssertTrue(button(app, day).isSelected)
        XCTAssertEqual(enabledButtons(app, "Complete Review the plan").count, 1)
        capture(app, "320pt-upcoming-return")
    }

    @MainActor
    func testEnlargedFirstTaskAndUndo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-enlarged", "-holdCompletion"]
        app.launch()
        let prefix = "320pt-enlarged-first-task"
        let today = button(app, "Open Today", timeout: 12)
        let dock = today.frame
        func checkToday(_ stage: String) {
            let tab = button(app, "Open Today")
            XCTAssertTrue(tab.isSelected)
            XCTAssertEqual(tab.frame.midX, dock.midX, accuracy: 1)
            XCTAssertEqual(tab.frame.midY, dock.midY, accuracy: 1)
            capture(app, "\(prefix)-\(stage)")
        }
        let title = "Walk the dog"
        let action = "Complete \(title)"
        XCTAssertTrue(app.staticTexts["Your day is open"].exists)
        checkToday("01-empty")
        app.textFields["Add task"].tap()
        XCTAssertTrue(waitUntil { !app.buttons["Open Today"].exists })
        app.typeText(title)
        button(app, "Add task").tap()
        let complete = button(app, action, timeout: 10)
        XCTAssertFalse(app.staticTexts["Your day is open"].exists)
        checkToday("02-added")
        let plus = button(app, "Add task with details")
        XCTAssertEqual(complete.frame.midX, plus.frame.midX, accuracy: 1)
        let play = app.buttons["Start \(title)"].frame
        XCTAssertEqual(play.midX, app.frame.midX + 160 - 18 - 32, accuracy: 1)
        XCTAssertGreaterThanOrEqual(min(play.width, play.height), 47)
        complete.tap()
        let undo = button(app, "Undo", timeout: 10)
        XCTAssertGreaterThanOrEqual(undo.frame.height, 47)
        XCTAssertGreaterThanOrEqual(undo.frame.width, 47)
        XCTAssertTrue(app.staticTexts["All done"].exists)
        XCTAssertFalse(app.buttons[action].exists)
        checkToday("03-completed")
        undo.tap()
        _ = button(app, action, timeout: 10)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", action)).count, 1)
        XCTAssertFalse(app.staticTexts["All done"].exists || app.buttons["Undo"].exists)
        checkToday("04-undone")
    }

    @MainActor
    func testEnlargedCountUpSummaryClearance() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-enlarged", "-countUp", "-holdTimeSaved"]
        app.launch()
        let prefix = "320pt-enlarged-count-up-summary"
        button(app, "Start focus, Count up without a task", timeout: 10).tap()
        _ = expandedPause(app)
        let elapsed = NSPredicate(format: "label ENDSWITH ' elapsed' AND label != '0 seconds elapsed'")
        XCTAssertTrue(app.staticTexts.matching(elapsed).firstMatch.waitForExistence(timeout: 12))
        let end = button(app, "End session")
        let action = app.buttons["Count up"]
        end.tap()
        let saved = app.staticTexts["Time saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil { action.exists })
        let initialNotice = saved.frame
        let initialBottom = action.frame.maxY
        capture(app, "\(prefix)-01-saved")
        scrollContent(app)

        // Wait for deceleration to finish, then measure all elements in one
        // snapshot. The same notice must still occupy its original position.
        guard settledTarget(enabledButtons(app, "Count up"), fits: { $0.maxY < initialBottom }) != nil else {
            capture(app, "\(prefix)-blocked-action")
            XCTFail("Count up did not scroll into reach with Time saved present")
            return
        }
        let snapshot = try app.snapshot()
        capture(app, "\(prefix)-02-scrolled")
        func flatten(_ node: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
            [node] + node.children.flatMap { flatten($0) }
        }
        let nodes = flatten(snapshot)
        func unique(_ type: XCUIElement.ElementType, _ label: String) throws -> CGRect {
            let matches = nodes.filter { $0.elementType == type && $0.label == label }
            XCTAssertEqual(matches.count, 1, label)
            return try XCTUnwrap(matches.first).frame
        }
        let viewport = try XCTUnwrap(nodes.first { $0.elementType == .scrollView && $0.isEnabled }).frame
        XCTAssertEqual(viewport.width, 320, accuracy: 1)
        XCTAssertEqual(viewport.height, 568, accuracy: 1)
        let top = try unique(.button, "Search open tasks").maxY
        let notice = try unique(.staticText, "Time saved")
        XCTAssertEqual(notice.minY, initialNotice.minY, accuracy: 1)
        XCTAssertEqual(notice.maxY, initialNotice.maxY, accuracy: 1)
        let entry = try XCTUnwrap(nodes.first { $0.identifier == "capture.entry" }).frame
        let summaries = nodes.filter { $0.elementType == .staticText && $0.label.hasSuffix(" focused today") }
        XCTAssertEqual(summaries.count, 1)
        let summary = try XCTUnwrap(summaries.first).frame
        let countUp = try unique(.button, "Count up")
        // The notice label is centered in a minimum 48pt surface. The capture
        // row has its own 8pt top inset immediately below that surface.
        let noticeTop = notice.midY - max(48, notice.height) / 2
        XCTAssertTrue(viewport.contains(summary) && viewport.contains(countUp))
        XCTAssertLessThanOrEqual(notice.maxY, entry.minY - 7)
        XCTAssertGreaterThanOrEqual(summary.minY, top)
        XCTAssertGreaterThan(summary.height, 48, "The entire enlarged summary should occupy both lines")
        XCTAssertLessThanOrEqual(summary.maxY, countUp.minY)
        XCTAssertGreaterThanOrEqual(countUp.height, 47)
        XCTAssertLessThan(countUp.maxY, initialBottom)
        XCTAssertLessThanOrEqual(countUp.maxY, noticeTop - 12)
        XCTAssertLessThanOrEqual(countUp.maxY, entry.minY - 8)
        XCTAssertTrue(action.isHittable)
    }

    @MainActor
    func testEnlargedPausedPreparation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-enlarged")
        app.launch()
        button(app, "Start focus, 45 min without a task", timeout: 10).tap()
        // Pause inside the real five-second lead-in, before taking attachments.
        // Only the expanded player's Pause lives inside the scroll view.
        let pauses = app.scrollViews.buttons.matching(NSPredicate(format: "label == 'Pause' AND isEnabled == YES"))
        guard let pause = settledTarget(pauses) else {
            capture(app, "missing-expanded-preparation-pause")
            XCTFail("No hittable expanded Pause during preparation")
            return
        }
        pause.tap()
        _ = button(app, "Resume")
        let phase = app.staticTexts["Paused before focus"]
        XCTAssertTrue(phase.waitForExistence(timeout: 3))
        capture(app, "320pt-enlarged-preparation-paused")
        checkPlayerTree(app, expanded: true, paused: true)
        button(app, "Timer options").tap()
        button(app, "Hide time").tap()
        _ = button(app, "Resume")
        XCTAssertTrue(phase.exists)
        let clock = NSPredicate(format: "label CONTAINS ' remaining' OR label CONTAINS ' elapsed'")
        XCTAssertEqual(app.descendants(matching: .any).matching(clock).count, 0)
        capture(app, "320pt-enlarged-preparation-hidden")
        button(app, "Back to plan").tap()
        XCTAssertTrue(button(app, "Open Today").isSelected)
        XCTAssertFalse(app.buttons["Back to plan"].exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'Paused before focus'")).count, 1)
        XCTAssertEqual(app.descendants(matching: .any).matching(clock).count, 0)
        capture(app, "320pt-enlarged-preparation-compact-hidden")
        button(app, "Timer options").tap()
        button(app, "Show time").tap()
        _ = button(app, "Resume")
        XCTAssertTrue(waitUntil { app.staticTexts.matching(clock).count == 1 })
        checkPlayerTree(app, expanded: false, paused: true)
        button(app, "End session").tap()
        _ = button(app, "Start focus, 45 min without a task")
    }

    @MainActor
    func testEnlargedDestinations() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-enlarged", "-countUp"]
        app.launch()
        let prefix = "320pt-enlarged"
        func checkCapture(_ label: String, stage: String, selectedDate: Bool = false) {
            if selectedDate {
                _ = checkEntry(app, field: label)
                XCTAssertFalse(app.buttons["Focus duration"].exists)
                XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start focus,'")).count, 0)
            } else {
                checkShortcutTargets(app, startLabel: "Start focus, Count up without a task", field: label)
            }
            capture(app, "\(prefix)-\(stage)")
            for shortcut in ["Back", "Toggle Month View", "Start focus"] {
                XCTAssertFalse(app.buttons[shortcut].exists, "Hidden keyboard command exposed: \(shortcut)")
            }
            if label != "Add task" {
                let headings = app.staticTexts.matching(NSPredicate(format: "label == 'Today'"))
                let fieldTop = app.textFields[label].frame.minY
                XCTAssertFalse(headings.allElementsBoundByIndex.contains { $0.frame.minY < fieldTop })
            }
        }
        func checkReachable(_ item: XCUIElement, field: String, stage: String) {
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            let entry = app.otherElements["capture.entry"]
            XCTAssertTrue(entry.exists && entry.frame.contains(app.textFields[field].frame))
            let footer = entry.frame.minY - 8
            let top = button(app, "Search open tasks").frame.maxY
            let scroll = item.frame.maxY > footer
            if scroll { scrollContent(app) }
            var previous: CGRect?
            XCTAssertTrue(waitUntil {
                let frame = item.frame
                defer { previous = frame }
                return frame == previous && frame.minY >= top && frame.maxY <= footer && item.isHittable
            }, "Entire \(item.label) must be reachable between the bars")
            if scroll { capture(app, "\(prefix)-\(stage)-scrolled") }
        }
        checkCapture("Add task", stage: "01-today-empty-clock")
        let heading = app.staticTexts.matching(NSPredicate(format: "label == %@ AND isEnabled == YES", "Your day is open")).firstMatch
        XCTAssertTrue(heading.exists)
        XCTAssertGreaterThan(heading.frame.height, 70, "Enlarged empty heading needs both lines")
        let search = button(app, "Search open tasks")
        let more = button(app, "More options")
        XCTAssertEqual(search.frame.midY, more.frame.midY, accuracy: 1)
        let today = app.staticTexts.matching(NSPredicate(format: "label == %@ AND isEnabled == YES", "Today"))
            .allElementsBoundByIndex.min { $0.frame.minY < $1.frame.minY }
        XCTAssertNotNil(today)
        if let today, today.frame.width + 8 <= search.frame.minX - today.frame.minX {
            XCTAssertEqual(today.frame.midY, search.frame.midY, accuracy: 2, "Title fits beside Search and More")
        }
        checkReachable(app.buttons["Count up"], field: "Add task", stage: "01-today")
        button(app, "Open Inbox").tap()
        checkCapture("Add to Inbox", stage: "02-inbox")
        checkReachable(app.staticTexts["Keep tasks here until you’re ready to pick a day."],
                       field: "Add to Inbox", stage: "02-inbox")
        button(app, "Open Upcoming").tap()
        checkCapture("Add to tomorrow", stage: "03-upcoming")
        let calendar = Calendar.current
        let now = Date.now
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        func checkCalendar(_ anchor: Date, selected: Bool) {
            let month = anchor.formatted(.dateTime.month(.wide).year())
            let day = anchor.formatted(date: .complete, time: .omitted)
            let heading = button(app, month)
            XCTAssertEqual(heading.value as? String, "Week")
            for name in [month, day, "Previous week", "Next week"] {
                XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", name)).count, 1, name)
            }
            XCTAssertEqual(button(app, day).isSelected, selected)
            XCTAssertLessThanOrEqual(heading.frame.maxX, button(app, "Previous week").frame.minX)
        }
        func checkPicker(_ anchor: Date) {
            let month = anchor.formatted(.dateTime.month(.wide).year())
            let heading = button(app, month)
            XCTAssertEqual(heading.value as? String, "Month")
            XCTAssertLessThanOrEqual(heading.frame.maxX, button(app, "Previous month").frame.minX)
            _ = button(app, "Next month")
            checkOverviewHidden(app, stage: "\(prefix)-03-upcoming-picker")
            XCTAssertFalse(app.buttons["Next week"].exists)
            XCTAssertFalse(app.buttons["All upcoming"].exists)
            XCTAssertTrue(app.textFields["Add to tomorrow"].exists)
            let names = monthLabels(containing: anchor)
            let days = app.buttons.matching(NSPredicate(format: "label IN %@", names as NSArray))
            XCTAssertEqual(days.count, 42)
            let selected = tomorrow.formatted(date: .complete, time: .omitted)
            XCTAssertEqual(days.matching(NSPredicate(format: "isSelected == YES")).count, names.contains(selected) ? 1 : 0)
        }
        func select(_ date: Date, stage: String) -> String {
            let day = date.formatted(date: .complete, time: .omitted)
            button(app, day).tap()
            let stamp = calendar.isDate(date, equalTo: now, toGranularity: .year)
                ? date.formatted(.dateTime.month().day()) : date.formatted(.dateTime.month().day().year())
            let label = "Add to \(stamp)"
            checkCapture(label, stage: stage, selectedDate: true)
            checkOverviewHidden(app, stage: "\(prefix)-\(stage)")
            checkCalendar(date, selected: true)
            XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", day)).count, 1)
            return label
        }
        checkOverviewHidden(app, stage: "\(prefix)-03-upcoming-week")
        checkCalendar(tomorrow, selected: true)
        let monthName = tomorrow.formatted(.dateTime.month(.wide).year())
        let names = monthLabels(containing: tomorrow)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label IN %@", names as NSArray)).count, 7)
        button(app, monthName).tap()
        checkPicker(tomorrow)
        capture(app, "\(prefix)-03-upcoming-picker")
        button(app, "Next month").tap()
        checkPicker(calendar.date(byAdding: .month, value: 1, to: tomorrow)!)
        button(app, "Previous month").tap()
        checkPicker(tomorrow)
        button(app, monthName).tap()
        checkCalendar(tomorrow, selected: true)
        checkOverviewHidden(app, stage: "\(prefix)-03-week-picker")
        button(app, "Next week").tap()
        checkCalendar(calendar.date(byAdding: .day, value: 7, to: tomorrow)!, selected: false)
        XCTAssertTrue(app.textFields["Add to tomorrow"].exists)
        button(app, "Previous week").tap()
        checkCalendar(tomorrow, selected: true)
        var field = select(tomorrow, stage: "04-upcoming-selected-date")
        // Select a spillover day when this week spans two months. The heading
        // follows the selected month; a January prompt also needs the new year.
        if let boundary = calendar.dateInterval(of: .month, for: tomorrow)?.end,
           let week = calendar.dateInterval(of: .weekOfYear, for: tomorrow), boundary < week.end {
            field = select(boundary, stage: "04-upcoming-next-month")
        }
        checkReachable(app.staticTexts["No tasks scheduled"], field: field, stage: "04-selected-date")
        button(app, "Open Progress").tap()
        _ = button(app, "Previous week")
        XCTAssertTrue(button(app, "Open Progress").isSelected)
        capture(app, "\(prefix)-05-progress")
        XCTAssertFalse(app.buttons["Focus duration"].exists)
        XCTAssertFalse(app.otherElements["capture.entry"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Previous week'")).count, 1)
        button(app, "Open Today").tap()
        checkCapture("Add task", stage: "06-today-restored")
    }

    @MainActor
    func testPreferredMenuStart() {
        checkMenu("Start 45 min", minutes: 45, name: "preferred-45min")
    }

    @MainActor
    func testFiveMinutesFromEnlargedUpcoming() {
        checkMenu("Start 5 minutes", minutes: 5, name: "five-minutes", enlarged: true)
    }

    @MainActor
    func testCountUpFromEnlargedUpcoming() {
        checkMenu("Count up", minutes: 0, name: "count-up", enlarged: true)
    }

    @MainActor
    func testCustomDurationAndCancellation() {
        checkMenu("Choose task or duration…", minutes: 40, name: "custom-40min", custom: true)
    }

    @MainActor
    private func checkCompactNavigation(_ app: XCUIApplication, prefix: String, readout: XCUIElementQuery) {
        let paused = readout.firstMatch.label
        let inbox = app.buttons["Open Inbox"]
        for (destination, previous) in [("Today", "Upcoming"), ("Upcoming", "Today")] {
            let name = "\(prefix)-09-compact-\(destination)"
            let label = "Open \(destination)"
            button(app, label).tap()
            let selected = enabledButtons(app, label).matching(NSPredicate(format: "isSelected == YES"))
            let prior = app.buttons["Open \(previous)"]
            // Selection changes before the dock finishes moving. XCTest can
            // fail an isHittable query during that resize. Wait for the old
            // tab to reach the same idle width as Inbox before probing hits.
            guard waitUntil({
                guard prior.exists, inbox.exists else { return false }
                let idleWidth = inbox.frame.width
                return idleWidth >= 47 && abs(prior.frame.width - idleWidth) <= 1
            }), settledTarget(selected) != nil,
                  prior.exists, !prior.isSelected,
                  waitUntil({ app.buttons["Previous week"].exists == (destination == "Upcoming") }),
                  !app.buttons["Back to plan"].exists,
                  readout.count == 1, readout.firstMatch.label == paused else {
                captureFailure(app, "\(name)-failed")
                XCTFail("Expected \(destination) with the same paused compact timer")
                return
            }
            if destination == "Upcoming" {
                _ = button(app, "Previous week")
                checkOverviewHidden(app, stage: name)
            }
            _ = button(app, "Resume")
            capture(app, name)
        }
    }

    @MainActor
    private func checkCompactUpcomingClearance(_ app: XCUIApplication, prefix: String, readout: XCUIElementQuery) {
        let name = "\(prefix)-09-compact-Upcoming-scrolled"
        let labels = app.staticTexts.matching(NSPredicate(format: "label == 'No tasks scheduled'"))
        XCTAssertEqual(labels.count, 1)
        let before = labels.firstMatch.frame
        let paused = readout.firstMatch.label

        let viewport = app.scrollViews.matching(NSPredicate(format: "isEnabled == YES")).firstMatch.frame
        let headerBottom = button(app, "Search open tasks").frame.maxY
        // The readout starts 7pt inside the compact card. Leave another
        // 16pt above the card so both lines clear the filtered footer.
        let playerTop = readout.firstMatch.frame.minY - 7
        let needsScroll = before.maxY > playerTop - 16
        if needsScroll { scrollContent(app) }
        guard let label = settledTarget(labels, fits: { frame in
            viewport.contains(frame) && frame.minY >= headerBottom + 12 &&
                frame.maxY <= playerTop - 16 && (!needsScroll || frame.minY < before.minY)
        }) else {
            captureFailure(app, "\(name)-obstructed")
            XCTFail("The empty day must scroll fully above the paused player (top: \(playerTop))")
            return
        }
        capture(app, name)
        XCTAssertEqual(viewport.width, 320, accuracy: 1)
        XCTAssertEqual(viewport.height, 568, accuracy: 1)
        XCTAssertEqual(labels.count, 1)
        XCTAssertGreaterThan(label.frame.height, 20, "Expected enlarged metadata")
        XCTAssertEqual(label.frame.height, before.height, accuracy: 1)
        XCTAssertEqual(label.frame.width, before.width, accuracy: 1)
        XCTAssertEqual(readout.firstMatch.label, paused)
        XCTAssertTrue(app.buttons["Open Upcoming"].isSelected)
    }

    @MainActor
    private func checkLastWeekAbovePlayer(_ app: XCUIApplication, prefix: String, readout: XCUIElementQuery) {
        let paused = readout.firstMatch.label
        let resume = button(app, "Resume").frame
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        let labels = monthLabels(containing: tomorrow)
        let last = labels.last!
        button(app, "Open Upcoming").tap()
        button(app, tomorrow.formatted(.dateTime.month(.wide).year())).tap()
        _ = button(app, "Next month")
        checkOverviewHidden(app, stage: "\(prefix)-09-picker-month")
        let viewport = app.scrollViews.matching(NSPredicate(format: "isEnabled == YES")).firstMatch.frame
        XCTAssertEqual(viewport.width, 320, accuracy: 1)
        XCTAssertEqual(viewport.height, 568, accuracy: 1)
        let top = button(app, "Search open tasks").frame.maxY + 12
        let bottom = readout.firstMatch.frame.minY - 7 - 16
        let cells = app.buttons.matching(NSPredicate(format: "label IN %@", labels as NSArray))
        XCTAssertEqual(cells.count, 42)
        let finalCell = app.buttons[last]
        XCTAssertGreaterThan(finalCell.frame.maxY, bottom)
        capture(app, "\(prefix)-09-picker-month")

        // Keep the drag entirely between the fixed controls; a swipe starting
        // near the bottom of the scroll view would lift the player instead.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        let start = edge.withOffset(CGVector(dx: 0, dy: bottom - app.frame.minY))
        let end = edge.withOffset(CGVector(dx: 0, dy: top - app.frame.minY))
        for _ in 0..<3 {
            start.press(forDuration: 0.05, thenDragTo: end)
            XCTAssertEqual(cells.count, 42, "Scrolling must leave the month expanded")
            if finalCell.isHittable && finalCell.frame.maxY <= bottom { break }
        }
        let target = button(app, last, fits: { $0.minY >= top && $0.maxY <= bottom })
        for name in labels.suffix(7) {
            let cell = app.buttons[name]
            XCTAssertTrue(cell.isHittable)
            XCTAssertEqual(cell.frame.midY, target.frame.midY, accuracy: 1)
        }
        XCTAssertEqual(readout.firstMatch.label, paused)
        XCTAssertEqual(button(app, "Resume").frame, resume)
        capture(app, "\(prefix)-09-picker-last-week")
        target.tap()

        _ = button(app, "Next week")
        checkOverviewHidden(app, stage: "\(prefix)-09-last-week-selected")
        let date = app.staticTexts[last]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[last].isSelected)
        XCTAssertTrue(app.buttons["Next week"].exists)
        if date.frame.maxY > bottom { scrollContent(app) }
        XCTAssertTrue(waitUntil { date.frame.minY >= top && date.frame.maxY <= bottom && date.isHittable })
        XCTAssertEqual(readout.firstMatch.label, paused)
        XCTAssertEqual(button(app, "Resume").frame, resume)
        XCTAssertFalse(app.buttons["Back to plan"].exists)
        capture(app, "\(prefix)-09-last-week-selected")
        button(app, "Open Upcoming").tap()
        let restored = button(app, tomorrow.formatted(date: .complete, time: .omitted))
        XCTAssertTrue(restored.isSelected)
        XCTAssertTrue(app.buttons["Next week"].exists)
        XCTAssertEqual(readout.firstMatch.label, paused)
    }

    @MainActor
    private func checkFiveMinuteCaption(_ app: XCUIApplication, paused: Bool) -> CGFloat {
        let elements = app.descendants(matching: .any)
        let projection = elements.matching(NSPredicate(format: "label BEGINSWITH '5 min break at '"))
        let duration = elements.matching(NSPredicate(format: "label == '5 min focus'"))
        let detail = (paused ? duration : projection).firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual((paused ? projection : duration).count, 0, "The sizing caption must stay inaccessible")
        let digits = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' remaining'")).firstMatch
        let bottom = digits.frame.maxY
        // The decorative rail is hidden from accessibility. Its 3pt track
        // and two 6pt gaps must fit between the clock and the caption.
        XCTAssertGreaterThanOrEqual(detail.frame.minY - bottom, 14)
        return bottom
    }

    @MainActor
    private func checkMenu(_ choice: String, minutes: Int, name: String, enlarged: Bool = false, custom: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        if enlarged { app.launchArguments.append("-enlarged") }
        app.launch()
        let prefix = "320pt-upcoming-\(enlarged ? "enlarged" : "default")-menu-\(name)"
        let startLabel = "Start focus, 45 min without a task"
        let field = "Add to tomorrow"
        button(app, "Open Upcoming", timeout: 10).tap()
        let opener = checkShortcutTargets(app, startLabel: startLabel, field: field)
        let upcoming = button(app, "Open Upcoming")
        capture(app, "\(prefix)-01-clock")
        XCTAssertTrue(upcoming.isSelected)
        XCTAssertGreaterThanOrEqual(upcoming.frame.width, 47)
        XCTAssertGreaterThanOrEqual(upcoming.frame.height, 47)
        XCTAssertLessThanOrEqual(abs(upcoming.frame.midX - app.frame.midX) + upcoming.frame.width / 2, 161)

        func choose(_ stage: String) {
            button(app, "Focus duration").tap()
            let option = button(app, choice)
            capture(app, "\(prefix)-\(stage)")
            XCTAssertFalse(app.buttons["Pause"].exists)
            option.tap()
        }
        choose("02-menu")
        if custom {
            let center = app.frame.midX
            let cancel = button(app, "Cancel", fits: { $0.minX > center && $0.height >= 47 })
            let minutesField = app.textFields["Focus minutes"]
            XCTAssertTrue(minutesField.waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Cancel'")).count, 1)
            capture(app, "\(prefix)-03-duration")
            XCTAssertEqual(cancel.identifier, "duration.cancel")
            XCTAssertGreaterThan(cancel.frame.minX, app.frame.midX)
            XCTAssertGreaterThanOrEqual(cancel.frame.width, 47)
            XCTAssertGreaterThanOrEqual(cancel.frame.height, 47)
            cancel.tap()
            // An enabled-only query disappears as soon as dismissal begins.
            // Wait for the actual sheet controls to leave the unfiltered tree.
            guard waitUntil({
                !app.buttons["duration.cancel"].exists && !app.buttons["Cancel"].exists &&
                !minutesField.exists && !app.buttons["Subtract 5 minutes"].exists
            }) else {
                capture(app, "\(prefix)-cancel-failed")
                XCTFail("Cancel did not dismiss the duration sheet")
                return
            }
            let restored = checkShortcutTargets(app, startLabel: startLabel, field: field)
            XCTAssertEqual(restored.midX, opener.midX, accuracy: 1)
            XCTAssertEqual(restored.midY, opener.midY, accuracy: 1)
            XCTAssertTrue(button(app, "Open Upcoming").isSelected)
            XCTAssertFalse(app.buttons["Pause"].exists || app.buttons["Back to plan"].exists)
            capture(app, "\(prefix)-04-cancelled")
            choose("05-menu-reopened")
            button(app, "Subtract 5 minutes").tap()
            XCTAssertEqual(button(app, "Subtract 5 minutes").value as? String, "40 minutes")
            capture(app, "\(prefix)-06-configured")
            button(app, "Start focus").tap()
        }

        _ = expandedPause(app)
        let clock = minutes == 0 ? NSPredicate(format: "isEnabled == YES AND label ENDSWITH %@", " elapsed")
            : NSPredicate(format: "isEnabled == YES AND label BEGINSWITH %@ AND label ENDSWITH %@", "\(minutes - 1) minutes", " remaining")
        XCTAssertTrue(app.staticTexts.matching(clock).firstMatch.waitForExistence(timeout: 12))
        capture(app, "\(prefix)-07-timer-running")
        checkPlayerTree(app, expanded: true, paused: false)
        checkExpandedActions(app, stage: "\(prefix)-07-running", paused: false)
        let runningBottom = minutes == 5 ? checkFiveMinuteCaption(app, paused: false) : nil
        button(app, "Pause").tap()
        _ = button(app, "Resume")
        capture(app, "\(prefix)-08-timer-paused")
        checkPlayerTree(app, expanded: true, paused: true)
        checkExpandedActions(app, stage: "\(prefix)-08-paused", paused: true)
        if let runningBottom {
            XCTAssertEqual(checkFiveMinuteCaption(app, paused: true), runningBottom, accuracy: 1)
            button(app, "Resume").tap()
            _ = button(app, "Pause")
            capture(app, "\(prefix)-08-resumed")
            XCTAssertEqual(checkFiveMinuteCaption(app, paused: false), runningBottom, accuracy: 1)
            button(app, "Pause").tap()
            _ = button(app, "Resume")
        }
        button(app, "Back to plan").tap()
        XCTAssertTrue(button(app, "Open Upcoming").isSelected)
        _ = button(app, "Resume")
        XCTAssertFalse(app.buttons[startLabel].exists || app.buttons["Back to plan"].exists)
        capture(app, "\(prefix)-09-compact-paused")
        checkPlayerTree(app, expanded: false, paused: true)
        if minutes == 5 {
            let readout = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' remaining'"))
            XCTAssertEqual(readout.count, 1)
            checkCompactNavigation(app, prefix: prefix, readout: readout)
            checkCompactUpcomingClearance(app, prefix: prefix, readout: readout)
            checkLastWeekAbovePlayer(app, prefix: prefix, readout: readout)
            guard let compact = settledTarget(readout) else {
                captureFailure(app, "\(prefix)-09-blocked-readout")
                XCTFail("Compact readout is not hittable")
                return
            }
            compact.tap()
            _ = button(app, "Back to plan")
            checkPlayerTree(app, expanded: true, paused: true)
            checkExpandedActions(app, stage: "\(prefix)-09-reopened", paused: true)
            capture(app, "\(prefix)-09-reopened")
        }
        button(app, "End session").tap()
        checkShortcutTargets(app, startLabel: startLabel, field: field)
        XCTAssertTrue(button(app, "Open Upcoming").isSelected)
        capture(app, "\(prefix)-10-restored")
        for label in ["Pause", "Resume", "End session"] {
            XCTAssertFalse(app.buttons[label].exists)
        }
    }

    @MainActor
    private func checkShortcut(enlarged: Bool, countUp: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        if enlarged { app.launchArguments.append("-enlarged") }
        if countUp { app.launchArguments.append("-countUp") }
        app.launch()
        let preference = countUp ? "Count up" : "45 min"
        let prefix = "320pt-today-\(enlarged ? "enlarged" : "default")-direct-\(countUp ? "count-up" : "45min")"
        let startLabel = "Start focus, \(preference) without a task"
        checkShortcutTargets(app, startLabel: startLabel, field: "Add task")
        let option = app.buttons["Start 5 minutes"]
        let pause = app.buttons["Pause"]
        capture(app, "\(prefix)-01-clock")

        // Dragging off the clock must cancel. Dismissing the menu by
        // touching outside it must leave the same two actions available.
        let outside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18))
        button(app, startLabel).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: outside)
        XCTAssertFalse(pause.waitForExistence(timeout: 1))
        XCTAssertFalse(option.exists)
        button(app, "Focus duration").tap()
        _ = button(app, "Start 5 minutes", timeout: 3)
        _ = button(app, "Start \(preference)")
        capture(app, "\(prefix)-02-menu")
        XCTAssertFalse(pause.exists)
        outside.tap()
        XCTAssertTrue(waitUntil { !option.exists })
        XCTAssertFalse(pause.waitForExistence(timeout: 1))
        _ = button(app, "Focus duration")
        capture(app, "\(prefix)-03-cancelled")

        button(app, startLabel).tap()
        _ = expandedPause(app)
        XCTAssertFalse(option.exists)
        let clock = NSPredicate(format: "isEnabled == YES AND label CONTAINS %@", countUp ? "elapsed" : "44 minutes")
        // The preferred countdown starts after a five-second preparation.
        XCTAssertTrue(app.staticTexts.matching(clock).firstMatch.waitForExistence(timeout: 12))
        capture(app, "\(prefix)-04-timer-running")
        checkPlayerTree(app, expanded: true, paused: false)
        checkExpandedActions(app, stage: "\(prefix)-04-running", paused: false)
        button(app, "End session").tap()
        checkShortcutTargets(app, startLabel: startLabel, field: "Add task")
        XCTAssertFalse(app.buttons["Back to plan"].exists || pause.exists || app.buttons["End session"].exists)
        capture(app, "\(prefix)-05-restored")
    }
}
