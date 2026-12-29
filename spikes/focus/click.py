"""One synthetic pointer click on the test button inside our private nested compositor."""
import os
import socket
import struct
import sys
import time
from pathlib import Path

runtime = Path(os.environ["XDG_RUNTIME_DIR"])
display = Path(os.environ["WAYLAND_DISPLAY"])
if (runtime.parent != Path("/tmp") or not runtime.name.startswith("hd-test.")
        or display.parent != runtime or not display.name.startswith("wayland-")):
    sys.exit("Refusing to click outside the isolated test session")

# Minimal Wayland wire client for zwlr_virtual_pointer_v1. Only the nested
# test needs it. Use a registry roundtrip to discover the manager by name.
client = socket.socket(socket.AF_UNIX)
client.settimeout(2)
client.connect(str(display))
reader = client.makefile("rb")


def words(*values):
    return struct.pack(f"={len(values)}I", *values)


def send(obj, opcode, payload=b""):
    client.sendall(words(obj, ((8 + len(payload)) << 16) | opcode) + payload)


send(1, 1, words(2))  # display.get_registry
send(1, 0, words(3))  # display.sync
name = b"zwlr_virtual_pointer_manager_v1\0"
manager = None
while True:
    obj, header = struct.unpack("=II", reader.read(8))
    data = reader.read((header >> 16) - 8)
    if obj == 3:
        break
    if obj == 2 and (header & 65535) == 0 and data[8:].startswith(name):
        manager = data[:4]
if manager is None:
    sys.exit("Virtual pointer unavailable")
send(2, 0, manager + words(len(name)) + name.ljust((len(name)+3) & ~3, b"\0") + words(1, 4))
send(4, 0, words(0, 5))  # create_virtual_pointer, default seat
width, height = map(int, sys.argv[1:3])
x, bottom = (104, 51) if sys.argv[3:] == ["record"] else (258, 56)
if sys.argv[3:] == ["return"]:
    x, bottom = 314, 199
if sys.argv[3:4] == ["at"]:
    x, y = map(int, sys.argv[4:6])
    bottom = height - y
events = [(1, (x, height - bottom, width, height)), (2, (272, 1)), (2, (272, 0))]
if sys.argv[3:] == ["swipe"]:
    events = [(1, (24, height - 4, width, height)), (2, (272, 1)),
              (1, (24, height - 16, width, height)), (1, (24, height - 60, width, height)),
              (2, (272, 0))]
for opcode, args in events:
    send(5, opcode, words(int(time.monotonic()*1000) & 0xffffffff, *args))
    send(5, 4)  # frame
    time.sleep(.12)
