"""Exercise the actual C boundary in separate processes against a disposable relay."""
import ctypes
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import threading
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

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

class OldRelay(BaseHTTPRequestHandler):
    # The previous /sync extractor requires a top-level device and events.
    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.received.append(request)
        self.send_response_only(422 if "device" not in request else 204)
        self.end_headers()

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
            assert send(wake)["reminder"] == 540
            assert send(wake)["breakPrompt"] == "rest-1"
            assert send(wake, "dismissBreak", target="rest-0")["breakPrompt"] == "rest-1"
            assert send(wake, "dismissBreak", target="rest-1")["breakPrompt"] is None
            assert send(wake)["session"] is None
        finally:
            wake.terminate()
            wake.wait()
        reminders = launch("reminders")
        try:
            day = "2026-12-13"
            def save(title, **fields):
                return send(reminders, "save", task=dict(title=title, minutes=10, repeat="none") | fields)
            assert save("Inbox", day="")["anytime"] == {}
            assert save("Midnight", day=day, minute=0)["anytime"] == {}
            assert save("A", day=day)["anytime"] == {day: 1}
            state = save("B", day=day, repeat="daily")
            assert state["anytime"] == {day: 2}
            for task in state["tasks"]:
                if task["title"] in ("A", "B"):
                    state = send(reminders, "done", target=task["id"], version=task["version"], today=day)
            assert state["anytime"] == {"2026-12-14": 1}
            for minute in (-2, 1440, 1.5, "9"):
                send(reminders, "reminder", minute=minute, reject=True)
            for minute in (0, 1439, -1, 525):
                assert send(reminders, "reminder", minute=minute)["reminder"] == minute
            reminders.terminate()
            reminders.wait()
            reminders = launch("reminders")
            assert send(reminders)["reminder"] == 525
            for key in ("keepOpen", "intervals"):
                assert not send(reminders)[key]
                assert send(reminders, key, value=True)[key]
            assert send(reminders, "goal", minutes=90)["goal"] == 90
            send(reminders, "goal", minutes=1441, reject=True)
            state = save("Coding", day=day, minutes=75, subtasks=[dict(title="Test"), dict(title="Ship")])
            def coding(plan):
                return next(t for t in plan["tasks"] if t["title"] == "Coding")
            work = coding(state)
            args = dict(target=work["id"], version=work["version"], today="2026-12-14")
            work = coding(send(reminders, "moveToday", **args))
            assert work["day"] == "2026-12-14"
            send(reminders, "moveToday", **args, reject=True)
            start = dict(target=work["id"], version=work["version"], today=work["day"])
            for invalid in (0, 1441):
                send(reminders, "start", **start, minutes=invalid, reject=True)
            once = send(reminders, "start", **start, minutes=50, skipBreaks=True)
            phase = once["session"]
            assert phase["rest"] == phase["remainingFocus"] == 0
            assert phase["end"] - phase["start"] == 50*60000 and coding(once) == work
            assert once["rest"] == 5 and once["intervals"]
            send(reminders, "stop", target=phase["id"])
            once = send(reminders, "start", **start, minutes=45)
            assert once["session"]["remainingFocus"] == 15
            send(reminders, "stop", target=once["session"]["id"])
            state = send(reminders, "start", target=work["id"], version=work["version"], today=work["day"])
            s = state["session"]
            assert s["remainingFocus"] == 45 and s["keepOpen"] and s["end"] - s["start"] == 1800000
            send(reminders, "step", target="previous", version=work["version"], reject=True)
            updated = send(reminders, "step", target=s["id"], version=work["version"])
            assert updated["session"] == s and [row["done"] for row in coding(updated)["subtasks"]] == [True, False]
            send(reminders, "step", target=s["id"], version=work["version"], reject=True)
            send(reminders, "rest", minutes=0)
            send(reminders, "stop", target=s["id"])
            work = coding(updated)
            send(reminders, "start", target=work["id"], version=work["version"], today=work["day"])
            reminders.terminate()
            reminders.wait()
            path = Path(folder, "reminders.json")
            disk = json.loads(path.read_text())
            end = int(time.time() * 1000) - 1000
            disk["board"]["session"].update(start=end-4500000, since=end-4500000, end=end)
            path.write_text(json.dumps(disk))
            reminders = launch("reminders")
            state = send(reminders)
            assert state["goal"] == 90 and state["keepOpen"] and state["intervals"]
            assert state["continueTask"] == work["id"] and not coding(state)["done"]
            assert send(reminders, "dismissBreak", target=state["breakPrompt"])["continueTask"] is None
        finally:
            reminders.terminate()
            reminders.wait()
        url = "http://" + relay.stdout.readline().split()[-1]
        rows = [dict(title="Read", done=True), dict(title="Reply", done=False)]
        local = send(a, "save", task=dict(title="Before pairing", day="", minutes=10,
                                         repeat="none", notes="Seed", subtasks=rows))["tasks"][0]
        with HTTPServer(("127.0.0.1", 0), OldRelay) as old:
            old.received = []
            worker = threading.Thread(target=old.serve_forever, daemon=True)
            worker.start()
            send(a, "connect", url=f"http://127.0.0.1:{old.server_port}", token=token)
            expect(a, lambda s: "Update your sync relay" in s["issue"])
            send(a, "visible", value=False)
            send(a, "save", task=dict(local, notes="Offline"))
            a.terminate()
            a.wait()
            a = launch("a")
            state = expect(a, lambda s: "Update your sync relay" in s["issue"])
            assert state["status"] == "Offline" and state["tasks"][0]["notes"] == "Offline"
            saved = json.loads(Path(folder, "a.json").read_text())
            assert saved["seed"]["tasks"][local["id"]]["notes"] == "Seed"
            assert saved["pending"][0]["command"]["task"]["notes"] == "Offline"
            assert all("device" not in req for req in old.received)
            send(a, "connect", url="", token="")
            old.shutdown()
            worker.join()
        for device in [a, b]:
            send(device, "connect", url=url, token=token)
            expect(device, lambda s: s["status"] == "Live")
        for incomplete in (dict(url="", token=token), dict(url=url, token=""), dict(url="/", token="")):
            assert "pairing token" in send(a, "connect", reject=True, **incomplete)["error"]
            assert send(a)["url"] == url
        synced = expect(b, lambda s: len(s["tasks"]) == 1)["tasks"][0]
        assert synced["title"] == "Before pairing" and synced["notes"] == "Offline" and synced["subtasks"] == rows
        # Send the legacy protocol directly to the upgraded relay.
        legacy = {k:v for k,v in synced.items() if k not in ("notes", "subtasks")}
        legacy["minutes"] = 15
        event = dict(seq=1, key="legacy", at=int(time.time()*1000), command=dict(op="save", task=legacy))
        request = Request(url + "/sync", json.dumps(dict(device="older", revision="", events=[event])).encode(),
                          headers={"Authorization":"Bearer " + token, "Content-Type":"application/json"})
        with urlopen(request, timeout=5) as response:
            assert json.load(response)["ack"] == 1
        for device in (a,b):
            edited = expect(device, lambda s: s["tasks"][0]["version"] == "legacy")["tasks"][0]
            assert edited["notes"] == "Offline" and edited["subtasks"] == rows
        send(a, "save", task=dict(edited, notes="", subtasks=[]))
        expect(b, lambda s: s["tasks"][0]["notes"] == "" and s["tasks"][0]["subtasks"] == [])
        send(a, "save", task=dict(title="Review", day="2026-12-13", minutes=12, minute=550,
                                  repeat="daily", notes="  First\nsecond ", subtasks=rows))
        task = expect(b, lambda s: len(s["tasks"]) == 2)["tasks"][0]
        assert task["notes"] == "First\nsecond" and task["subtasks"] == rows
        for device in (a, b):
            state = send(device)
            future = send(device, "occurrences", day="2031-01-01", tasks=state["tasks"])
            assert future["ids"] == [task["id"]] and "2031-01-02" in future["busy"]
            assert send(device)["tasks"] == state["tasks"]
        send(b, "start", target=task["id"], version=task["version"])
        session = expect(a, lambda s: s["session"])["session"]
        assert session["preparing"] and session["end"] - session["start"] == 12 * 60000
        assert not send(a, "sounds", value=False)["sounds"] and send(b)["sounds"]
        assert send(a, "reminder", minute=615)["reminder"] == 615
        send(a, "pause", target=session["id"])
        expect(b, lambda s: s["session"]["pause"])
        send(b, "resume", target=session["id"])
        running = expect(a, lambda s: not s["session"]["pause"] and not s["session"]["preparing"])
        assert running["session"] == send(b)["session"]
        assert not running["sounds"]
        assert running["reminder"] == 615 and send(b)["reminder"] == 540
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
        assert log["completed"][0]["subtasks"] == rows and log["completed"][0]["notes"] == task["notes"]
        assert log == dict(send(b, "dayLog", **bounds), asOf=log["asOf"], until=log["until"])
        successor = send(b)["tasks"][0]
        assert successor["subtasks"] == [dict(row, done=False) for row in rows] and successor["notes"] == task["notes"]
        assert send(b)["repeatUndo"][task["id"]] == task["version"]
        backup = json.loads(Path(folder, "a.json").read_text())["board"]
        send(b, "undoRepeat", target=task["id"], version=successor["version"])
        restored = expect(a, lambda s: s["tasks"][0]["day"] == task["day"])["tasks"][0]
        assert restored["subtasks"] == rows and restored["notes"] == task["notes"]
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
        # Preferences are local; the active timer's behavior follows it across devices.
        send(b, "keepOpen", value=True)
        send(b, "intervals", value=True)
        work = send(b, "save", task=dict(send(b)["tasks"][0], minutes=65))["tasks"][0]
        timer = send(b, "start", target=work["id"], version=work["version"], minutes=55)["session"]
        synced = expect(a, lambda s: s["session"] and s["session"]["id"] == timer["id"])
        assert not synced["keepOpen"] and not synced["intervals"]
        assert synced["session"] == timer and timer["keepOpen"] and timer["remainingFocus"] == 25
        assert synced["tasks"][0]["minutes"] == 65
        try:
            urlopen(request, timeout=5)
            raise AssertionError("Legacy client received unsupported timer")
        except HTTPError as error:
            assert error.code == 426
        send(a, "step", target=timer["id"], version=work["version"])
        expect(b, lambda s: s["tasks"][0]["subtasks"][0]["done"])
        send(b, "step", target=timer["id"], version=work["version"], reject=True)
        send(a, "stop", target=timer["id"])
        expect(b, lambda s: not s["session"])
        print("Two devices: notes, subtasks, relay upgrade, timers, intervals, offline restart, repeats and undo passed")
    finally:
        for p in (a, b, relay):
            p.terminate()
            p.wait()
