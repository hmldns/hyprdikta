"""Disposable session glue. Send only finalized text to a verified foreground terminal."""
import json
import os
import re
from pathlib import Path
import select
import signal
import socket
import subprocess as sp
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent / "tinyasr"


def send(state, **details):
    print(json.dumps(dict(state=state, **details)), flush=True)


def read_command():
    # select() only sees bytes still in the pipe. A buffered readline can
    # swallow Stop only or Cancel when a focus check arrives in the same burst.
    return sys.stdin.buffer.raw.readline().decode("ascii")


def window_id(info):
    if not info.get("mapped") or not re.fullmatch(r"0x[0-9a-fA-F]+", info.get("address", "")):
        return None
    return (info["address"], info["pid"], info["class"], info.get("stableId"))


def focus():
    return window_id(json.loads(sp.check_output(["hyprctl", "-j", "activewindow"], timeout=1)))


def go_back(target):
    # Navigation has no insertion or resume side effects. Re-resolve the
    # original ID so a replacement window of the same class cannot inherit it.
    try:
        clients = json.loads(sp.check_output(["hyprctl", "-j", "clients"], timeout=1))
        if not target or not any(window_id(c) == target for c in clients):
            return "closed"
        if focus() != target:
            command = 'hl.dsp.focus({ window = "address:' + target[0] + '" })'
            sp.run(["hyprctl", "dispatch", command], stdout=sp.DEVNULL, check=True, timeout=1)
            for _ in range(6):
                if focus() == target:
                    return "here"
                time.sleep(.04)
            return "unavailable"
        return "here"
    except (OSError, ValueError, KeyError, sp.SubprocessError):
        return "unavailable"


def describe(info, target, prompt, mode):
    app = target[2] or "Application"
    if target[1] == os.getppid():
        app, kind = "HyprDikta", "Scratchpad"
    elif prompt.matches(target):
        app, kind = "Alacritty", "Test prompt"
    elif is_terminal(target):
        kind = "Terminal"
    else:
        kind = "Window"
    route = {"pad": "Text", "tty": "Live", "terminal": "Live", "review": "Review"}[mode]
    return dict(address=target[0], pid=target[1], stableId=str(target[3] or ""), app=app, kind=kind, route=route,
                workspace=info.get("workspace", {}).get("id"))


# Omarchy assigns the terminal tag to some unrelated TUIs too. Check the
# actual terminal process, including terminals launched with a custom app ID.
TERMINALS = {"alacritty", "kitty", "ghostty", "foot", "wezterm-gui"}


def is_terminal(target):
    try:
        return Path(os.readlink(f"/proc/{target[1]}/exe")).name.lower() in TERMINALS
    except OSError:
        return False


def type_text(text):
    if not text or not text.isprintable():
        return False
    sp.run(["wtype", "-"], input=text.encode(), check=True, timeout=5)
    return True


class LiveTerminal:
    """Only a temporary focus loss can self-heal. Never retry a started write."""
    def __init__(self, target):
        self.target = target
        self.sent = self.committed = ""
        self.location = "here"
        self.manual = self.uncertain = False

    def check(self):
        if self.manual:
            return
        try:
            if focus() != self.target:
                clients = json.loads(sp.check_output(["hyprctl", "-j", "clients"], timeout=1))
                if any(window_id(c) == self.target for c in clients):
                    self.location = "away"
                else:
                    self.location = "closed"
                    self.manual = True
                return
            if not is_terminal(self.target):
                self.location = "closed"
                self.manual = True
                return
            self.location = "here"
        except (OSError, ValueError, KeyError, sp.SubprocessError):
            self.location = "unavailable"
            return
        tail = self.committed[len(self.sent):]
        if tail:
            try:
                if type_text(tail):
                    self.sent = self.committed
                    return
            except (OSError, sp.SubprocessError):
                pass
            self.manual = self.uncertain = True

    def commit(self, text):
        if not text.startswith(self.sent) or (text and not text.isprintable()):
            self.manual = True
        self.committed = text
        self.check()

    def report(self):
        send("readiness", location=self.location, delivered=self.sent, manual=self.manual)

    def finish(self, text):
        self.commit(text)
        self.report()
        if self.uncertain:
            send("uncertain", text=text, message="Check the terminal before copying.")
            return None
        waiting = not self.manual and self.sent != text
        send("done", text=text, delivered=self.sent, paused=self.manual, waiting=waiting)
        if waiting:
            return self
        if text.startswith(self.sent) and text != self.sent and text.isprintable():
            return self.target, text[len(self.sent):]

    def resume(self, action):
        if action == "review":
            self.manual = True
        self.check()
        self.report()
        if self.uncertain:
            send("uncertain", text=self.committed)
        elif self.sent == self.committed:
            send("sent")
        elif self.manual:
            send("review", text=self.committed[len(self.sent):])
            return self.target, self.committed[len(self.sent):]
        else:
            return self


