#!/bin/bash
# Run from the checkout root on an isolated macOS Actions runner.
set -euo pipefail
umask 077
out="${RUNNER_TEMP:?}/menu-test"
mkdir -p "$out"
exec > >(tee "$out/comparison.log") 2>&1
if [[ ${GITHUB_ACTIONS:-} != true || $(uname -s) != Darwin ]]; then
    echo "INCONCLUSIVE: requires an isolated macOS Actions desktop"
    exit 0
fi
sw_vers
work=$(mktemp -d "$RUNNER_TEMP/c144-menus.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

# Instrument only the disposable copy. Report the two status buttons' own
# AppKit screen coordinates and native menu tracking, never global input.
cat > "$work/instrument.txt" <<'SWIFT'
        if CommandLine.arguments[1].contains("window") {
            let plan = NSWindow(contentRect: NSRect(x: 575, y: 140, width: 399, height: 436),
                                styleMask: [.titled,.closable,.resizable], backing: .buffered, defer: false)
            plan.title = "Background plan"
            plan.isReleasedWhenClosed = false
            plan.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
        print("policy \(NSApp.activationPolicy().rawValue) windows \(NSApp.windows.map(\.frame))")
        if CommandLine.arguments.contains("ticking") { toggleClocks() }
        for (name, state) in [(NSMenu.didBeginTrackingNotification, "open"),
                              (NSMenu.didEndTrackingNotification, "closed")] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                try? state.write(toFile: "tracking", atomically: true, encoding: .utf8)
                print("probe tracking: \(state)")
                fflush(stdout)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            guard let known = self.item?.button, let anchor = known.window else { return }
            let height = CGDisplayBounds(CGMainDisplayID()).height
            let others = NSApp.windows.filter {
                $0 !== anchor && $0.level == anchor.level && $0.frame.width > 24 &&
                $0.frame.width < 200 && abs($0.frame.midY - anchor.frame.midY) < 3 &&
                abs($0.frame.height - anchor.frame.height) < 4
            }
            print("probe: AppKit \(anchor.frame), other status frames \(others.map(\.frame)), clock '\(self.suffix)'")
            fflush(stdout)
            guard others.count == 1 else { return }
            let frames = [others[0].frame, anchor.convertToScreen(known.convert(known.bounds, to: nil))]
            let coordinates = frames.flatMap { [$0.midX, height - $0.midY, $0.width] }
            let row = coordinates.map { String(Double($0)) }.joined(separator: " ")
            try? row.write(toFile: "buttons", atomically: true, encoding: .utf8)
        }
SWIFT

cat > "$work/Marker.swift" <<'SWIFT'
import AppKit
import CoreGraphics

struct Inconclusive: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
func pause(_ ms: Int) async {
    try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
}
func read(_ path: String) -> String {
    (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
}
func click(_ point: CGPoint) throws {
    guard CGPreflightPostEventAccess() else { throw Inconclusive("event posting unavailable") }
    let events = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp].compactMap {
        CGEvent(mouseEventSource: nil, mouseType: $0, mouseCursorPosition: point, mouseButton: .left)
    }
    guard events.count == 3 else { throw Inconclusive("cannot create click") }
    print("click \(point)")
    for event in events {
        if event.type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        event.post(tap: .cghidEventTap)
        usleep(40_000)
    }
}

// Query one window at a time. No screenshots, window enumeration or AX access.
func info(_ id: Int) -> [String: Any]? {
    guard id > 0 else { return nil }
    let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(id)) as? [[String: Any]]
    return rows?.first
}

