// macOS 14+: swift clients/apple/Diagnostics/MenuDismissal.swift
// With another app frontmost, open each menu and click bare wallpaper once.
// Compare with a click with no menu open. Repeat after toggling both clocks.
import AppKit
import SwiftUI

@MainActor
private final class ProbeDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    private var item: NSStatusItem?
    private var timer: Timer?
    @Published private(set) var suffix = "" {
        didSet { item?.button?.title = "AppKit" + suffix }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Toggle both clocks", action: #selector(toggleClocks), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit comparison", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApp
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item?.button?.title = "AppKit"
        item?.menu = menu
    }

    @objc func toggleClocks() {
        if let timer {
            timer.invalidate()
            self.timer = nil
            suffix = ""
        } else {
            let tick = Timer(timeInterval: 1, target: self, selector: #selector(update(_:)), userInfo: nil, repeats: true)
            timer = tick
            RunLoop.main.add(tick, forMode: .common)
            tick.fire()
        }
    }

    @objc private func update(_ timer: Timer) {
        let seconds = Int(Date.now.timeIntervalSince1970) % 3600
        suffix = String(format: " %02d:%02d", seconds / 60, seconds % 60)
    }
}

private struct ProbeLabel: View {
    @ObservedObject var probe: ProbeDelegate
    var body: some View { Text(verbatim: "SwiftUI" + probe.suffix) }
}

private struct Comparison: App {
    @NSApplicationDelegateAdaptor(ProbeDelegate.self) private var probe

    var body: some Scene {
        MenuBarExtra {
            Button("Toggle both clocks") { probe.toggleClocks() }
            Button("Quit comparison") { NSApp.terminate(nil) }
        } label: {
            ProbeLabel(probe: probe)
        }
        .menuBarExtraStyle(.menu)
    }
}

Comparison.main()
