#if os(macOS)
    import AppKit
    import SwiftUI

    /// Brief feedback on the current Space, independent of the plan window.
    @MainActor
    final class TimerPopup {
        private var panel: NSPanel?

        func update(from old: Plan, store: Store, expired: Session?) {
            let plan = store.plan
            guard old.serial > 0 else { return } // Restoring a session isn't a new start.
            guard old.session?.id != plan.session?.id || old.breakPrompt != plan.breakPrompt
                || old.session?.preparing != plan.session?.preparing else {
                if old.session?.pause != plan.session?.pause { dismiss() }
                return
            }
            dismiss()
            if let session = plan.session {
                guard !session.preparing, session.pause == nil, plan.end(session) > .now else { return }
                let title = session.resting ? Design.breakTitle : "Focus started"
                let info = plan.phaseDetail(session)
                let detail = session.resting ? info : "\(session.title) · \(info)"
                show(title, detail, session.style, session.resting ? Design.skipBreak : "Pause") { [weak store] in
                    guard let store, store.plan.session?.id == session.id else { return }
                    if session.resting { store.stop(session) }
                    else { store.send("pause", ["target": session.id]) }
                }
            } else if let previous = old.session, plan.breakPrompt != nil || (expired?.rest == 0 && !previous.resting) {
                let prompt = plan.breakPrompt
                let afterBreak = prompt != nil && !store.promptAfterFocus
                let title = afterBreak ? Design.breakComplete : "Focus complete"
                let task = plan.tasks.first { $0.id == plan.continueTask && !$0.done }
                let detail = task?.title ?? (prompt == nil ? previous.title : Design.whatsNext)
                show(title, detail, TimerStyle(paused: false, resting: afterBreak),
                     task == nil ? "Start \(Design.defaultMinutes) min" : "Continue") { [weak store] in
                    guard let store, store.plan.session == nil, store.plan.breakPrompt == prompt else { return }
                    if let task { store.act("start", task) }
                    else { store.send("free", ["minutes": Design.defaultMinutes]) }
                }
            }
        }

        private func dismiss() {
            guard let panel else { return }
            for child in panel.childWindows ?? [] {
                panel.removeChildWindow(child)
                child.orderOut(nil)
            }
            panel.orderOut(nil)
            self.panel = nil
        }

        private final class Panel: NSPanel {
            override var canBecomeKey: Bool { false }
            override var canBecomeMain: Bool { false }
        }

        private final class Host<Content: View>: NSHostingView<Content> {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }

        private func makePanel(_ frame: NSRect, content: some View) -> NSPanel {
            let panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hidesOnDeactivate = false
            panel.isExcludedFromWindowsMenu = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel.level = .statusBar
            panel.animationBehavior = .none
            let host = Host(rootView: content)
            host.sizingOptions = []
            panel.contentView = host
            return panel
        }

        private func show(_ title: String, _ detail: String, _ style: TimerStyle,
                          _ label: String, action: @escaping () -> Void) {
            let pointer = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
            let area = screen.visibleFrame
            let width = min(area.width - 24, 376)
            let frame = NSRect(x: area.midX - width / 2, y: area.maxY - 80, width: width, height: 68).integral
            let buttonWidth: CGFloat = 110
            let banner = makePanel(frame, content: Banner(title: title, detail: detail, style: style, inset: buttonWidth + 24))
            banner.hasShadow = true
            banner.ignoresMouseEvents = true
            // Only the quick action intercepts clicks. The message passes them to the app underneath.
            let hit = NSRect(x: frame.maxX - buttonWidth - 12, y: frame.midY - Design.desktopTarget / 2,
                             width: buttonWidth, height: Design.desktopTarget)
            let button = makePanel(hit, content: Button { [weak self, weak banner] in
                guard let self, let banner, self.panel === banner else { return }
                self.dismiss()
                action()
            } label: {
                Text(label).font(Design.actionLabel).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 34).background(actionFill, in: Capsule())
                    .frame(height: Design.desktopTarget)
            }.buttonStyle(Press()))
            button.hasShadow = false
            panel = banner
            banner.addChildWindow(button, ordered: .above)
            banner.orderFrontRegardless()
            button.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak banner] in
                guard let self, let banner, self.panel === banner else { return }
                self.dismiss()
            }
        }

        private struct Banner: View {
            let title: String
            let detail: String
            let style: TimerStyle
            let inset: CGFloat
            @Environment(\.colorScheme) private var scheme

            var body: some View {
                HStack(spacing: 12) {
                    Image(systemName: style.symbol).font(.title2).controlSymbol()
                        .foregroundStyle(style.signal(scheme)).frame(width: 40, height: 40)
                        .background(style.field(scheme), in: Circle()).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(Design.sectionHeading).foregroundStyle(Design.ink(scheme))
                        Text(detail).font(.subheadline).foregroundStyle(Design.muted(scheme))
                    }.lineLimit(1)
                }.padding(.leading, 14).padding(.trailing, inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
                    .accessibilityElement(children: .combine)
            }
        }
    }
#endif