@MainActor
func run() async throws {
    guard CGPreflightPostEventAccess() else {
        throw Inconclusive("CGPreflightPostEventAccess false; no permission requested")
    }
    guard NSScreen.screens.count == 1, let screen = NSScreen.screens.first,
          screen.frame.width >= 800, screen.frame.height >= 500 else {
        throw Inconclusive("need one usable display")
    }
    let area = screen.visibleFrame
    let height = screen.frame.height
    let mode = CommandLine.arguments[1]
    let marker = NSWindow(contentRect: NSRect(x: area.midX - 120, y: area.midY - 65, width: 240, height: 130),
                          styleMask: [.titled], backing: .buffered, defer: false)
    marker.title = "Menu dismissal marker"
    marker.backgroundColor = .systemGreen
    marker.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    await pause(850)
    let center = NSPoint(x: marker.frame.midX, y: marker.frame.midY)
    let original = CGPoint(x: center.x, y: height - center.y)
    let wallpaper = NSPoint(x: area.minX + area.width * 0.25, y: area.minY + area.height * 0.32)
    let wallClick = CGPoint(x: wallpaper.x, y: height - wallpaper.y)
    let markerID = marker.windowNumber

    func checkWallpaper() throws {
        let id = NSWindow.windowNumber(at: wallpaper, belowWindowWithWindowNumber: 0)
        if id > 0 {
            guard let layer = info(id)?[kCGWindowLayer as String] as? Int,
                  layer <= CGWindowLevelForKey(.desktopIconWindow) else {
                throw Inconclusive("wallpaper target obstructed or unverifiable")
            }
        }
    }
    // WindowServer may keep the logical bounds during a compositor transform.
    // Record hit testing separately and never count it alone as measured movement.
    func sample(_ label: String) throws -> String {
        guard let row = info(markerID),
              let dict = row[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary) else {
            throw Inconclusive("marker bounds unavailable")
        }
        let on = (row[kCGWindowIsOnscreen as String] as? Bool) == true
        let hit = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == markerID
        let delta = hypot(bounds.midX - original.x, bounds.midY - original.y)
        print("\(mode) \(label) marker=\(bounds) onscreen=\(on) centerHit=\(hit) active=\(NSApp.isActive) tracking=\(read("tracking"))")
        fflush(stdout)
        if !hit && (!on || delta > 75) { return "displaced" }
        if on && delta < 3 { return hit ? "stationary" : "lost-hit-only" }
        return "ambiguous"
    }
    func foreground() async throws {
        marker.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        await pause(850)
        if !NSApp.isActive && NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == markerID {
            try click(original)
            await pause(500)
        }
        guard try sample("before") == "stationary", NSApp.isActive, marker.isKeyWindow else {
            throw Inconclusive("could not restore foreground marker")
        }
        try checkWallpaper()
    }
    func measure(_ name: String, dismissing: Bool = false) async throws -> String {
        try click(wallClick)
        await pause(200)
        _ = try sample(name + " +200ms")
        await pause(800)
        let a = try sample(name + " +1000ms")
        await pause(350)
        let b = try sample(name + " +1350ms")
        guard a == b && b != "ambiguous" else { throw Inconclusive("unstable \(name) result") }
        if dismissing && read("tracking") != "closed" {
            throw Inconclusive("\(name) close after one click unconfirmed")
        }
        if b == "displaced" || b == "lost-hit-only" {
            // Show Desktop itself can temporarily cover the wallpaper hit target.
            do { try checkWallpaper(); try click(wallClick) }
            catch {
                marker.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            await pause(950)
            guard try sample(name + " restored") == "stationary" else {
                throw Inconclusive("marker did not return after reveal")
            }
        }
        return b
    }

    for _ in 0..<40 {
        if !read("buttons").isEmpty { break }
        await pause(150)
    }
    let data = read("buttons").split(separator: " ").compactMap { Double($0) }
    guard data.count == 6, abs(data[0] - data[3]) > 25 else {
        throw Inconclusive("two distinct probe status items unavailable")
    }
    let targets = [CGPoint(x: data[0], y: data[1]), CGPoint(x: data[3], y: data[4])]
    for (i, target) in targets.enumerated() {
        guard screen.frame.contains(target), target.y > 1, target.y < NSStatusBar.system.thickness + 2,
              data[3*i+2] > (mode == "ticking" ? 70 : 24) else {
            throw Inconclusive("status item hidden or unexpected width")
        }
    }
    try await foreground()
    let control = try await measure("bare")
    print("CONTROL \(mode) bare=\(control)")
    var results = [String]()
    for (name, target) in zip(["SwiftUI", "AppKit"], targets) {
        try await foreground()
        guard read("tracking") != "open" else { throw Inconclusive("menu already tracking") }
        try click(target)
        await pause(1200)
        let beforeDismissal = try sample(name + " open")
        guard read("tracking") == "open", NSApp.isActive, beforeDismissal == "stationary" else {
            throw Inconclusive("\(name) menu tracking or foreground marker unconfirmed")
        }
        let result = try await measure(name, dismissing: true)
        results.append("\(name)=\(result)")
    }
    try await foreground()
    let repeatControl = try await measure("bare-repeat")
    let summary = "\(mode) bare=\(control) \(results.joined(separator: " ")) bare-repeat=\(repeatControl)"
    guard control == "displaced", repeatControl == control, !summary.contains("lost-hit-only") else {
        throw Inconclusive("\(summary); reveal disabled, inconsistent or movement not observable in bounds")
    }
    print("MEASURED \(summary)")
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in
    do { try await run() }
    catch { print("INCONCLUSIVE \(CommandLine.arguments[1]): \(error)") }
    fflush(stdout)
    NSApp.terminate(nil)
}
app.run()
SWIFT

python3 - "$work" <<'PY'
from pathlib import Path
import subprocess as sp, sys
root = Path(sys.argv[1])
source = Path("clients/apple/Diagnostics/MenuDismissal.swift").read_text()
source=source.replace("NSApp.setActivationPolicy(.accessory)", 'NSApp.setActivationPolicy(CommandLine.arguments[1].contains("regular") ? .regular : .accessory)')
anchor = "        item?.menu = menu\n"
if source.count(anchor) != 1:
    sys.exit("INCONCLUSIVE: unexpected comparison source")
(root/"Probe.swift").write_text(source.replace(anchor, anchor + (root/"instrument.txt").read_text()))
for name in ("Probe", "Marker"):
    try:
        sp.run(["swiftc", "-swift-version", "5", f"{name}.swift", "-o", name],
               cwd=root, check=True, timeout=90)
    except (sp.CalledProcessError, sp.TimeoutExpired):
        sys.exit(f"INCONCLUSIVE: could not build {name}")
for mode in ("regular", "regular-window", "accessory-window", "accessory"):
    print(f"\n=== {mode} ===", flush=True)
    cwd = root/mode
    cwd.mkdir()
    with sp.Popen([root/"Probe", mode], cwd=cwd) as probe:
        try:
            result = sp.run([root/"Marker", mode], cwd=cwd, timeout=38)
            if result.returncode or probe.poll() is not None:
                print(f"INCONCLUSIVE {mode}: process exited unexpectedly", flush=True)
        except sp.TimeoutExpired:
            print(f"INCONCLUSIVE {mode}: 38s timeout", flush=True)
        finally:
            if probe.poll() is None:
                probe.terminate()
                try: probe.wait(timeout=2)
                except sp.TimeoutExpired: probe.kill()
PY
