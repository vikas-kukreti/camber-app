#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

// Register one shortcut, without intercepting keyboard events or requiring
// Accessibility permission. The panel also works when the plan is closed.
@MainActor
final class QuickPanel: NSObject, ObservableObject {
    private var shortcut: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private weak var store: Store?
    private var panel: Panel?
    @Published private(set) var enabled = false
    @Published private(set) var conflict = false
    private static let preference = "quickInboxShortcut"

    func attach(_ store: Store) {
        self.store = store
        if UserDefaults.standard.bool(forKey: Self.preference) { setEnabled(true) }
    }

    func setEnabled(_ value: Bool) {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        shortcut = nil
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        if value {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID(signature: 0, id: 0)
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, numericCast(MemoryLayout<EventHotKeyID>.size), nil, &key) == noErr,
                      key.signature == 0x434D4252 && key.id == 1 else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated { Unmanaged<QuickPanel>.fromOpaque(context).takeUnretainedValue().show() }
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
            if installed == noErr {
                RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(cmdKey | optionKey), EventHotKeyID(signature: 0x434D4252, id: 1),
                                    GetApplicationEventTarget(), 0, &shortcut)
            }
        }
        enabled = shortcut != nil
        conflict = value && !enabled
        UserDefaults.standard.set(enabled, forKey: Self.preference)
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func resignKey() {
            super.resignKey()
            orderOut(nil)
        }
    }

    func show() {
        guard let store, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        if panel == nil {
            let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            let view = InboxCapture(store: store) { [weak panel] in panel?.orderOut(nil) }
                .frame(width: 440, height: 156).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            panel.contentView = NSHostingView(rootView: view)
            self.panel = panel
        }
        let area = screen.visibleFrame
        panel?.setFrame(NSRect(x: area.midX - 220, y: area.midY + 10, width: 440, height: 156), display: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}

struct QuickShortcutSetting: View {
    @ObservedObject var panel: QuickPanel
    var body: some View {
        Toggle("Capture to Inbox from any app (⌥⌘N)", isOn: Binding(get: { panel.enabled }, set: panel.setEnabled))
        if panel.conflict { Text("Shortcut unavailable. Check other apps for ⌥⌘N.").foregroundStyle(.secondary) }
    }
}
#endif
