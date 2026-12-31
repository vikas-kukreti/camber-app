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
            } else if key.hasPrefix("note") {
                item.resumeNote = (1...24).map { "Line " + String($0) + ": review draft" }.joined(separator: "\\n")
                let now = Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset
                let session = Session(id: "test", title: item.title, task: item.id, start: now - 80000, end: now + 150000, pause: now, resting: false, preparing: false, countdown: true, rest: 5)
                store.displayFixtureSession(session)
                store.timerSheet = .note(item, session)
            } else {
                store.choosingDuration = true
            }
            try? await Task.sleep(for: .milliseconds(key.hasPrefix("correct") ? 4000 : 2500))
            if key.hasSuffix("top") || key.hasSuffix("mid") || key.hasSuffix("end") {
                func scroll(_ view: UIView) {
                    if let list = view as? UIScrollView, list.bounds.height > 35,
                       list.contentSize.height + list.adjustedContentInset.top + list.adjustedContentInset.bottom > list.bounds.height {
                        let start = -list.adjustedContentInset.top
                        let end = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
                        let y = key.hasSuffix("mid") ? (start+end)/2 : (key.hasSuffix("top") ? start : end)
                        if key.hasPrefix("note"), let text = list as? UITextView {
                            let offset = key.hasSuffix("mid") ? 12 * 21 : (key.hasSuffix("top") ? 0 : text.text.utf16.count)
                            text.selectedRange = NSRange(location: min(offset,text.text.utf16.count), length: 0)
                        }
                        list.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                    }
                    for child in view.subviews { scroll(child) }
                }
                for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                    for window in scene.windows where !window.isHidden && window.windowLevel == .normal { scroll(window) }
                }
                try? await Task.sleep(for: .milliseconds(700))
            }
            try? Data("ok".utf8).write(to: URL.documentsDirectory.appending(path: "ready-" + snap))
        }
        #endif
''')
for key in ['FocusDuration(store: store, started: openStartedTimer)','LeaveOffNote(store: store, task: task, session: session, note: task.resumeNote)']:
    assert s.count(key)==1
    s=s.replace(key,key+'.modifier(NarrowSheet())')
p.write_text(s+'''
#if os(iOS)
private struct NarrowSheet: ViewModifier {
    @State private var keyboard: CGFloat = 0
    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.environment["SNAP"]?.contains("320") == true {
            content.frame(width: 320, height: max(150,568 - 60 - keyboard))
                .border(Color.secondary)
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                    if let rect = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect { keyboard = rect.height }
                }
        } else { content }
    }
}
#endif
''')
p=Path('clients/apple/App/Editor.swift')
s=p.read_text()
start='.onAppear { countUp = store.preferredMinutes == 0; select(nil) }'
assert s.count(start)==1
p.write_text(s.replace(start,start+'''
            .task {
                let key = ProcessInfo.processInfo.environment["FIXTURE"] ?? ""
                if key == "keyboard" || key.hasPrefix("correct") {
                    try? await Task.sleep(for: .milliseconds(750))
                    duration = "1441"
                    typing = true
                    if key.hasPrefix("correct") {
                        try? await Task.sleep(for: .milliseconds(1400))
                        duration = "1440"
                    }
                }
            }
'''))
