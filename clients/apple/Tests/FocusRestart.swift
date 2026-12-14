#if FOCUS_SMOKE_TEST
    import AppKit
    import SwiftUI

    // Run in the actual SwiftUI window with the menu bar item installed. A timeout in the
    // parent process also detects a main thread that can no longer service its own timers.
    @MainActor
    func checkFocusRestart(_ store: Store, expanded: Binding<Bool>, status: PlanStatus) async {
        func waitFor(_ condition: () -> Bool) async {
            let deadline = Date().addingTimeInterval(5)
            while !condition() && Date() < deadline {
                try! await Task.sleep(for: .milliseconds(50))
            }
            precondition(condition(), "Focus operation failed: \(store.error)")
        }
        func checkButton() {
            guard !PlanStatus.needsLegacyMenu else { return }
            guard let button = status.item?.button else { preconditionFailure("Missing menu bar timer") }
            if store.plan.session == nil {
                precondition(button.image != nil && button.title.isEmpty)
            } else {
                precondition(button.image == nil && button.title == store.menuClock.label)
            }
        }
        await waitFor { store.plan.serial > 0 && (PlanStatus.needsLegacyMenu || status.item != nil) }
        precondition(TimerStyle.clockText(3599) == "59:59")
        precondition(TimerStyle.clockText(3600) == "1:00:00")
        precondition(TimerStyle.clockText(86400) == "24:00:00")
        let restarting = ProcessInfo.processInfo.arguments.contains("--restart")
        if !restarting {
            checkButton()
            store.save(Item(title: "First task", day: Date.now.day)) {}
            await waitFor { store.plan.tasks.count == 1 }
            store.act("start", store.plan.tasks[0])
        }
        await waitFor { store.plan.session != nil }
        let id = store.plan.session!.id
        precondition(store.plan.tasks.count == 1 && store.plan.session?.pause == nil)
        let initial = store.menuClock.label
        precondition(store.menuClock.remaining > 0)
        checkButton()
        var planWindow: NSWindow?
        if !restarting {
            NSApp.activate(ignoringOtherApps: true)
            await waitFor { NSApp.keyWindow != nil }
            planWindow = NSApp.keyWindow
            expanded.wrappedValue = true
            await waitFor { planWindow?.styleMask.contains(.fullScreen) == true }
        }
        try! await Task.sleep(for: .seconds(3))
        if planWindow != nil && ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26 {
            precondition(status.item == nil)
        }
        precondition(store.menuClock.label != initial)
        store.send("pause", ["target": id])
        await waitFor { store.plan.session?.pause != nil }
        let paused = store.menuClock.label
        let frozen = store.menuClock.remaining
        precondition(paused == TimerStyle.clockText(store.plan.session!.frozen!))
        try! await Task.sleep(for: .milliseconds(1300))
        precondition(store.menuClock.label == paused && store.menuClock.remaining == frozen)
        if let planWindow {
            expanded.wrappedValue = false
            await waitFor { !planWindow.styleMask.contains(.fullScreen) }
            // The style mask changes before the fullscreen snapshot is removed.
            try! await Task.sleep(for: .seconds(1))
            await waitFor { planWindow.isKeyWindow && planWindow.occlusionState.contains(.visible) }
            precondition(store.plan.session?.pause != nil && store.menuClock.label == paused)
            checkButton()
        }
        store.send("resume", ["target": id])
        await waitFor { store.plan.session?.id == id && store.plan.session?.pause == nil }
        if let planWindow {
            var previous = paused
            for _ in 0..<6 {
                await waitFor { store.menuClock.label != previous }
                checkButton()
                previous = store.menuClock.label
                precondition(planWindow.occlusionState.contains(.visible), "Fullscreen overlay obscured the resumed timer")
            }
            print("Menu button matched the first six resumed ticks")
        }
        if restarting {
            store.act("done", store.plan.tasks[0])
            await waitFor { store.plan.session == nil && store.notice?.undo != nil }
            checkButton()
            store.act("done", store.notice!.undo!)
            await waitFor { !store.plan.tasks[0].done }
            let draft = Draft()
            draft.title = "DSA"
            draft.minutes = 60
            draft.recurrence = "daily"
            let start = Calendar.current.date(byAdding: .day, value: 1, to: Date.now)!
            let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: start)!.day
            var task = draft.task(on: start.day)
            task.moveToInbox()
            precondition(task.repeat == "none" && task.day.isEmpty)
            task.setRepeat("daily", defaultDay: start.day)
            store.save(task) { draft.clearTask() }
            await waitFor { draft.title.isEmpty && store.plan.tasks.count == 2 }
            let saved = store.plan.tasks.first { $0.title == "DSA" }!
            precondition(saved.day == start.day && saved.minutes == 60 && draft.recurrence == "none")
            store.act("done", saved)
            await waitFor { store.plan.tasks.contains { $0.id == saved.id && $0.day == nextDay && !$0.done } }
            await waitFor { store.notice?.undo?.id == saved.id && store.notice?.destination == nextDay }
            store.act("undoRepeat", store.notice!.undo!)
            await waitFor { store.plan.tasks.contains { $0.id == saved.id && $0.day == start.day && !$0.done } }
        }
        print(restarting ? "Restored focus, paused, resumed, finished and reopened" : "Started first task")
        exit(0)
    }
#endif
