#!/bin/bash
# After c144-beforemenu.py, the macOS build, and signing on a disposable runner.
set -euo pipefail
umask 077
out="${RUNNER_TEMP:?}/menu-test"
mkdir -p "$out"
exec > >(tee "$out/camber.log") 2>&1
if [[ ${GITHUB_ACTIONS:-} != true || ${RUNNER_ENVIRONMENT:-} != github-hosted || $(uname -s) != Darwin ]]; then
    echo "INCONCLUSIVE: requires an isolated macOS Actions desktop"
    exit 0
fi
sw_vers
work=$(mktemp -d "$RUNNER_TEMP/c144-camber.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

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
    fflush(stdout)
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

func geometry(_ id: Int) throws -> (CGRect, Bool) {
    guard let row = info(id), let dict = row[kCGWindowBounds as String] as? NSDictionary,
          let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary) else {
        throw Inconclusive("window bounds unavailable")
    }
    return (bounds, (row[kCGWindowIsOnscreen as String] as? Bool) == true)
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
    for _ in 0..<100 {
        if !read("buttons").isEmpty { break }
        await pause(200)
    }
    guard let pid = Int32(CommandLine.arguments[2]), let camber = NSRunningApplication(processIdentifier: pid) else {
        throw Inconclusive("Camber process unavailable")
    }
    let data = read("buttons").split(separator: " ").compactMap { Double($0) }
    guard data.count == 4, !camber.isTerminated else { throw Inconclusive("Camber status or plan not ready") }
    let target = CGPoint(x: data[0], y: data[1])
    let planID = Int(data[3])
    guard screen.frame.contains(target), target.y > 1, target.y < NSStatusBar.system.thickness + 2,
          data[2] >= (mode == "ticking" ? 65 : 12),
          info(planID)?[kCGWindowOwnerPID as String] as? Int == Int(pid) else {
        throw Inconclusive("invalid Camber status item or plan ID")
    }
    let (plan, visible) = try geometry(planID)
    let left = plan.minX - area.minX, right = area.maxX - plan.maxX
    let gap = max(left, right)
    guard visible, gap >= 112 else { throw Inconclusive("no clear margin beside Camber") }
    let x = left >= right ? area.minX + left / 2 : area.maxX - right / 2
    let width = min(205, gap - 20)
    let marker = NSWindow(contentRect: NSRect(x: x - width/2, y: area.midY - 105, width: width, height: 96),
                          styleMask: [.titled], backing: .buffered, defer: false)
    marker.title = "Marker"
    marker.backgroundColor = .systemGreen
    marker.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    await pause(850)
    let center = NSPoint(x: marker.frame.midX, y: marker.frame.midY)
    let original = CGPoint(x: center.x, y: height - center.y)
    let wallpaper = NSPoint(x: x, y: area.minY + area.height * 0.18)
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
        guard !camber.isTerminated else { throw Inconclusive("Camber terminated") }
        let (bounds, on) = try geometry(markerID)
        let (current, planOn) = try geometry(planID)
        let hit = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == markerID
        let delta = hypot(bounds.midX - original.x, bounds.midY - original.y)
        let moved = hypot(current.midX - plan.midX, current.midY - plan.midY)
        print("\(mode) \(label) marker=\(bounds) onscreen=\(on) centerHit=\(hit) markerActive=\(NSApp.isActive) plan=\(current) planOn=\(planOn) camberActive=\(camber.isActive) tracking=\(read("tracking"))")
        fflush(stdout)
        if !hit && (!on || delta > 40) && (!planOn || moved > 75) { return "displaced" }
        if on && delta < 3 && planOn && moved < 3 { return hit ? "stationary" : "lost-hit-only" }
        return "ambiguous"
    }
    func isFront(_ own: Bool) -> Bool {
        own ? camber.isActive && !NSApp.isActive : NSApp.isActive && !camber.isActive
    }
    func foreground(_ own: Bool) async throws {
        if own {
            _ = camber.activate(options: [.activateIgnoringOtherApps])
        } else {
            marker.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        await pause(850)
        if !isFront(own) {
            let point = own ? CGPoint(x: plan.minX + 105, y: plan.minY + 14) : original
            let local = NSPoint(x: point.x, y: height - point.y)
            if NSWindow.windowNumber(at: local, belowWindowWithWindowNumber: 0) == (own ? planID : markerID) {
                try click(point)
                await pause(500)
            }
        }
        guard try sample("before") == "stationary", isFront(own) else {
            throw Inconclusive("foreground or marker geometry unconfirmed")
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

    for own in [false, true] {
        let name = own ? "Camber-front" : "marker-front"
        print("=== \(mode) \(name) ===")
        try await foreground(own)
        let control = try await measure("bare")
        print("CONTROL \(mode) \(name) bare=\(control)")
        var results = [String]()
        for trial in 1...2 {
            try await foreground(own)
            guard read("tracking") != "open" else { throw Inconclusive("menu already tracking") }
            try click(target)
            await pause(1450)
            let beforeDismissal = try sample("\(name) menu \(trial) open")
            guard read("tracking") == "open", isFront(own), beforeDismissal == "stationary" else {
                throw Inconclusive("\(name) Camber tracking or foreground unconfirmed")
            }
            let result = try await measure("menu \(trial)", dismissing: true)
            results.append(result)
        }
        try await foreground(own)
        let repeatControl = try await measure("bare-repeat")
        let summary = "\(mode) \(name) bare=\(control) menu=\(results.joined(separator: ",")) bare-repeat=\(repeatControl)"
        guard control == "displaced", repeatControl == control, !summary.contains("lost-hit-only") else {
            throw Inconclusive("\(summary); reveal disabled or movement not observable")
        }
        print("MEASURED \(summary)")
    }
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
import os, plistlib, subprocess as sp, sys
root = Path(sys.argv[1])
app = Path("clients/apple/build/Build/Products/Release/Camber.app/Contents").resolve()
meta = plistlib.loads((app/"Info.plist").read_bytes())
if meta.get("CFBundleIdentifier") != "app.focuscore.cambermenu.c144":
    sys.exit("Refusing to launch a non-diagnostic Camber build")
binary = app/"MacOS"/"Camber"
print("Camber diagnostic", meta.get("CFBundleShortVersionString"), meta.get("CFBundleVersion"), flush=True)
try:
    sp.run(["swiftc", "-swift-version", "5", "Marker.swift", "-o", "Marker"],
           cwd=root, check=True, timeout=90)
except (sp.CalledProcessError, sp.TimeoutExpired):
    sys.exit("INCONCLUSIVE: could not build Marker")
for mode in ("idle", "ticking"):
    print(f"\n=== {mode} ===", flush=True)
    cwd = root/mode
    cwd.mkdir()
    env = dict(os.environ, C144_DIR=str(cwd), C144_MODE=mode)
    with sp.Popen([binary], cwd=cwd, env=env) as probe:
        try:
            result = sp.run([root/"Marker", mode, str(probe.pid)], cwd=cwd, timeout=70)
            if result.returncode or probe.poll() is not None:
                print(f"INCONCLUSIVE {mode}: process exited unexpectedly", flush=True)
        except sp.TimeoutExpired:
            print(f"INCONCLUSIVE {mode}: 70s timeout", flush=True)
        finally:
            if probe.poll() is None:
                probe.terminate()
                try: probe.wait(timeout=2)
                except sp.TimeoutExpired: probe.kill()
PY