def deliver(target, mode, prompt, delivered, text):
    """Consume an extending cumulative commit once. Latch pause on any doubt."""
    if not text.startswith(delivered):
        return delivered, True
    delta = text[len(delivered):]
    if not delta:
        return delivered, False
    if not delta.isprintable():
        return delivered, True
    if mode == "tty":
        accepted = is_terminal(target) and focus() == target and type_text(delta)
    else:
        accepted = prompt.matches(target) and prompt.request("push", delta)
    return (text, False) if accepted else (delivered, True)


def finish(target, mode, prompt, delivered, text, paused):
    if mode == "review":
        send("review", text=text)
        return target, text
    if mode in ("tty", "terminal") and not paused:
        delivered, paused = deliver(target, mode, prompt, delivered, text)
    send("done", text=text, delivered=delivered, paused=paused)
    # The pad owns its own cursor and delivery history in QML.
    if mode != "pad" and text.startswith(delivered) and text != delivered:
        return target, text[len(delivered):]


def retry(pending, navigate):
    target, tail = pending
    if navigate:
        result = go_back(target)
        send("navigation", result=result)
        if result != "here":
            send("changed")
            return pending
    try:
        ready = focus() == target
    except (OSError, ValueError, KeyError, sp.SubprocessError):
        ready = False
    if not ready:
        send("changed")
        return pending
    # Once injection starts a failed write could be partial. Never replay it.
    try:
        if type_text(tail):
            send("sent")
            return None
    except (OSError, sp.SubprocessError):
        pass
    send("uncertain", message="Check the field before copying.")


