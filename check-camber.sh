#!/bin/bash
# After c144-beforestates.py, the macOS build, and signing on a disposable runner.
set -euo pipefail
umask 077
out="${RUNNER_TEMP:?}/menu-test"
mkdir -p "$out"
exec > >(tee "$out/states.log") 2>&1
if [[ ${GITHUB_ACTIONS:-} != true || ${RUNNER_ENVIRONMENT:-} != github-hosted || $(uname -s) != Darwin ]]; then
    echo "INCONCLUSIVE: requires an isolated macOS Actions desktop"
    exit 0
fi
sw_vers
work=$(mktemp -d "$RUNNER_TEMP/c144-states.XXXXXXXX")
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
    let timed = mode == "paused" || mode == "running"
    let hidden = mode == "closed" || mode == "minimized"
    for _ in 0..<75 {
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
          data[2] >= (timed ? 65 : 12), hidden == (planID == 0),
          hidden || (info(planID)?[kCGWindowOwnerPID as String] as? Int) == Int(pid) else {
        throw Inconclusive("invalid Camber status item or plan ID")
    }
    func planGeometry() throws -> (CGRect, Bool) {
        if hidden { return (.zero, true) }
        return try geometry(planID)
    }
    let (plan, visible) = try planGeometry()
    let left = plan.minX - area.minX, right = area.maxX - plan.maxX
    let gap = max(left, right)
    guard visible, gap >= 112 else { throw Inconclusive("no clear margin beside Camber") }
    let x = hidden ? area.minX + area.width * 0.16 : (left >= right ? area.minX + left / 2 : area.maxX - right / 2)
    let width = hidden ? 160 : min(205, gap - 20)
    let marker = NSWindow(contentRect: NSRect(x: x - width/2, y: area.midY - 105, width: width, height: 96),
                          styleMask: [.titled], backing: .buffered, defer: false)
    marker.title = "Marker"
    marker.backgroundColor = .systemGreen
    marker.makeKeyAndOrderFront(nil)
    await pause(500)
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
    func front() -> String {
        guard let current = NSWorkspace.shared.frontmostApplication else { return "unknown" }
        if current.processIdentifier == pid { return "Camber" }
        if current.processIdentifier == getpid() { return "Marker" }
        return current.bundleIdentifier == "com.apple.finder" ? "Finder" : "other"
    }
    // Only the two test windows are measured. Redact all unrelated app identities.
    print("Camber pid=\(pid), Marker pid=\(getpid()), state=\(mode), target=\(target)")
    let initial = read("tracking").split(separator: " ").map(String.init)
    func snapshot(_ required: String? = nil) throws -> [String] {
        let row = read("tracking").split(separator: " ").map(String.init)
        guard row.count == 4, required == nil || row[0] == required,
              row[1] == (hidden ? mode : "visible"), row[2] == (timed ? mode : "idle"),
              mode != "paused" || row[3] == initial.last else {
            throw Inconclusive("expected \(required ?? "valid") \(mode); got \(row)")
        }
        return row
    }
    _ = try snapshot("ready")
    var movedDuring = false
    var activated = false
    func sample(_ label: String) throws -> String {
        guard !camber.isTerminated else { throw Inconclusive("Camber terminated") }
        let (bounds, on) = try geometry(markerID)
        let (current, planOn) = try planGeometry()
        let hit = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == markerID
        let delta = hypot(bounds.midX - original.x, bounds.midY - original.y)
        let moved = hypot(current.midX - plan.midX, current.midY - plan.midY)
        let owner = front()
        activated = activated || camber.isActive || owner == "Camber"
        movedDuring = movedDuring || !on || delta >= 3 || !planOn || moved >= 3
        let planText = hidden ? mode : "\(current) on=\(planOn)"
        print("\(mode) \(label) front=\(owner) marker=\(bounds) on=\(on) hit=\(hit) plan=\(planText) active=\(camber.isActive) tracking=\(read("tracking"))")
        fflush(stdout)
        if !hit && (!on || delta > 40) && (hidden || !planOn || moved > 75) { return "displaced" }
        if on && delta < 3 && planOn && moved < 3 { return hit ? "stationary" : "lost-hit-only" }
        return "ambiguous"
    }
    func foreground() async throws {
        if front() != "Marker" {
            guard NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == markerID else {
                throw Inconclusive("marker obscured")
            }
            try click(original)
            await pause(450)
        }
        guard try sample("before") == "stationary", front() == "Marker", NSApp.isActive, !camber.isActive,
              try snapshot()[0] != "open" else {
            throw Inconclusive("foreground, marker geometry or closed menu unconfirmed")
        }
        try checkWallpaper()
    }
    // Start sampling at mouse/key down, before release. Report actual times.
    func send(_ name: String, point: CGPoint?) async throws -> String {
        guard CGPreflightPostEventAccess() else { throw Inconclusive("posting unavailable") }
        let down: CGEvent?, up: CGEvent?
        if let point {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point,
                    mouseButton: .left)?.post(tap: .cghidEventTap)
            await pause(40)
            down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
            up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
            down?.setIntegerValueField(.mouseEventClickState, value: 1)
            up?.setIntegerValueField(.mouseEventClickState, value: 1)
        } else {
            down = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)
            up = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false)
        }
        guard let down, let up else { throw Inconclusive("event creation failed") }
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        var released = false
        defer { if !released { up.post(tap: .cghidEventTap) } }
        down.post(tap: .cghidEventTap)
        var results = [String]()
        for ms in [0, 16, 32, 40, 55, 75, 100, 140, 190, 250, 350, 500, 700, 950] {
            let remaining = ms - elapsed()
            if remaining > 0 { await pause(remaining) }
            if ms == 40 {
                up.post(tap: .cghidEventTap)
                released = true
            }
            results.append(try sample("\(name) +\(elapsed())ms"))
        }
        let result = results.last!
        guard results.dropLast().last == result, ["stationary", "displaced"].contains(result) else {
            throw Inconclusive("unstable \(name) result")
        }
        return result
    }
    func restore() async throws {
        try checkWallpaper()
        try click(wallClick)
        await pause(700)
        guard try sample("restored") == "stationary" else {
            throw Inconclusive("marker did not return after reveal")
        }
    }
    var controlsValid = true
    func control(_ name: String) async throws {
        try checkWallpaper()
        let owner = front()
        let result = try await send(name, point: wallClick)
        print("CONTROL \(mode) \(name)=\(result) front=\(owner)->\(front())")
        if result == "displaced" { try await restore() }
        else {
            controlsValid = false
            print("INCONCLUSIVE \(mode) \(name) did not reveal desktop; continuing independent dismissals")
        }
    }
    func dismiss(_ name: String, point: CGPoint?, hold: Int) async throws {
        try await foreground()
        activated = false
        movedDuring = false
        let before = front()
        try click(target)
        _ = try sample("\(name) opening")
        await pause(hold)
        let open = try snapshot("open")
        let during = front()
        guard ["Camber", "Marker"].contains(during), try sample("\(name) open") == "stationary" else {
            throw Inconclusive("\(name) opening changed windows or switched to unrelated app")
        }
        let result = try await send(name, point: point)
        let closed = try snapshot("closed")
        let after = front()
        let motion = result == "stationary" && movedDuring ? "transient" : result
        let summary = "\(mode) \(name)=\(motion) front=\(before)->\(during)->\(after) CamberActiveSample=\(activated) clock=\(open[3])->\(closed[3])"
        print("RESULT \(summary)")
        if motion != "stationary" || activated || during != before || after != before {
            print("REVIEW \(summary)")
        }
        if result == "displaced" { try await restore() }
    }

    try await foreground()
    try await control("bare-before")
    try await dismiss("wallpaper", point: wallClick, hold: 1300)
    // No activation or other input between a stationary dismissal and this control.
    try await control("bare-followup")
    try await dismiss("wallpaper-quick", point: wallClick, hold: 250)
    try await dismiss("Escape", point: nil, hold: 450)
    try await dismiss("same-item", point: target, hold: 650)
    let final = try snapshot("closed")
    guard mode != "running" || final.last != initial.last else { throw Inconclusive("clock did not advance") }
    guard controlsValid else { throw Inconclusive("one or more wallpaper controls failed") }
    print("MEASURED \(mode) bare-before + wallpaper + bare-followup + wallpaper-quick + Escape + same-item; clock=\(initial.last!)->\(final.last!)")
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
import os, plistlib, subprocess as sp, sys, time
deadline = time.monotonic() + 172
root = Path(sys.argv[1])
app = Path("clients/apple/build/Build/Products/Release/Camber.app/Contents").resolve()
meta = plistlib.loads((app/"Info.plist").read_bytes())
if meta.get("CFBundleIdentifier") != "app.focuscore.camberstates.c144":
    sys.exit("Refusing to launch a non-diagnostic Camber build")
