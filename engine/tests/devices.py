"""Exercise the actual C boundary in separate processes against a disposable relay."""
import ctypes
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import time

target = Path(__file__).resolve().parents[1] / "target/debug"

if len(sys.argv) == 2:
    lib = ctypes.CDLL(str(target / "libplanner_engine.so"))
    lib.day_call.restype = ctypes.c_void_p
    lib.day_free.argtypes = [ctypes.c_void_p]
    for line in sys.stdin:
        result = lib.day_call(line.encode())
        print(ctypes.string_at(result).decode(), flush=True)
        lib.day_free(result)
    sys.exit()

def send(client, op="read", *, reject=False, **fields):
    client.stdin.write(json.dumps(dict(op=op, **fields)) + "\n")
    client.stdin.flush()
    state = json.loads(client.stdout.readline())
    assert ("error" in state) == reject, state
    return state

def expect(client, test):
    limit = time.monotonic() + 6
    while time.monotonic() < limit:
        state = send(client)
        if test(state):
            return state
        time.sleep(.03)
    raise AssertionError(state)

with tempfile.TemporaryDirectory() as folder:
    token = secrets.token_hex(24)
    relay = subprocess.Popen([target / "relay"], cwd=folder, stdout=subprocess.PIPE, text=True,
                             env=dict(os.environ, DAY_BIND="127.0.0.1:0", DAY_TOKEN=token))
    def launch(name, *, retry=False):
        child = subprocess.Popen([sys.executable, __file__, name], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        path = Path(folder, name + ".json")
        if retry:
            saved = path.read_bytes()
            path.write_bytes(b'{"device":')
            assert "unreadable" in send(child, "open", path=str(path), reject=True)["error"]
            assert path.read_bytes() == b'{"device":'
            path.write_bytes(saved)
        send(child, "open", path=str(path))
        return child

    a, b = launch("a"), launch("b")
    try:
        # Reopen after sleeping through a break. Dismissing is local and a late
        # callback from another session must not dismiss the current prompt.
        path = Path(folder, "wake.json")
        end = int(time.time() * 1000) - 1000
        session = dict(id="rest-1", title="Notes", task="notes", day="2026-12-13",
                       today="2026-12-13", start=end-300000, end=end, rest=5, resting=True, pause=None)
        path.write_text(json.dumps(dict(device="test", board=dict(tasks={}, session=session),
                                       pending=[], seq=0, url="", token="", revision="", offset=0, rest=5)))
        wake = launch("wake", retry=True)
        try:
            assert send(wake)["breakPrompt"] == "rest-1"
            assert send(wake, "dismissBreak", target="rest-0")["breakPrompt"] == "rest-1"
            assert send(wake, "dismissBreak", target="rest-1")["breakPrompt"] is None
            assert send(wake)["session"] is None
        finally:
            wake.terminate()
            wake.wait()
        url = "http://" + relay.stdout.readline().split()[-1]
        send(a, "save", task=dict(title="Before pairing", day="", minutes=10, repeat="none"))
        for device in [a, b]:
            send(device, "connect", url=url, token=token)
            expect(device, lambda s: s["status"] == "Live")
        for incomplete in (dict(url="", token=token), dict(url=url, token=""), dict(url="/", token="")):
            assert "pairing token" in send(a, "connect", reject=True, **incomplete)["error"]
            assert send(a)["url"] == url
        assert expect(b, lambda s: len(s["tasks"]) == 1)["tasks"][0]["title"] == "Before pairing"
        send(a, "save", task=dict(title="Review", day="2026-12-13", minutes=12, minute=550, repeat="daily"))
        task = expect(b, lambda s: len(s["tasks"]) == 2)["tasks"][0]
        for device in (a, b):
            state = send(device)
            future = send(device, "occurrences", day="2031-01-01", tasks=state["tasks"])
            assert future["ids"] == [task["id"]] and "2031-01-02" in future["busy"]
            assert send(device)["tasks"] == state["tasks"]
        send(b, "start", target=task["id"], version=task["version"])
        session = expect(a, lambda s: s["session"])["session"]
        assert session["preparing"] and session["end"] - session["start"] == 12 * 60000
        assert not send(a, "sounds", value=False)["sounds"] and send(b)["sounds"]
        send(a, "pause", target=session["id"])
        expect(b, lambda s: s["session"]["pause"])
        send(b, "resume", target=session["id"])
        running = expect(a, lambda s: not s["session"]["pause"] and not s["session"]["preparing"])
        assert running["session"] == send(b)["session"]
        assert not running["sounds"]
        other = send(a)["tasks"][1]
        send(a, "switch", previous=session["id"], target=other["id"], version="stale", reject=True)
        assert send(a)["session"]["id"] == session["id"]
        send(a, "switch", previous=session["id"], target=other["id"], version=other["version"])
        replacement = expect(b, lambda s: s["session"] and s["session"]["task"] == other["id"])["session"]
        send(b, "finish", target=session["id"], reject=True)
        send(b, "switch", previous=session["id"], target=task["id"], version=task["version"], reject=True)
        assert send(b)["session"]["id"] == replacement["id"]
        # Retrying from an old timer cannot complete a new session on the
        # same task. A stale task version must not complete a renamed task.
        send(a, "stop", target=replacement["id"])
        restarted = send(a, "start", target=other["id"], version=other["version"])["session"]
        expect(b, lambda s: s["session"] and s["session"]["id"] == restarted["id"])
        send(b, "finish", target=replacement["id"], version=other["version"], reject=True)
        # Edit the duration without changing anything on the active session.
        # The stale button still has the right session ID but the old version.
        edited = send(a, "save", task=dict(other, minutes=45))["tasks"][1]
        assert edited["version"] != other["version"]
        updated = expect(b, lambda s: s["tasks"][1]["version"] == edited["version"])
        assert updated["session"] == restarted
        send(b, "finish", target=restarted["id"], version=other["version"], reject=True)
        assert send(b)["session"]["id"] == restarted["id"] and not send(b)["tasks"][1]["done"]
        send(a, "finish", target=restarted["id"], version=edited["version"])
        expect(b, lambda s: not s["session"])
        assert send(b)["tasks"][1]["done"] and not send(b)["tasks"][0]["done"]
        send(b, "visible", value=False)
        send(b, "done", target=task["id"], version=task["version"], today=task["day"])
        b.terminate()
        b.wait()
        b = launch("b")
        expect(a, lambda s: s["tasks"][0]["day"] == "2026-12-14")
        assert len(send(b)["tasks"]) == 2
        now = int(time.time()*1000)
        bounds = dict(day=task["day"], **{"from":now-60000, "to":now+60000})
        log = send(a, "dayLog", **bounds)
        assert log["completed"][0]["title"] == "Review" and log["total"] > 0
        assert log == dict(send(b, "dayLog", **bounds), asOf=log["asOf"], until=log["until"])
        successor = send(b)["tasks"][0]
        assert send(b)["repeatUndo"][task["id"]] == task["version"]
        backup = json.loads(Path(folder, "a.json").read_text())["board"]
        send(b, "undoRepeat", target=task["id"], version=successor["version"])
        restored = expect(a, lambda s: s["tasks"][0]["day"] == task["day"])["tasks"][0]
        # Pair an old local backup under a new device ID. Its focus spans
        # still count once, but the retracted completion must stay gone.
        Path(folder, "backup.json").write_text(json.dumps(dict(
            device="backup", board=backup, pending=[], seq=0, url="", token="",
            revision="", offset=0, rest=5)))
        imported = launch("backup")
        try:
            send(imported, "connect", url=url, token=token)
            expect(imported, lambda s: s["status"] == "Live" and s["tasks"][0] == restored)
            after = send(imported, "dayLog", **bounds)
            assert not after["completed"] and after["total"] == log["total"]
        finally:
            imported.terminate()
            imported.wait()
        for device in (a, b):
            after = send(device, "dayLog", **bounds)
            assert not after["completed"] and after["total"] == log["total"]
        # Complete overdue work, restore the scheduled day, then edit the next
        # occurrence from the second device before trying the stale action.
        send(a, "done", target=task["id"], version=restored["version"], today="2026-12-15")
        successor = expect(b, lambda s: s["tasks"][0]["day"] == "2026-12-16")["tasks"][0]
        send(b, "undoRepeat", target=task["id"], version=successor["version"])
        restored = expect(a, lambda s: s["tasks"][0]["day"] == task["day"])["tasks"][0]
        send(a, "done", target=task["id"], version=restored["version"], today=task["day"])
        successor = expect(b, lambda s: s["tasks"][0]["day"] == "2026-12-14")["tasks"][0]
        send(b, "save", task=dict(successor, title="Revised"))
        expect(a, lambda s: s["tasks"][0]["title"] == "Revised")
        send(a, "undoRepeat", target=task["id"], version=successor["version"], reject=True)
        assert send(a, "dayLog", **bounds)["completed"][0]["title"] == "Review"
        assert send(a)["tasks"][0]["title"] == "Revised"
        free = send(b, "free", minutes=25, today=task["day"])["session"]
        assert free["task"] == "" and free["end"]-free["start"] == 1500000
        expect(a, lambda s: s["session"] and s["session"]["id"] == free["id"] and not s["session"]["preparing"])
        expect(a, lambda _: any(r["free"] and r["ms"] > 0 for r in send(a, "dayLog", **bounds)["entries"]))
        send(a, "stop", target=free["id"])
        expect(b, lambda s: not s["session"])
        for device in (a,b):
            result = send(device, "dayLog", **bounds)
            assert any(r["free"] and r["title"] == "Other" and r["ms"] > 0 for r in result["entries"])
            assert len(send(device)["tasks"]) == 2
        print("Two devices: timers, offline repeat + restart, undo, overdue recovery and stale edit protection passed")
    finally:
        for p in (a, b, relay):
            p.terminate()
            p.wait()