class Prompt:
    proc = sock = None

    def open(self):
        if self.proc and self.proc.poll() is None:
            return
        with tempfile.TemporaryDirectory() as folder, socket.socket(socket.AF_UNIX) as listener:
            path = folder + "/test.sock"
            listener.bind(path)
            listener.listen(1)
            listener.settimeout(4)
            self.proc = sp.Popen(["alacritty", "--class", "hyprdikta-test", "--title", "HyprDikta test prompt",
                                  "--config-file", "/dev/null", "-e", sys.executable,
                                  str(Path(__file__).with_name("terminal.py")), path],
                                 stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
            self.sock, _ = listener.accept()
            self.sock.settimeout(.5)

    def matches(self, target):
        return self.sock and self.proc.poll() is None and target[1] == self.proc.pid

    def request(self, op, value=""):
        self.sock.sendall((json.dumps([op, value]) + "\n").encode())
        return self.sock.recv(1) == b"+"


def capture(lang, requested, prompt, info, target):
    if not target:
        send("error", message="Focus a text field first")
        return None
    mode = "review"
    if requested == "pad" and target[1] == os.getppid():
        mode = "pad"
    elif requested != "review" and prompt.matches(target):
        if prompt.request("arm"):
            mode = "terminal"
    elif requested in ("pad", "auto") and is_terminal(target):
        mode = "tty"
    send("bound", **describe(info, target, prompt, mode))
    source = ["pw-record", "--raw", "--rate", "16000", "--channels", "1",
              "--latency", "40ms", "--format", "s16", "-"]
    if os.getenv("HYPRDIKTA_SAMPLE") == "1":
        source = ["ffmpeg", "-v", "error", "-nostdin", "-re", "-i", "assets/jfk.wav",
                  "-ac", "1", "-ar", "16000", "-f", "s16le", "-"]
    mic = decoder = None
    delivered = ""
    paused = False
    terminal = LiveTerminal(target) if mode == "tty" else None
    try:
        mic = sp.Popen(source, cwd=ROOT, stdin=sp.DEVNULL, stdout=sp.PIPE, stderr=sp.DEVNULL)
        decoder = sp.Popen(["target/release/hyprdikta-probe", "stream"], cwd=ROOT,
                           stdin=mic.stdout, stdout=sp.PIPE, stderr=sp.PIPE,
                           env=dict(os.environ, HYPRDIKTA_LANG=lang, THREADS="2", HYPRDIKTA_COMMITS="1"))
        mic.stdout.close()
        send("recording", mode=mode)
        deadline = time.monotonic() + 60
        stopping = False
        buffered = b""
        while True:
            ready = select.select([sys.stdin, decoder.stderr], [], [], .08)[0]
            if sys.stdin in ready:
                action = read_command().strip()
                if not action:
                    raise SystemExit
                if action == "clear":
                    send("idle")
                    return None
                if action == "return":
                    send("navigation", result=go_back(target))
                if action == "check" and terminal:
                    terminal.check()
                    terminal.report()
                if action in ("pause", "stop-only", "closed"):
                    paused = True
                    if terminal:
                        terminal.manual = True
                        if action == "closed":
                            terminal.location = "closed"
                if action in ("stop", "stop-only") and not stopping:
                    deadline = 0
                # Handle queued controls before a simultaneous decoder commit.
                if select.select([sys.stdin], [], [], 0)[0]:
                    continue
            if not stopping and time.monotonic() >= deadline:
                stopping = True
                deadline = time.monotonic() + 5
                send("finishing")
                mic.terminate()
            elif stopping and time.monotonic() >= deadline:
                raise TimeoutError
            if decoder.stderr not in ready:
                continue
            chunk = os.read(decoder.stderr.fileno(), 8192)
            if not chunk:
                break
            buffered += chunk
            while b"\n" in buffered:
                raw, buffered = buffered.split(b"\n", 1)
                key, _, value = raw.decode().partition("  ")
                if key not in ("draft", "commit"):
                    continue
                text = " ".join(value.split())
                if terminal:
                    if key == "commit":
                        terminal.commit(text)
                        terminal.report()
                    delivered, paused = terminal.sent, terminal.manual
                elif key == "commit" and mode == "terminal" and not paused:
                    delivered, paused = deliver(target, mode, prompt, delivered, text)
                send(key, text=text, delivered=delivered, paused=paused)
        mic.wait(timeout=2)
        decoder.wait(timeout=2)
        if decoder.returncode or (mic.returncode and not stopping):
            send("error", message="Capture failed. Check the default microphone.")
            return None
        text = " ".join(decoder.stdout.read().decode().split())
        if not text:
            send("error", message="No speech detected. Try again.")
            return None
        if terminal:
            return terminal.finish(text)
        return finish(target, mode, prompt, delivered, text, paused)
    finally:
        for child in (mic, decoder):
            if child is not None and child.poll() is None:
                child.kill()
                child.wait()
        if mode == "terminal":
            try:
                prompt.request("stop")
            except OSError:
                pass


def main():
    pending = None
    locked = None
    prompt = Prompt()
    send("idle")
    while line := read_command():
        command = line.strip()
        try:
            if command == "return":
                send("navigation", result=go_back(locked))
            elif command in ("check", "review", "closed") and isinstance(pending, LiveTerminal):
                if command == "closed":
                    pending.location = "closed"
                    pending.manual = True
                pending = pending.resume(command)
            elif command == "terminal":
                locked = None
                prompt.open()
                send("idle")
            elif command.partition(" ")[0] in ("en", "ru", "uk"):
                lang, _, mode = command.partition(" ")
                info = json.loads(sp.check_output(["hyprctl", "-j", "activewindow"], timeout=1))
                locked = window_id(info)
                pending = capture(lang, mode, prompt, info, locked)
            elif command in ("insert", "return-insert") and isinstance(pending, tuple):
                pending = retry(pending, command == "return-insert")
            elif command == "clear":
                locked = None
                pending = None
                send("idle")
        except (OSError, ValueError, KeyError, sp.SubprocessError):
            pending = None
            send("error", message="Check focus and audio. Inspect the field before retrying.")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    main()
