#!/usr/bin/env python3
"""Test the release service with the local fixture and private desktop doubles."""

import argparse
import json
import os
import shutil
import socket
import subprocess
import tempfile
import time
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--long", action="store_true")
parser.add_argument("--models", type=Path, default=root / "spikes/tinyasr/assets",
                    help="Check every language exposed by this model directory")
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix="hd-test.", dir="/tmp") as work:
    tmp = Path(work)

    def executable(name, source):
        file = tmp / name
        file.write_text("#!/bin/sh\nset -eu\n" + source)
        file.chmod(0o700)

    executable(
        "hyprctl",
        """if [ "$2" = clients ]; then
            if [ -f "$HOME/keep" ]; then echo '['; cat "$HOME/window"; echo ']'; else echo '[]'; fi
        elif [ -f "$HOME/transient" ]; then
            mv "$HOME/transient" "$HOME/checked"
            echo '{}'
        elif [ -f "$HOME/away" ]; then
            echo '{"address":"0x2"}'
        else cat "$HOME/window"; fi """,
    )
    executable("hyprdikta-type", """
        if [ -e "$HOME/delay" ]; then
            touch "$HOME/starting"
            exec sleep 8
        fi
        printf 1
        cat >>"$HOME/typed"
    """)
    (tmp / "window").write_text(
        json.dumps(
            {
                "address": "0x1",
                "pid": os.getpid(),
                "mapped": True,
                "class": "editor",
                "stableId": "private-window-id",
                "title": "hyprdikta — private-title-marker",
            }
        )
    )
    desktop = tmp / "hypr" / "fixture"
    desktop.mkdir(parents=True)
    monitor = socket.socket(socket.AF_UNIX)
    monitor.bind(str(desktop / ".socket2.sock"))
    monitor.listen(64)
    env = dict(
        os.environ,
        XDG_RUNTIME_DIR=work,
        HYPRLAND_INSTANCE_SIGNATURE="fixture",
        HOME=work,
        XDG_CONFIG_HOME=work,
        XDG_STATE_HOME=str(tmp / "state"),
        WAYLAND_DISPLAY=work + "/wayland-test",
        PATH=f"{tmp}:{root}/tests:/usr/bin",
        HYPRDIKTA_FIXTURE=str(root / "spikes/tinyasr/assets/jfk.wav"),
    )
    t = time.monotonic()
    shutil.copy2(root / "target/release/hyprdikta", tmp / "engine")
    log = tmp / "engine.log"
    with log.open("wb") as diagnostics:
        proc = subprocess.Popen(
            [tmp / "engine", args.models],
            env=env, stderr=diagnostics,
        )
    try:
        path = str(tmp / "hyprdikta/v1.sock")
        for _ in range(100):
            if os.path.exists(path):
                break
            time.sleep(0.025)
        assert (os.stat(path).st_mode & 0o777) == 0o600

        def connect():
            s = socket.socket(socket.AF_UNIX)
            s.settimeout(8)
            s.connect(path)
            return s, s.makefile("rb")

        client, stream = connect()
        generation = 0

        levels = []

        def receive():
            global state, session
            while True:
                frame = json.loads(stream.readline())
                if "level" not in frame:
                    state = frame
                    break
                assert session["phase"] == "recording" and frame["id"] == session["id"]
                assert set(frame) == {"version", "id", "level"} and 0 <= frame["level"] <= 100
                levels.append(frame["level"])
            session = state["session"]

        def send(action, **params):
            global generation
            generation += 1
            data = {
                "version": 1,
                "request": generation,
                "id": session["id"],
                "action": action,
            }
            data.update(params)
            client.sendall((json.dumps(data) + "\n").encode())

        def history(op, **params):
            send("history", history=dict(op=op, **params))
            until(lambda: state["request"] == generation)
            assert state["request"] == generation
            return state["history"]

        def until(test, limit=10):
            deadline = time.monotonic() + limit
            while time.monotonic() < deadline:
                receive()
                if test():
                    return
            raise AssertionError(session["phase"])

        receive()
        print("cold service ms", round((time.monotonic() - t) * 1000), flush=True)
        choices = [entry["value"] for entry in state["languages"]]
        assert len(set(choices)) == len(choices)
        assert {"en", "ru", "uk"}.issubset(choices)
        catalog = json.loads((root / "src/packs.json").read_text())
        expected_codes = {code for pack in catalog
                          if (args.models / (pack["id"] + ".tzf")).is_file()
                          for code in pack["languages"]}
        assert set(choices) == expected_codes
        send("configure", settings={"language": "../missing"})
        receive()
        assert "languages" not in state and state["settings"]["language"] == "en"
        assert "installed" in state["notice"]
        # A recording event proves that TinyASR accepted the model and code.
        # The fixture is English. This does not measure accuracy in other languages.
        for code in choices:
            send("configure", settings={"language": code})
            receive()
            assert state["settings"]["language"] == code and not state["notice"]
            send("start")
            until(lambda: session["phase"] in ("recording", "error"))
            assert session["phase"] == "recording", (code, session["error"])
            send("cancel")
            until(lambda: session["phase"] == "idle")
        print("Recognition sessions opened for", ", ".join(choices), flush=True)
        window = json.loads((tmp / "window").read_text())
        for title, message in [
            ("hyprdikta · Settings", "Focus the window"),
            ("hyprdikta Password", "sensitive windows"),
        ]:
            (tmp / "window").write_text(json.dumps(dict(window, title=title)))
            send("start")
            until(lambda: session["phase"] == "error")
            assert message in session["error"] and state["target"] is None
            send("cancel")
            until(lambda: session["phase"] == "idle")
        (tmp / "window").write_text(json.dumps(window))
        send(
            "configure",
            settings={"insertion": "on-stop", "language": "uk", "dock": "top-right", "keepOpen": True, "fadeIdle": False, "transparency": 55, "fadeDelay": 5, "speechIndicator": False},
        )
        receive()
        assert state["settings"]["language"] == "uk"
        client.close()
        stream.close()
        client, stream = connect()
        receive()
        assert (
            state["settings"]["dock"] == "top-right" and state["settings"]["keepOpen"]
        )
        assert state["settings"]["insertion"] == "on-stop"
        assert not state["settings"]["speechIndicator"]
        assert not state["settings"]["fadeIdle"]
        assert state["settings"]["transparency"] == 55 and state["settings"]["fadeDelay"] == 5
        send("configure", settings={"language": "en", "insertion": "on-stop"})
        receive()
        t = time.monotonic()
        send("start")
        until(lambda: session["phase"] == "recording")
        print("warm start ms", round((time.monotonic() - t) * 1000), flush=True)
        send("pause")
        until(lambda: session["phase"] == "paused")
        send("cancel")
        until(lambda: session["phase"] == "idle")
        send("start", id=1)
        receive()
        assert session["phase"] == "idle"
        time.sleep(0.2)
        (tmp / "fail").touch()
        send("start")
        until(lambda: session["phase"] == "error")
        assert session["error"] and not (tmp / "typed").exists()
        (tmp / "fail").unlink()
        send("cancel")
        receive()
        if args.long:
            (tmp / "long").touch()
        t = time.monotonic()
        assert not levels
        send("start", meter=True)
        until(lambda: session["partial"])
        print("first partial ms", round((time.monotonic() - t) * 1000), flush=True)
        until(lambda: session["pending"])
        print("first commit ms", round((time.monotonic() - t) * 1000), flush=True)
        assert session["phase"] == "recording" and not session["armed"]
        assert session["insertion"] == "review"  # This target is an editor.
        assert len(set(levels)) > 1 and max(levels) > 0
        # A momentary empty report during a tap must not leave a stale away state.
        (tmp / "keep").touch()
        (tmp / "transient").touch()
        send("check")
        until(lambda: state["request"] == generation)
        assert (tmp / "checked").exists() and state["location"] == "here"
        (tmp / "away").touch()
        send("check")
        until(lambda: state["request"] == generation)
        assert state["location"] == "away" and not (tmp / "typed").exists()
        (tmp / "away").unlink()
        (tmp / "keep").unlink()
        send("check")
        until(lambda: state["request"] == generation)
        assert state["location"] == "here"
        send("stop-enter")
        until(lambda: state["request"] == generation)
        assert session["phase"] == "recording" and not (tmp / "typed").exists()
        if args.long:
            client.settimeout(75)
            until(lambda: session["pending"].count("fellow Americans") >= 2, 80)
            elapsed = time.monotonic() - t
            print(
                "speech after silence and second utterance at",
                round(elapsed, 1),
                "s",
                flush=True,
            )
            assert elapsed > 60 and session["phase"] == "recording"
        # Pause must release the source before acknowledging. Resume keeps
        # the locked destination, existing words and one history entry.
        original = (session["id"], state["target"])
        def mic_pid():
            return int((tmp / "mic.pid").read_text())
        first_pid = mic_pid()
        send("pause")
        until(lambda: session["phase"] == "paused")
        assert not Path(f"/proc/{first_pid}").exists()
        saved = session.copy()
        level_count = len(levels)
        time.sleep(0.35)
        send("check")
        until(lambda: state["request"] == generation)
        assert saved == session and len(levels) == level_count
        (tmp / "silence").touch()
        send("resume")
        until(lambda: session["phase"] == "recording")
        assert mic_pid() != first_pid and original == (session["id"], state["target"])
        assert session["pending"] == saved["pending"]
        send("pause")
        until(lambda: session["phase"] == "paused")
        assert not Path(f"/proc/{mic_pid()}").exists()
        (tmp / "silence").unlink()
        print("Microphone release, pause, resume and session continuity passed.")
        t = time.monotonic()
        send("stop-only")
        until(lambda: session["phase"] == "review")
        print("stop to final ms", round((time.monotonic() - t) * 1000), flush=True)
        expected = session["pending"]
        assert not (tmp / "typed").exists()
        # Interrupt keyboard setup before the first possible key. A second
        # deliberate Insert must be possible without losing or duplicating text.
        (tmp / "delay").touch()
        monitor.settimeout(2)
        send("insert")
        guard, _ = monitor.accept()
        for _ in range(200):
            if (tmp / "starting").exists():
                break
            time.sleep(0.005)
        assert (tmp / "starting").exists()
        guard.sendall(b"activewindowv2>>2\nactivewindowv2>>1\n")
        receive()
        guard.close()
        (tmp / "delay").unlink()
        assert session["phase"] == "review" and not session["uncertain"]
        assert session["pending"] == expected and not (tmp / "typed").exists()
        send("insert")
        send("insert")
        until(lambda: session["phase"] == "sent")
        receive()
        assert (tmp / "typed").read_text() == expected
        db = tmp / "state/hyprdikta/history.sqlite3"
        assert db.stat().st_mode & 0o777 == 0o600
        assert db.parent.stat().st_mode & 0o777 == 0o700
        assert state["settings"]["historyDays"] == 3
        items = history("list", page=0)["items"]
        assert len(items) == 1 and items[0]["verdict"] == "inserted"
        key = items[0]["id"]
        opened = history("open", entry=key)
        assert opened["item"]["text"] == expected
        assert "error" in history("insert", entry=key, token=opened["token"], destination="0x2")
        assert (tmp / "typed").read_text() == expected
        opened = history("open", entry=key)
        repeat = dict(entry=key, token=opened["token"], destination="0x1")
        assert history("insert", **repeat)["inserted"]
        assert "error" in history("insert", **repeat)
        assert history("list", page=0)["items"] == items
        assert (tmp / "typed").read_text() == expected * 2
        assert session["phase"] == "sent"
        send("start")
        until(lambda: session["phase"] == "recording")
        client.close()
        stream.close()
        time.sleep(0.2)
        client, stream = connect()
        receive()
        assert session["phase"] == "idle" and not session["pending"]
        # Kill the service mid-utterance. Reconnection must not type anything.
        send("start")
        until(lambda: session["partial"])
        assert history("list", page=0)["items"] == items
        preview = history("open", entry=key)
        assert preview["item"]["text"] == expected
        blocked = history("insert", entry=key, token=preview["token"], destination="0x1")
        assert "Finish" in blocked["error"] and session["phase"] == "recording"
        assert (tmp / "typed").read_text() == expected * 2
        proc.kill()
        proc.wait(timeout=3)
        client.close()
        stream.close()
        with log.open("ab") as diagnostics:
            proc = subprocess.Popen([tmp / "engine", args.models], env=env, stderr=diagnostics)
        for _ in range(150):
            try:
                client, stream = connect()
                break
            except (ConnectionRefusedError, FileNotFoundError):
                time.sleep(.025)
        receive()
        assert session["phase"] == "idle" and "history" not in state
        recovered = history("list", page=0)["items"]
        assert len(recovered) == 2 and recovered[0]["verdict"] == "interrupted"
        assert recovered[0]["text"] and recovered[1] == items[0]
        assert history("delete", entry=recovered[0]["id"])["deleted"]
        assert history("list", page=0)["items"] == items
        assert (tmp / "typed").read_text() == expected * 2
        print("History crash recovery, private storage, single replay, focus and deletion passed.")
        # Inject a partial write followed by a failure. No future request may replay it.
        previous = (tmp / "typed").read_text()
        executable("hyprdikta-type", 'printf 1; head -c 1 >>"$HOME/typed"\nexit 1')
        send("start")
        until(lambda: session["pending"])
        send("stop")
        until(lambda: session["phase"] == "review")
        send("insert")
        until(lambda: session["phase"] == "error")
        assert session["uncertain"] and session["pending"]
        for action in ("insert", "check", "go-to"):
            send(action)
            receive()
        assert (tmp / "typed").read_text() == previous + "A"
        send("cancel")
        until(lambda: session["phase"] == "idle")
        send("start")
        until(lambda: session["pending"])
        # Change preferences without releasing the current review session.
        send("configure", settings={"live": True, "language": "ru", "preview": "off"})
        until(lambda: state["settings"]["language"] == "ru")
        assert session["pending"] and not session["armed"]
        (tmp / "window").write_text("{}")
        send("check")
        until(lambda: session["phase"] == "error")
        assert state["location"] == "closed" and session["pending"]
        assert (tmp / "typed").read_text() == previous + "A"
        print(
            "Partial write, replay prevention, in-session settings and closed target passed."
        )
        print(
            "one service PID",
            proc.pid,
            "RSS",
            next(
                s.strip()
                for s in Path(f"/proc/{proc.pid}/status").read_text().splitlines()
                if s.startswith("VmRSS")
            ),
        )
        print(
            "Settings, stale request, microphone failure, manual insertion, duplicate insert and owner loss passed."
        )
    finally:
        proc.terminate()
        proc.wait(timeout=3)
        monitor.close()
    events = log.read_text()
    for marker in ("event=recording", "event=commit", "repeated=false", "to=Away", "to=Here",
                   "event=focus_guard reason=window", "event=held", "event=type_failed", "uncertain=true", "event=error", "Capture stopped unexpectedly"):
        assert marker in events, marker
    assert events.count("event=type_start ") == events.count("event=type_end ") == 3
    for private in ("private-window-id", "private-title-marker", "Americans", "fellow", expected, work):
        assert private not in events, "sensitive data in service log"
    print("Journal diagnostics and transcript and window privacy checks passed.")