binary = app/"MacOS"/"Camber"
print("Camber diagnostic", meta.get("CFBundleShortVersionString"), meta.get("CFBundleVersion"), flush=True)
try:
    sp.run(["swiftc", "-swift-version", "5", "Marker.swift", "-o", "Marker"],
           cwd=root, check=True, timeout=45)
except (sp.CalledProcessError, sp.TimeoutExpired):
    sys.exit("INCONCLUSIVE: could not build Marker")
cases = ("idle", "running", "paused", "minimized", "closed")
selected = os.getenv("C144_STATES", " ".join(cases)).split()
if not selected or not set(selected) <= set(cases):
    sys.exit("Unknown C144_STATES; use space-separated idle minimized paused running closed")
for mode in (x for x in cases if x in selected):
    budget = min(38, deadline - time.monotonic())
    if budget < 1:
        print(f"INCONCLUSIVE {mode}: total 172s budget exhausted", flush=True)
        continue
    print(f"\n=== {mode} ===", flush=True)
    cwd = root/mode
    cwd.mkdir()
    env = dict(os.environ, C144_DIR=str(cwd), C144_MODE=mode)
    with sp.Popen([binary], cwd=cwd, env=env) as probe:
        try:
            result = sp.run([root/"Marker", mode, str(probe.pid)], cwd=cwd, timeout=budget)
            if result.returncode or probe.poll() is not None:
                print(f"INCONCLUSIVE {mode}: process exited unexpectedly", flush=True)
        except sp.TimeoutExpired:
            print(f"INCONCLUSIVE {mode}: {budget:.1f}s timeout", flush=True)
        finally:
            if probe.poll() is None:
                probe.terminate()
                try: probe.wait(timeout=2)
                except sp.TimeoutExpired: probe.kill()
PY
