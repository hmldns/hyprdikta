"""Controlled, non-executing Alacritty line editor for the live-commit spike."""
import curses
import json
import socket
import sys
import select


def editor(screen, sock):
    curses.curs_set(1)
    screen.nodelay(True)
    screen.keypad(True)
    text = "Before   after"
    pos = 7
    armed = False
    stream = sock.makefile("rb")
    while True:
        height, width = screen.getmaxyx()
        screen.erase()
        if height < 4 or width < 8:
            return
        screen.addnstr(0, 0, "HyprDikta / disposable terminal prompt   Esc closes", width-1, curses.A_BOLD)
        screen.addnstr(1, 0, "Live" if armed else "Focus here and tap Record. No commands run.", width-1)
        cols = max(1, width-4)
        offset = max(0, pos - cols + 1)
        if height >= 4 and width >= 6:
            screen.addnstr(3, 0, "> " + text[offset:], width-1)
            screen.move(3, 2+pos-offset)
        screen.refresh()
        ready = select.select([sys.stdin, sock], [], [], .1)[0]
        # Handle the user's edits before accepting a simultaneous speech event.
        while True:
            try:
                key = screen.get_wch()
            except curses.error:
                break
            armed = False
            if key == chr(27):
                return
            if key == curses.KEY_LEFT:
                pos = max(0, pos-1)
            elif key == curses.KEY_RIGHT:
                pos = min(len(text), pos+1)
            elif key == curses.KEY_HOME:
                pos = 0
            elif key == curses.KEY_END:
                pos = len(text)
            elif key in (curses.KEY_BACKSPACE, chr(127), chr(8)) and pos:
                text = text[:pos-1] + text[pos:]
                pos -= 1
            elif isinstance(key, str) and key.isprintable():
                text = text[:pos] + key + text[pos:]
                pos += 1
        if sock in ready:
            line = stream.readline()
            if not line:
                return
            op, value = json.loads(line)
            if op == "arm":
                armed = True
            elif op == "stop":
                armed = False
            elif op == "push" and armed and value.isprintable():
                text = text[:pos] + value + text[pos:]
                pos += len(value)
            else:
                sock.sendall(b"x")
                continue
            sock.sendall(b"+")


if __name__ == "__main__":
    with socket.socket(socket.AF_UNIX) as sock:
        sock.connect(sys.argv[1])
        curses.wrapper(editor, sock)
