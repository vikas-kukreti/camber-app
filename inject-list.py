from pathlib import Path
p=Path('clients/apple/App/Planner.swift')
s=p.read_text()
start="    private var plan: some View {\n        planLayers\n"
assert s.count(start)==1
s=s.replace(start,start+'''        #if os(iOS)
        .task { @MainActor in
            let env = ProcessInfo.processInfo.environment
            guard let key = env["FIXTURE"], let snap = env["SNAP"] else { return }
            while store.plan.serial == 0 && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            var item = Item(id: "probe", title: "Review the project brief and send the final version to the team", day: Date.now.day, minutes: 60, repeat: "daily")
            if key == "edit" {
                editing = item
            } else if key == "note" {
                item.resumeNote = String(repeating: "Check the appendix and send the revised draft. ", count: 8)
                let now = Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset
                let session = Session(id: "test", title: item.title, task: item.id, start: now - 80000, end: now + 150000, pause: now, resting: false, preparing: false, countdown: true, rest: 5)
                store.displayFixtureSession(session)
                store.timerSheet = .note(item, session)
            } else {
                store.choosingDuration = true
            }
            try? await Task.sleep(for: .milliseconds(2500))
            try? Data("ok".utf8).write(to: URL.documentsDirectory.appending(path: "ready-" + snap))
        }
        #endif
''')
p.write_text(s)
p=Path('clients/apple/App/Editor.swift')
s=p.read_text()
start='.onAppear { countUp = store.preferredMinutes == 0; select(nil) }'
assert s.count(start)==1
p.write_text(s.replace(start,start+'''
            .task {
                if ProcessInfo.processInfo.environment["FIXTURE"] == "keyboard" {
                    try? await Task.sleep(for: .milliseconds(750))
                    duration = "1441"
                    typing = true
                }
            }
'''))
