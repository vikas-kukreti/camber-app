#if FOCUS_SMOKE_TEST
    import Foundation

    // Run in the actual SwiftUI window with the menu bar item installed. A timeout in the
    // parent process also detects a main thread that can no longer service its own timers.
    @MainActor
    func checkFocusRestart(_ store: Store) async {
        func waitFor(_ condition: () -> Bool) async {
            let deadline = Date().addingTimeInterval(5)
            while !condition() && Date() < deadline {
                try! await Task.sleep(for: .milliseconds(50))
            }
            precondition(condition(), "Focus operation failed: \(store.error)")
        }
        await waitFor { store.plan.serial > 0 }
        precondition(TimerStyle.clockText(3599) == "59:59")
        precondition(TimerStyle.clockText(3600) == "1:00:00")
        precondition(TimerStyle.clockText(86400) == "24:00:00")
        let restarting = ProcessInfo.processInfo.arguments.contains("--restart")
        if !restarting {
            store.save(Item(title: "First task", day: Date.now.day)) {}
            await waitFor { store.plan.tasks.count == 1 }
            store.act("start", store.plan.tasks[0])
        }
        await waitFor { store.plan.session != nil }
        let id = store.plan.session!.id
        precondition(store.plan.tasks.count == 1 && store.plan.session?.pause == nil)
        let initial = store.menuClock.label
        precondition(!initial.isEmpty)
        try! await Task.sleep(for: .seconds(3))
        precondition(store.menuClock.label != initial)
        store.send("pause", ["target": id])
        await waitFor { store.plan.session?.pause != nil }
        let paused = store.menuClock.label
        try! await Task.sleep(for: .milliseconds(1300))
        precondition(store.menuClock.label == paused)
        store.send("resume", ["target": id])
        await waitFor { store.plan.session?.id == id && store.plan.session?.pause == nil }
        if restarting {
            store.act("done", store.plan.tasks[0])
            await waitFor { store.plan.session == nil && store.notice?.undo != nil }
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
