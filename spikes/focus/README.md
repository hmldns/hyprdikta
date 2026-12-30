# Overlay and insertion probe

The question is whether a touch-sized overlay can receive a pointer click while a different application continues receiving keyboard input. There is no connection to the speech engine. The panel contains a tap counter and uses no keyboard focus or reserved space.

## Automated check

Run `./spikes/focus/nested` from an active Wayland session. It needs Hyprland with Lua support, Quickshell, Alacritty, wtype, Python 3, jq, Bash and standard Linux utilities. Allow the nested window to run undisturbed for a few seconds.

The script creates private runtime, home and config directories, starts a nested compositor and verifies its socket before sending input. A virtual pointer presses the visible button. A raw terminal reader must receive exactly three test bytes without Return. A second client selects OLD inside a Qt field. Another pointer click must leave the selection usable for replacement with café 42. No interactive shell reads the test characters. Failed runs leave diagnostic logs in a temporary directory named in the output.

## Physical check

Open a disposable editor with an empty field. Run `qs -p "$PWD/spikes/focus/shell.qml"` from the project root. Focus the editor, select a word, tap the lower-left button with a finger and manually type a replacement. Confirm the counter changes, selection survives, surrounding text is intact and the overlay stays visible. Repeat after rotating, switching applications, showing the on-screen keyboard and tapping outside. Close with `qs ipc -p "$PWD/spikes/focus/shell.qml" call focusProbe close`.

A pointer event does not prove touch delivery. A focus indicator does not prove the same field is selected. The automated test sends fixed text only in its nested desktop. It implements no general-purpose injection into the live session. See [the next test matrix](../../docs/specs/spikes.md#s3--target-and-insertion-matrix).
